// A phone build pointed at an address it cannot reach (the 2026-11-26 Samsung report: the APK
// was built for http://127.0.0.1:8000, which on a phone is the phone itself) must say which
// address failed, why, and let the user change it without rebuilding the app.
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/api_client.dart';
import 'package:storyforge_mobile/core/models.dart';
import 'package:storyforge_mobile/core/server_address.dart';

import 'fakes.dart';

/// Fails every request the way Dio reports it when no HTTP answer arrives.
class _NoAnswerAdapter implements HttpClientAdapter {
  _NoAnswerAdapter(this.error, [this.type = DioExceptionType.connectionError]);
  final Object? error;
  final DioExceptionType type;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      Future.error(DioException(requestOptions: options, type: type, error: error));

  @override
  void close({bool force = false}) {}
}

DioStoryForgeApi _client(String base, HttpClientAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: '$base/api/v1', connectTimeout: const Duration(seconds: 10)))
    ..httpClientAdapter = adapter;
  return DioStoryForgeApi(dio: dio, baseUrl: base);
}

Future<ApiException> _systemInfoFailure(DioStoryForgeApi api) async {
  try {
    await api.systemInfo();
  } on ApiException catch (e) {
    return e;
  }
  fail('expected ApiException');
}

final _refused = SocketException(
  'Connection refused',
  osError: const OSError('Connection refused', 111),
  address: InternetAddress.loopbackIPv4,
  port: 41234,
);

/// A server at [address] that refuses every connection.
class _UnreachableApi extends FakeApi {
  _UnreachableApi(this.address);
  final String address;

  @override
  Future<SystemInfo> systemInfo() async =>
      throw ApiException(unreachableMessage(address, 'connection refused'), isConnection: true);
}

void main() {
  group('connection failures name the address and the cause', () {
    test('127.0.0.1 on a phone: refused, and explains that it is the phone itself', () async {
      final e = await _systemInfoFailure(_client('http://127.0.0.1:8000', _NoAnswerAdapter(_refused)));
      expect(e.isConnection, isTrue);
      expect(e.statusCode, isNull);
      expect(e.message, contains('http://127.0.0.1:8000 (connection refused)'));
      expect(e.message, contains('the phone itself'));
      expect(e.message, contains('adb reverse tcp:8000 tcp:8000'));
    });

    test('a Wi-Fi address that does not answer reports the timeout', () async {
      final api = _client('http://192.168.1.20:8000', _NoAnswerAdapter(null, DioExceptionType.connectionTimeout));
      final e = await _systemInfoFailure(api);
      expect(e.message, contains('http://192.168.1.20:8000 (no answer within 10 s)'));
      expect(e.message, contains('same Wi-Fi'));
    });

    test('the emulator alias is called out', () async {
      final e = await _systemInfoFailure(_client('http://10.0.2.2:8000', _NoAnswerAdapter(_refused)));
      expect(e.message, contains('only inside the Android emulator'));
    });

    test('cleartext refused by the platform is reported as such', () async {
      final blocked = StateError('Insecure HTTP is not allowed by platform: http://192.168.1.20:8000');
      final api = _client('http://192.168.1.20:8000', _NoAnswerAdapter(blocked, DioExceptionType.unknown));
      expect((await _systemInfoFailure(api)).message, contains('plain HTTP is blocked in this build'));
    });

    test('polling still treats a lost connection as transient', () async {
      var calls = 0;
      final value = await pollUntil<int>(
        () async {
          if (++calls == 1) throw ApiException('down', isConnection: true);
          return calls;
        },
        isDone: (_) => true,
        interval: Duration.zero,
      );
      expect(value, 2);
    });
  });

  group('server address input', () {
    test('adds http:// and drops a trailing slash', () {
      expect(normalizeServerAddress('192.168.1.20:8000', allowHttp: true), 'http://192.168.1.20:8000');
      expect(normalizeServerAddress(' http://192.168.1.20:8000/ ', allowHttp: true), 'http://192.168.1.20:8000');
      expect(normalizeServerAddress('[::1]:8000', allowHttp: true), 'http://[::1]:8000');
    });

    test('builds without cleartext accept only https', () {
      expect(normalizeServerAddress('https://sf.example.com', allowHttp: false), 'https://sf.example.com');
      expect(() => normalizeServerAddress('http://192.168.1.20:8000', allowHttp: false), throwsFormatException);
    });

    test('rejects what cannot be a server address', () {
      for (final bad in ['', '   ', 'ftp://host', 'http://host:8000/api/v1', 'http://host?x=1', 'http://u:p@host']) {
        expect(() => normalizeServerAddress(bad, allowHttp: true), throwsFormatException, reason: bad);
      }
    });
  });

  group('changing the server in the app', () {
    testWidgets('sign-in shows why the server is unreachable and reconnects after a change', (tester) async {
      final working = FakeApi();
      final servers = MemoryServerAddressStore();
      await pumpApp(
        tester,
        api: working,
        tokens: MemoryTokenStore(),
        servers: servers,
        serverAddress: 'http://127.0.0.1:8000',
        apiFor: (address) => address == 'http://192.168.1.20:8000' ? working : _UnreachableApi(address),
      );
      expect(find.text("Can't reach the server"), findsOneWidget);
      expect(find.textContaining('the phone itself'), findsOneWidget);
      expect(find.text('Server: http://127.0.0.1:8000'), findsOneWidget);

      await tester.tap(find.text('Change server'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('server-address-field')), '192.168.1.20:8000');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(servers.address, 'http://192.168.1.20:8000', reason: 'saved on the device');
      expect(find.text('Server: http://192.168.1.20:8000'), findsOneWidget);
      expect(find.text('Development sign-in'), findsOneWidget, reason: 'reconnected without a restart');
    });

    testWidgets('an invalid address is explained and nothing is saved', (tester) async {
      final servers = MemoryServerAddressStore();
      await pumpApp(tester, api: FakeApi(), tokens: MemoryTokenStore(), servers: servers);
      await tester.tap(find.text('Change server'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('server-address-field')), 'http://host:8000/api/v1');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter only the address and port'), findsOneWidget);
      expect(servers.address, isNull);
    });

    testWidgets('Settings: changing the server signs out first', (tester) async {
      final tokens = MemoryTokenStore('existing-token');
      final servers = MemoryServerAddressStore();
      final api = FakeApi();
      await pumpApp(tester, api: api, tokens: tokens, servers: servers, apiFor: (_) => api);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change server'));
      await tester.pumpAndSettle();
      expect(find.text('Changing the server signs you out.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('server-address-field')), '192.168.1.20:8000');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(tokens.token, isNull);
      expect(servers.address, 'http://192.168.1.20:8000');
      expect(find.text('Development sign-in'), findsOneWidget);
      expect(find.text('Server: http://192.168.1.20:8000'), findsOneWidget);
    });
  });
}
