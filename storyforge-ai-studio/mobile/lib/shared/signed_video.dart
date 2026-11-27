import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

typedef VideoControllerFactory = VideoPlayerController Function(Uri url);

/// How players are made. Tests replace it with fakes (the native plugin is absent there).
final videoControllerFactoryProvider = Provider<VideoControllerFactory>((ref) => VideoPlayerController.networkUrl);

/// The player gave up after several fresh links in a short time, or a link could not be fetched.
class VideoUnavailable implements Exception {
  VideoUnavailable(this.detail);
  final String detail;

  @override
  String toString() => 'Video unavailable: $detail';
}

/// A video played from the server's short-lived signed links.
///
/// Links expire after SIGNED_URL_TTL_SECONDS (5 minutes by default). The player keeps fetching
/// byte ranges while it plays and seeks, so after that a request is refused with HTTP 403 and
/// video_player puts the controller into its error state. This session then fetches a fresh
/// link and resumes at the same position, playing again if it was playing. If renewal keeps
/// failing ([maxRenewals] within [window]) or a link cannot be fetched, it stops with [error]
/// so the screen shows a message and a retry, instead of a spinner that never ends.
class SignedVideoSession extends ChangeNotifier {
  SignedVideoSession({
    required this.fetchUrl,
    VideoControllerFactory? create,
    this.maxRenewals = 3,
    this.window = const Duration(minutes: 2),
  }) : _create = create ?? VideoPlayerController.networkUrl;

  final Future<Uri> Function() fetchUrl;
  final VideoControllerFactory _create;
  final int maxRenewals;
  final Duration window;

  VideoPlayerController? _controller;
  Object? _error;
  bool _busy = false;
  bool _disposed = false;
  Duration _position = Duration.zero;
  bool _playing = false;
  DateTime? _windowStart;
  int _windowRenewals = 0;
  int _renewals = 0;

  /// The current player. Replaced when a link is renewed; listen to this session to follow it.
  VideoPlayerController? get controller => _controller;

  /// Why the video cannot play; null while it can (or is still loading or renewing).
  Object? get error => _error;

  /// A frame can be shown and the controls used.
  bool get isReady => _error == null && _controller?.value.isInitialized == true;

  /// Fetching a fresh link after the player failed.
  bool get isRenewing => _error == null && _controller?.value.hasError == true;

  /// Links renewed so far (diagnostics and tests).
  int get renewals => _renewals;

  Future<void> open({bool play = false}) => _start(at: Duration.zero, play: play);

  /// After [error]: start again from the last good position.
  Future<void> retry() {
    _error = null;
    _windowStart = null;
    _windowRenewals = 0;
    notifyListeners();
    return _start(at: _position, play: false);
  }

  Future<void> _start({required Duration at, required bool play}) async {
    if (_busy || _disposed) return;
    _busy = true;
    VideoPlayerController? next;
    try {
      final url = await fetchUrl();
      if (_disposed) return;
      next = _create(url);
      await next.initialize();
      if (_disposed) {
        await next.dispose();
        return;
      }
      if (at > Duration.zero) await next.seekTo(at);
      if (play) await next.play();
      final old = _controller;
      old?.removeListener(_onValue);
      _controller = next..addListener(_onValue);
      _error = null;
      _record(next.value);
      notifyListeners();
      // Not on screen any more: the preview stops showing a controller once it reports an error.
      await old?.dispose();
    } catch (e) {
      if (next != null && !identical(next, _controller)) await next.dispose();
      if (_disposed) return;
      _error = e is VideoUnavailable ? e : VideoUnavailable(e.toString());
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  void _record(VideoPlayerValue v) {
    if (!v.isInitialized || v.hasError) return;
    _position = v.position;
    _playing = v.isPlaying;
  }

  void _onValue() {
    final c = _controller;
    if (c == null || _disposed) return;
    final v = c.value;
    if (!v.hasError) {
      _record(v);
      return;
    }
    if (_busy || _error != null) return;
    final now = DateTime.now();
    if (_windowStart == null || now.difference(_windowStart!) > window) {
      _windowStart = now;
      _windowRenewals = 0;
    }
    if (_windowRenewals >= maxRenewals) {
      _error = VideoUnavailable(v.errorDescription ?? 'the player failed');
      notifyListeners();
      return;
    }
    _windowRenewals++;
    _renewals++;
    if (kDebugMode) debugPrint('StoryForge video: player error (${v.errorDescription}); renewing the link');
    notifyListeners(); // show "Reconnecting" instead of the stale frame
    unawaited(_start(at: _position, play: _playing));
  }

  @override
  void dispose() {
    _disposed = true;
    _controller?.removeListener(_onValue);
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }
}
