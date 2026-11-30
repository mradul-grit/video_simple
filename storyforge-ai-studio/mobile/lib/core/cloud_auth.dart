import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Where real accounts live. The server publishes these public values in /system/info; the app
/// keeps a copy so it can restore the session (and finish a sign-in link) before the network
/// answers.
class CloudAuthConfig {
  const CloudAuthConfig({required this.url, required this.publishableKey});

  final String url;
  final String publishableKey;

  Map<String, String> toJson() => {'url': url, 'key': publishableKey};

  static CloudAuthConfig? fromJson(Object? j) {
    if (j is! Map) return null;
    final url = j['url'], key = j['key'];
    if (url is! String || key is! String || url.isEmpty || key.isEmpty) return null;
    return CloudAuthConfig(url: url, publishableKey: key);
  }

  @override
  bool operator ==(Object other) =>
      other is CloudAuthConfig && other.url == url && other.publishableKey == publishableKey;

  @override
  int get hashCode => Object.hash(url, publishableKey);
}

/// A sign-in step the user can fix, worded for them.
class CloudAuthException implements Exception {
  const CloudAuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Email sign-in-link accounts. The app only ever holds the user's own access token.
abstract interface class CloudAuth {
  /// Starts from the configuration saved on this device, if any, and returns the current access
  /// token (null when signed out or never configured).
  Future<String?> restore();

  /// Emails [email] a sign-in link that opens this app.
  Future<void> sendLink(CloudAuthConfig config, String email);

  /// The access token after each sign-in and refresh, and null after sign-out.
  Stream<String?> get tokens;

  String? get accessToken;
  String? get email;

  Future<void> signOut();
}

/// [CloudAuth] backed by Supabase Auth (PKCE email link, auto-refreshing session).
class SupabaseCloudAuth implements CloudAuth {
  static const redirectUrl = 'dev.storyforge.storyforge://login-callback';
  static const _prefsKey = 'sf_cloud_auth_config';

  final _tokens = StreamController<String?>.broadcast();
  CloudAuthConfig? _active;
  StreamSubscription<AuthState>? _sub;

  GoTrueClient? get _auth => _active == null ? null : Supabase.instance.client.auth;

  @override
  Stream<String?> get tokens => _tokens.stream;

  @override
  String? get accessToken => _auth?.currentSession?.accessToken;

  @override
  String? get email => _auth?.currentUser?.email;

  @override
  Future<String?> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    final saved = raw == null ? null : CloudAuthConfig.fromJson(jsonDecode(raw));
    if (saved == null) return null;
    await _start(saved);
    return accessToken;
  }

  /// Supabase can be started once per app run; a different project needs a restart.
  Future<void> _start(CloudAuthConfig config) async {
    if (_active == config) return;
    if (_active != null) {
      throw const CloudAuthException('This server uses a different account system. Close and reopen the app.');
    }
    await Supabase.initialize(url: config.url, anonKey: config.publishableKey);
    _active = config;
    _sub = Supabase.instance.client.auth.onAuthStateChange.listen(
      (s) => _tokens.add(s.session?.accessToken),
      onError: (_) {}, // a bad or expired link: the user stays signed out and can ask again
    );
  }

  @override
  Future<void> sendLink(CloudAuthConfig config, String email) async {
    await _start(config);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(config.toJson()));
    try {
      await _auth!.signInWithOtp(email: email, emailRedirectTo: redirectUrl);
    } on AuthException catch (e) {
      throw CloudAuthException(_friendly(e));
    }
  }

  @override
  Future<void> signOut() async {
    final auth = _auth;
    if (auth == null) return;
    try {
      await auth.signOut();
    } on AuthException {
      // Offline: the local session is cleared anyway; the token simply expires on the server.
    }
  }

  static String _friendly(AuthException e) {
    final code = e.statusCode;
    if (code == '429' || e.message.toLowerCase().contains('rate limit')) {
      return 'Too many sign-in emails were sent. Wait a few minutes and try again.';
    }
    if (code == '400' || code == '422') return 'That email address was not accepted. Check it and try again.';
    return 'Could not send the sign-in email (${e.message}).';
  }

  void dispose() {
    _sub?.cancel();
    _tokens.close();
  }
}
