import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'cloud_auth.dart';
import 'config.dart';
import 'models.dart';
import 'server_address.dart';

/// Stores the session token in the platform keystore (Android Keystore / iOS Keychain).
abstract interface class TokenStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> clear();
}

class SecureTokenStore implements TokenStore {
  static const _key = 'sf_session_token';
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String token) => _storage.write(key: _key, value: token);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

final serverAddressStoreProvider = Provider<ServerAddressStore>((ref) => PrefsServerAddressStore());

/// The address saved on this device when the app started (main.dart reads it first).
final savedServerAddressProvider = Provider<String?>((ref) => null);

/// The server the app talks to: the user's choice, else the build's default.
class ServerAddressController extends Notifier<String> {
  @override
  String build() => ref.watch(savedServerAddressProvider) ?? AppConfig.apiBaseUrl;

  /// Use [address] (already normalised), or null for the build's default. Saved on the device.
  Future<void> change(String? address) async {
    final custom = address == null || address == AppConfig.apiBaseUrl ? null : address;
    await ref.read(serverAddressStoreProvider).write(custom);
    state = custom ?? AppConfig.apiBaseUrl;
  }
}

final serverAddressProvider = NotifierProvider<ServerAddressController, String>(ServerAddressController.new);

final apiBaseUrlProvider = Provider<String>((ref) => ref.watch(serverAddressProvider));
final apiProvider = Provider<StoryForgeApi>(
  (ref) =>
      DioStoryForgeApi(baseUrl: ref.watch(apiBaseUrlProvider))
        ..enableTokenRefresh(({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force)),
);

/// Off in widget tests, where the native video plugin is not available.
final videoPreviewEnabledProvider = Provider<bool>((ref) => true);
final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final cloudAuthProvider = Provider<CloudAuth>((ref) {
  final auth = SupabaseCloudAuth();
  ref.onDispose(auth.dispose);
  return auth;
});

/// Who is signed in. The state is the token given at sign-in and changes only on sign-in and
/// sign-out, so screens do not reload when the token is refreshed in the background (about
/// hourly). Requests read the freshest token from [currentToken] through the API client.
///
/// A real account (email sign-in link) wins over a development token kept from earlier.
class SessionController extends AsyncNotifier<String?> {
  String? _token;
  bool _cloud = false;
  bool _ready = false;

  /// The token to send right now (refreshed in the background for real accounts).
  String? get currentToken => _token;

  /// True when signed in with a real account rather than a development token.
  bool get isCloudAccount => _cloud;

  String? get email => _cloud ? ref.read(cloudAuthProvider).email : null;

  @override
  Future<String?> build() async {
    final cloud = ref.read(cloudAuthProvider);
    final sub = cloud.tokens.listen(_onCloudToken);
    ref.onDispose(sub.cancel);
    try {
      await cloud.restore();
    } catch (_) {
      // Saved configuration unusable: fall back to a development token or the sign-in screen.
    }
    // Read after restore: an emailed link that opened the app may have signed in meanwhile.
    final cloudToken = cloud.accessToken;
    _cloud = cloudToken != null;
    _set(cloudToken ?? await ref.read(tokenStoreProvider).read());
    _ready = true;
    return _token;
  }

  /// A token that is valid now. Real accounts refresh it first when needed; [force] is used after
  /// a 401. A refused refresh ends the session (the user signs in again), a network error does not.
  Future<String?> freshToken({bool force = false}) async {
    if (!_cloud) return _token;
    final t = await ref.read(cloudAuthProvider).freshToken(force: force);
    if (t == null) {
      if (force) unawaited(signOut());
      return _token;
    }
    if (t != _token) _set(t);
    return t;
  }

  void _set(String? token) {
    _token = token;
    ref.read(apiProvider).setToken(token);
  }

  void _onCloudToken(String? token) {
    if (!_ready) return; // build() reads the latest token itself
    if (token == null) {
      if (!_cloud) return;
      _cloud = false;
      _set(null);
      state = const AsyncData(null);
      return;
    }
    final wasSignedIn = _cloud && _token != null;
    _cloud = true;
    _set(token);
    if (!wasSignedIn) {
      ref.read(tokenStoreProvider).clear(); // a real account replaces any development token
      state = AsyncData(token);
    }
  }

  /// Emails a sign-in link. Opening it on this phone signs in (see [_onCloudToken]).
  Future<void> sendSignInLink(CloudAuthConfig config, String email) =>
      ref.read(cloudAuthProvider).sendLink(config, email);

  /// Signs in (or, with [create], signs up) with a password; the session arrives on the token stream.
  Future<void> signInWithPassword(CloudAuthConfig config, String email, String password, {bool create = false}) =>
      ref.read(cloudAuthProvider).signInWithPassword(config, email, password, create: create);

  Future<void> signInDev(String email) async {
    final token = await ref.read(apiProvider).devLogin(email);
    await ref.read(tokenStoreProvider).write(token);
    _cloud = false;
    _set(token);
    state = AsyncData(token);
  }

  /// Deletes everything this account has on the server, then signs out. Throws (still signed
  /// in) when the server refuses, so the user can read why and try again.
  Future<void> deleteAccount() async {
    await ref.read(apiProvider).deleteAccount();
    await signOut();
  }

  Future<void> signOut() async {
    final wasCloud = _cloud;
    _cloud = false;
    _set(null);
    state = const AsyncData(null);
    await ref.read(tokenStoreProvider).clear();
    if (wasCloud) await ref.read(cloudAuthProvider).signOut();
  }
}

final sessionProvider = AsyncNotifierProvider<SessionController, String?>(SessionController.new);

final systemInfoProvider = FutureProvider<SystemInfo>((ref) => ref.watch(apiProvider).systemInfo());

final projectsProvider = FutureProvider.autoDispose<List<Project>>((ref) async {
  await ref.watch(sessionProvider.future);
  return ref.watch(apiProvider).listProjects();
});

final projectProvider = FutureProvider.autoDispose.family<Project, String>((ref, id) async {
  await ref.watch(sessionProvider.future);
  return ref.watch(apiProvider).getProject(id);
});

final mediaProvider = FutureProvider.autoDispose.family<List<MediaAsset>, String>((ref, id) async {
  await ref.watch(sessionProvider.future);
  return ref.watch(apiProvider).listMedia(id);
});

final analysisProvider = FutureProvider.autoDispose.family<AnalysisResult, String>((ref, id) async {
  await ref.watch(sessionProvider.future);
  return ref.watch(apiProvider).getAnalysis(id);
});

/// The editor's own copy of the analysis. Nothing else watches it, so it is fetched fresh every
/// time the editor opens and disposed when it closes. Sharing [analysisProvider] would hand a
/// reopened editor the stale copy the project screen underneath is still holding, hiding edits
/// the server already has.
final editorAnalysisProvider = FutureProvider.autoDispose.family<AnalysisResult, String>((ref, id) async {
  await ref.watch(sessionProvider.future);
  return ref.watch(apiProvider).getAnalysis(id);
});

final exportsProvider = FutureProvider.autoDispose.family<List<RenderJob>, String>((ref, id) async {
  await ref.watch(sessionProvider.future);
  return ref.watch(apiProvider).listExports(id);
});

/// Exports across all of the user's projects, newest first, with the project title.
final allExportsProvider = FutureProvider.autoDispose<List<(Project, RenderJob)>>((ref) async {
  final projects = await ref.watch(projectsProvider.future);
  final api = ref.watch(apiProvider);
  final lists = await Future.wait(projects.map((p) async => [for (final r in await api.listExports(p.id)) (p, r)]));
  final all = lists.expand((x) => x).toList()..sort((a, b) => b.$2.createdAt.compareTo(a.$2.createdAt));
  return all;
});
