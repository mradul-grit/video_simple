import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/features/style/line_priorities_api.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final ResponseBody Function(RequestOptions o) respond;
  final calls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add('${o.method} ${o.path}');
    return respond(o);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Map<String, dynamic> body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

Map<String, dynamic> _job(String status, {Map<String, dynamic>? result, bool retryable = false, String? message}) => {
  'id': 'j1',
  'status': status,
  'retryable': retryable,
  'message': message,
  'result': result,
};

void main() {
  late AppDatabase db;
  late _Adapter adapter;

  LinePrioritiesService service(ResponseBody Function(RequestOptions o) respond) {
    adapter = _Adapter(respond);
    final dio = Dio()..httpClientAdapter = adapter;
    return LinePrioritiesService(
      api: LinePrioritiesApi(baseUrl: 'http://x', token: () => 't', dio: dio),
      store: LinePrioritiesStore(db),
      pollInterval: Duration.zero,
    );
  }

  setUp(() async {
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    final now = DateTime.now();
    await db.into(db.projects).insert(ProjectsCompanion.insert(id: 'p', title: 'P', createdAt: now, updatedAt: now));
  });
  tearDown(() => db.close());

  test('requests once per set of clip analyses and converts keys to ints', () async {
    final s = service(
      (o) =>
          o.method == 'POST'
              ? _json(202, _job('queued'))
              : _json(
                200,
                _job(
                  'completed',
                  result: {
                    'version': 1,
                    'priorities': {'1': 0.2, '2': 0.9},
                  },
                ),
              ),
    );
    final first = await s.load(projectId: 'p', clipJobIds: ['a', 'b']);
    expect(first.priorities, {1: 0.2, 2: 0.9});
    final n = adapter.calls.length;
    final second = await s.load(projectId: 'p', clipJobIds: ['a', 'b']);
    expect(second.priorities, {1: 0.2, 2: 0.9});
    expect(second.fromCache, isTrue);
    expect(adapter.calls.length, n);
  });

  test('a different set of clip analyses asks again', () async {
    final s = service(
      (o) =>
          o.method == 'POST'
              ? _json(202, _job('queued'))
              : _json(
                200,
                _job(
                  'completed',
                  result: {
                    'version': 1,
                    'priorities': {'1': 0.5},
                  },
                ),
              ),
    );
    await s.load(projectId: 'p', clipJobIds: ['a']);
    final n = adapter.calls.length;
    await s.load(projectId: 'p', clipJobIds: ['a', 'b']);
    expect(adapter.calls.length, greaterThan(n));
  });

  Map<String, dynamic> err(String code, bool retryable, [Map<String, dynamic> extra = const {}]) => {
    'error': {'code': code, 'message': 'm', 'retryable': retryable, ...extra},
  };

  test('AI_DAILY_CAP gives the reset time and no Try again', () async {
    final s = service((_) => _json(429, err('AI_DAILY_CAP', false, {'reset_at': '2030-01-02T00:00:00Z'})));
    final r = await s.load(projectId: 'p', clipJobIds: ['a']);
    expect(r.isAvailable, isFalse);
    expect(r.tryAgain, isFalse);
    expect(r.reason, contains('2030-01-02 00:00 UTC'));
  });

  test('AI_BUSY gives the retry seconds and Try again', () async {
    final s = service((_) => _json(429, err('AI_BUSY', true, {'retry_after_seconds': 45})));
    final r = await s.load(projectId: 'p', clipJobIds: ['a']);
    expect(r.tryAgain, isTrue);
    expect(r.retryAfterSeconds, 45);
    expect(r.reason, contains('45 seconds'));
  });

  test('a retryable job failure offers Try again, a non-retryable one does not', () async {
    var retryable = true;
    final s = service(
      (o) =>
          o.method == 'POST'
              ? _json(202, _job('queued'))
              : _json(200, _job('failed', retryable: retryable, message: 'AI unavailable')),
    );
    expect((await s.load(projectId: 'p', clipJobIds: ['a'])).tryAgain, isTrue);
    retryable = false;
    expect((await s.load(projectId: 'p', clipJobIds: ['a'])).tryAgain, isFalse);
  });

  test('409 is not retryable', () async {
    final s = service((_) => _json(409, {'detail': 'not finished'}));
    final r = await s.load(projectId: 'p', clipJobIds: ['a']);
    expect(r.tryAgain, isFalse);
    expect(r.isAvailable, isFalse);
  });
}
