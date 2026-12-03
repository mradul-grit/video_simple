import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/auth_interceptor.dart';
import 'package:storyforge_mobile/core/crash_reporter.dart';
import 'package:storyforge_mobile/core/files.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';

/// A Dio whose server rejects the first bearer token and accepts the refreshed one.
class _Server implements HttpClientAdapter {
  final seen = <String?>[];
  var good = 'fresh';

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? body, Future<void>? cancel) async {
    final auth = o.headers['Authorization'] as String?;
    seen.add(auth);
    final ok = auth == 'Bearer $good';
    return ResponseBody.fromString(
      ok ? '{"ok":true}' : '{}',
      ok ? 200 : 401,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('token refresh', () {
    late Dio dio;
    late _Server server;
    late List<bool> refreshCalls;

    Dio build(Future<String?> Function({bool force}) refresh) {
      server = _Server();
      final d = Dio(BaseOptions(baseUrl: 'http://x'))..httpClientAdapter = server;
      d.interceptors.add(AuthRetryInterceptor(d, refresh));
      return d;
    }

    setUp(() => refreshCalls = []);

    test('a stale token is swapped for a valid one before the request is sent', () async {
      dio = build(({bool force = false}) async {
        refreshCalls.add(force);
        return 'fresh';
      });
      final r = await dio.get<dynamic>('/a', options: Options(headers: {'Authorization': 'Bearer stale'}));
      expect(r.statusCode, 200);
      expect(server.seen, ['Bearer fresh']);
      expect(refreshCalls, [false]);
    });

    test('a 401 refreshes once and repeats the request; a second 401 is passed on', () async {
      dio = build(({bool force = false}) async {
        refreshCalls.add(force);
        return force ? 'fresh' : 'stale';
      });
      final ok = await dio.get<dynamic>('/a', options: Options(headers: {'Authorization': 'Bearer stale'}));
      expect(ok.statusCode, 200);
      expect(server.seen, ['Bearer stale', 'Bearer fresh']);
      expect(refreshCalls, [false, true]);

      server.good = 'never';
      refreshCalls.clear();
      await expectLater(
        dio.get<dynamic>('/b', options: Options(headers: {'Authorization': 'Bearer stale'})),
        throwsA(isA<DioException>().having((e) => e.response?.statusCode, 'status', 401)),
      );
      expect(refreshCalls.where((f) => f).length, 1, reason: 'one forced refresh, not a loop');
    });

    test('a refused refresh leaves the 401 for the app to handle (signed out)', () async {
      dio = build(({bool force = false}) async => null);
      await expectLater(
        dio.get<dynamic>('/a', options: Options(headers: {'Authorization': 'Bearer stale'})),
        throwsA(isA<DioException>()),
      );
    });

    test('calls without a bearer token (signed storage URLs) are never touched', () async {
      dio = build(({bool force = false}) async {
        refreshCalls.add(force);
        return 'fresh';
      });
      await expectLater(dio.get<dynamic>('/signed'), throwsA(isA<DioException>()));
      expect(refreshCalls, isEmpty);
      expect(server.seen, [null]);
    });
  });

  group('files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('sf_files_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('writeAtomic replaces the file whole and leaves no temporary files', () async {
      final f = File('${dir.path}/sub/index.json');
      await writeAtomic(f, '{"a":1}');
      await writeAtomic(f, '{"a":2}');
      expect(f.readAsStringSync(), '{"a":2}');
      expect(f.parent.listSync().map((e) => e.path.split(Platform.pathSeparator).last), ['index.json']);
    });

    test('KeyedLock runs read-modify-write jobs one at a time, so no update is lost', () async {
      final f = File('${dir.path}/n.txt')..writeAsStringSync('0');
      final lock = KeyedLock();
      await Future.wait([
        for (var i = 0; i < 20; i++)
          lock.run('n', () async {
            final n = int.parse(await f.readAsString());
            await Future<void>.delayed(const Duration(milliseconds: 2));
            await f.writeAsString('${n + 1}');
          }),
      ]);
      expect(f.readAsStringSync(), '20');
    });

    test('a job that fails does not block the next one', () async {
      final lock = KeyedLock();
      await expectLater(lock.run('k', () async => throw StateError('x')), throwsStateError);
      expect(await lock.run('k', () async => 7), 7);
    });
  });

  test('dragging a slider is one undo step', () {
    final h = SettingsHistory(const EditSettings());
    h.push(const EditSettings(subtitleScale: 1.1));
    for (final v in [1.2, 1.3, 1.4]) {
      h.replaceCurrent(EditSettings(subtitleScale: v));
    }
    expect(h.current.subtitleScale, 1.4);
    h.undo();
    expect(h.current.subtitleScale, 1.0, reason: 'one undo returns to before the drag');
    expect(h.canUndo, isFalse);
  });

  test('the crash log keeps no tokens, signed links or file paths', () async {
    final c = CrashReporter.instance;
    final reported = <String>[];
    c.forward = (e, s) => reported.add('$e');
    c.report(
      Exception(
        'failed GET /storage/serve?key=a&expires=1&token=SECRET123 with Bearer eyJabc.def-ghi at /data/user/0/dev.x/files/a.mp4',
      ),
      StackTrace.current,
      where: 'test',
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(reported, hasLength(1), reason: 'a remote reporter still gets the error');
    // The scrubber is what writes to disk; check it directly.
    final scrubbed = CrashReporter.scrubForTest(
      'token=SECRET123 Bearer eyJabc.def-ghi /data/user/0/dev.x/files/a.mp4 content://media/x/1',
    );
    expect(scrubbed, isNot(contains('SECRET123')));
    expect(scrubbed, isNot(contains('eyJabc')));
    expect(scrubbed, isNot(contains('/data/user')));
    expect(scrubbed, isNot(contains('content://media')));
    c.forward = null;
  });
}
