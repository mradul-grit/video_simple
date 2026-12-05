import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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

  /// Signs in with [email] and [password]; [create] makes the account first. The session then
  /// arrives on [tokens], as with a link.
  Future<void> signInWithPassword(CloudAuthConfig config, String email, String password, {bool create = false});

  /// The access token after each sign-in and refresh, and null after sign-out.
  Stream<String?> get tokens;

  String? get accessToken;
  String? get email;

  /// A token that is valid now: refreshed first when it has expired or is about to ([force]
  /// refreshes regardless, after the server answered 401). Null when there is no session or the
  /// refresh was refused (the session is over).
  Future<String?> freshToken({bool force = false});

  Future<void> signOut();
}

/// Supabase session storage in the Android Keystore (flutter_secure_storage) instead of plain
/// SharedPreferences: the refresh token is a long-lived credential.
class _SecureSessionStorage extends LocalStorage {
  _SecureSessionStorage() : super();
  static const _key = 'sf_supabase_session';
  final _s = const FlutterSecureStorage();

  @override
  Future<void> initialize() async {}
  @override
  Future<bool> hasAccessToken() async => (await _s.read(key: _key)) != null;
  @override
  Future<String?> accessToken() => _s.read(key: _key);
  @override
  Future<void> removePersistedSession() => _s.delete(key: _key);
  @override
  Future<void> persistSession(String persistSessionString) => _s.write(key: _key, value: persistSessionString);
}

class _SecurePkceStorage extends GotrueAsyncStorage {
  const _SecurePkceStorage();
  static const _prefix = 'sf_pkce_';
  final _s = const FlutterSecureStorage();

  @override
  Future<String?> getItem({required String key}) => _s.read(key: '$_prefix$key');
  @override
  Future<void> removeItem({required String key}) => _s.delete(key: '$_prefix$key');
  @override
  Future<void> setItem({required String key, required String value}) => _s.write(key: '$_prefix$key', value: value);
}

/// [CloudAuth] backed by Supabase Auth (PKCE email link, auto-refreshing session).
class SupabaseCloudAuth implements CloudAuth {
  static const redirectUrl = 'dev.storyforge.storyforge://login-callback';
  static const _prefsKey = 'sf_cloud_auth_config';

  final _tokens = StreamController<String?>.broadcast();
  CloudAuthConfig? _active;
  StreamSubscription<AuthState>? _sub;
  Future<String?>? _refreshing;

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
    CloudAuthConfig? saved;
    try {
      saved = raw == null ? null : CloudAuthConfig.fromJson(jsonDecode(raw));
    } on FormatException {
      saved = null;
    }
    if (saved == null) return null;
    await _start(saved);
    // The saved session may be expired (cold start): refresh it before anyone uses it.
    return freshToken();
  }

  /// Starts Supabase for [config]. A different project (a rotated key, a move from staging to
  /// production) replaces the running one instead of blocking sign-in until the app is cleared.
  Future<void> _start(CloudAuthConfig config) async {
    if (_active == config) return;
    if (_active != null) {
      await _sub?.cancel();
      await Supabase.instance.dispose();
      _active = null;
    }
    await Supabase.initialize(
      url: config.url,
      publishableKey: config.publishableKey,
      authOptions: FlutterAuthClientOptions(
        localStorage: _SecureSessionStorage(),
        pkceAsyncStorage: const _SecurePkceStorage(),
      ),
    );
    _active = config;
    _sub = Supabase.instance.client.auth.onAuthStateChange.listen(
      (s) => _tokens.add(s.session?.accessToken),
      onError: (_) {}, // a bad or expired link: the user stays signed out and can ask again
    );
  }

  @override
  Future<String?> freshToken({bool force = false}) {
    final auth = _auth;
    final session = auth?.currentSession;
    if (auth == null || session == null) return Future.value(null);
    final expiresAt = session.expiresAt; // seconds since the epoch
    final soon = expiresAt != null && expiresAt * 1000 - DateTime.now().millisecondsSinceEpoch < 60000;
    if (!force && !soon && !session.isExpired) return Future.value(session.accessToken);
    // One refresh at a time: parallel requests all wait for the same answer.
    return _refreshing ??= () async {
      try {
        final r = await auth.refreshSession();
        return r.session?.accessToken;
      } on AuthException catch (e) {
        // A refused refresh token ends the session; a network error only fails this attempt.
        final dead = e.statusCode == '400' || e.statusCode == '401' || e.statusCode == '403';
        return dead ? null : session.accessToken;
      } on Object {
        return session.accessToken;
      } finally {
        _refreshing = null;
      }
    }();
  }

  @override
  Future<void> sendLink(CloudAuthConfig config, String email) async {
    await _start(config);
    try {
      await _auth!.signInWithOtp(email: email, emailRedirectTo: redirectUrl);
    } on AuthException catch (e) {
      throw CloudAuthException(_friendly(e));
    }
    // Saved only once the project answered, so a typo never replaces a working configuration.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(config.toJson()));
  }

  @override
  Future<void> signInWithPassword(CloudAuthConfig config, String email, String password, {bool create = false}) async {
    await _start(config);
    final AuthResponse r;
    try {
      r =
          create
              ? await _auth!.signUp(email: email, password: password)
              : await _auth!.signInWithPassword(email: email, password: password);
    } on AuthException catch (e) {
      throw CloudAuthException(_friendlyPassword(e, create: create));
    }
    if (r.session == null) {
      // The project asks new accounts to confirm their email first.
      throw const CloudAuthException('Open the confirmation email we sent, then sign in here.');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(config.toJson()));
  }

  static String _friendlyPassword(AuthException e, {required bool create}) {
    final m = e.message.toLowerCase();
    if (e.statusCode == '429' || m.contains('rate limit')) return 'Too many tries. Wait a few minutes and try again.';
    if (m.contains('already registered') || m.contains('already exists')) {
      return 'There is already an account with this email. Sign in instead.';
    }
    if (m.contains('invalid login credentials')) return 'Wrong email or password.';
    if (m.contains('password')) return 'Choose a longer password (at least 8 characters).';
    if (m.contains('email not confirmed')) return 'Confirm your email first (check your inbox), then sign in.';
    return create ? 'Could not create the account (${e.message}).' : 'Could not sign in (${e.message}).';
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
