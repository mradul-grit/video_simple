import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the app finds its StoryForge server.
///
/// The build sets a default (`--dart-define=SF_API_BASE_URL=...`, see config.dart). The user
/// can replace it on the sign-in screen or in Settings, because the right address depends on
/// how the phone reaches the computer: over Wi-Fi it is the computer's Wi-Fi address, and that
/// changes from network to network.

/// Parses what the user typed into `scheme://host[:port]`. Adds `http://` when no scheme is
/// given. Plain HTTP is accepted only where the build allows it: debug builds permit cleartext
/// (android/app/src/debug/AndroidManifest.xml), profile and release builds do not.
String normalizeServerAddress(String input, {bool allowHttp = kDebugMode}) {
  var s = input.trim();
  if (s.isEmpty) throw const FormatException('Enter the server address.');
  if (!s.contains('://')) s = 'http://$s';
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty) throw const FormatException('That is not a valid address.');
  if (u.scheme != 'http' && u.scheme != 'https') {
    throw const FormatException('Use an address that starts with http:// or https://.');
  }
  if (u.scheme == 'http' && !allowHttp) throw const FormatException('This build only connects over https://.');
  if ((u.path.isNotEmpty && u.path != '/') || u.hasQuery || u.hasFragment || u.userInfo.isNotEmpty) {
    throw const FormatException('Enter only the address and port, like http://192.168.1.20:8000.');
  }
  final host = u.host.contains(':') ? '[${u.host}]' : u.host; // IPv6 literal
  return u.hasPort ? '${u.scheme}://$host:${u.port}' : '${u.scheme}://$host';
}

/// Advice for addresses that cannot work from a phone, or null when the address may be fine.
String? serverAddressHint(String address) {
  final host = Uri.tryParse(address)?.host.toLowerCase() ?? '';
  if (host == '127.0.0.1' || host == 'localhost' || host == '::1') {
    return 'On a phone, $host is the phone itself. It reaches your computer only over USB, after '
        'running "adb reverse tcp:8000 tcp:8000" on the computer. Over Wi-Fi, use the computer\'s '
        'Wi-Fi address instead.';
  }
  if (host == '10.0.2.2') {
    return '10.0.2.2 works only inside the Android emulator. On a phone, use your computer\'s Wi-Fi address.';
  }
  return null;
}

/// Why a request got no HTTP answer, in a few plain words ("connection refused").
String connectionFailureReason(DioException e) {
  switch (e.type) {
    case DioExceptionType.connectionTimeout:
      final t = e.requestOptions.connectTimeout;
      return t == null ? 'no answer' : 'no answer within ${t.inSeconds} s';
    case DioExceptionType.sendTimeout:
      return 'sending timed out';
    case DioExceptionType.receiveTimeout:
      return 'the server stopped responding';
    case DioExceptionType.badCertificate:
      return 'the server certificate is not trusted';
    default:
      break;
  }
  final err = e.error;
  if (err is SocketException) {
    final os = err.osError?.message.trim() ?? '';
    return (os.isNotEmpty ? os : err.message).toLowerCase();
  }
  if (err is HandshakeException || err is TlsException) return 'the secure connection failed';
  // dart:io refuses cleartext when the platform forbids it (profile and release builds).
  if (err is StateError && err.message.contains('Insecure HTTP')) return 'plain HTTP is blocked in this build';
  return 'no connection';
}

/// The on-screen message for a request that got no answer from [address].
String unreachableMessage(String address, String reason) {
  final hint =
      serverAddressHint(address) ??
      'Check that the StoryForge server is running on your computer and that this phone is on the same Wi-Fi.';
  return "Can't reach the StoryForge server at $address ($reason). $hint";
}

/// The address the user chose on this device. Null means "use the build's default".
abstract interface class ServerAddressStore {
  Future<String?> read();
  Future<void> write(String? address);
}

class PrefsServerAddressStore implements ServerAddressStore {
  static const _key = 'sf_server_address';

  @override
  Future<String?> read() async => (await SharedPreferences.getInstance()).getString(_key);

  @override
  Future<void> write(String? address) async {
    final prefs = await SharedPreferences.getInstance();
    if (address == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, address);
    }
  }
}

class MemoryServerAddressStore implements ServerAddressStore {
  MemoryServerAddressStore([this.address]);
  String? address;

  @override
  Future<String?> read() async => address;

  @override
  Future<void> write(String? value) async => address = value;
}
