import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/crash_reporter.dart';
import '../../core/db/local_projects.dart';

/// What a "Share to StoryForge" brought: video Uris (as strings) and/or plain text.
/// Mirrors `ShareResult` in `ShareIntentParser.kt`.
class ShareResult {
  const ShareResult({this.videoUris = const [], this.text});

  final List<String> videoUris;
  final String? text;

  /// Reads the map the native side sends, or null when it is not a usable share.
  static ShareResult? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final uris = raw['videoUris'];
    final text = raw['text'];
    final videos = [
      if (uris is List)
        for (final u in uris)
          if (u is String && u.isNotEmpty) u,
    ];
    final cleanText = text is String && text.trim().isNotEmpty ? text.trim() : null;
    if (videos.isEmpty && cleanText == null) return null;
    return ShareResult(videoUris: videos, text: cleanText);
  }

  /// Registers the Uris and text with the crash reporter so they never reach a log or report.
  void markSensitive() {
    final t = text;
    CrashReporter.addSensitive([...videoUris, if (t != null) t]);
  }
}

/// The routing decision for one share. The screens that act on it are built in task 11.2.
sealed class ShareDecision {
  const ShareDecision();
}

/// One video and at least one project with a video clip: pick the project, then run the
/// length/rights flow for [videoUri].
class ShareChooseProject extends ShareDecision {
  const ShareChooseProject(this.videoUri, this.projects);

  final String videoUri;

  /// Projects with at least one video clip, newest first.
  final List<ProjectSummary> projects;
}

/// More than one video: "one reference at a time", with an action that opens the file picker.
class ShareManyVideos extends ShareDecision {
  const ShareManyVideos();
  static const message = 'Only one reference video can be used at a time. Pick the one you want to use.';
  static const actionLabel = 'Open file picker';
}

/// A video was shared but no project has a video clip.
class ShareNoEligibleProject extends ShareDecision {
  const ShareNoEligibleProject();
  static const message =
      'To match a reference, you need a project with a video clip. Create one first, then share again.';
}

/// Text with no video (for example a web link). Nothing is fetched.
class ShareLinkOnly extends ShareDecision {
  const ShareLinkOnly();
  static const message =
      "Links can't be used as a reference. Save the video to your phone first, then pick it here. "
      "Use the app's own Save or Download option if it has one, or record your screen while it plays.";
}

/// Projects with at least one video clip (not just photos), newest first.
Future<List<ProjectSummary>> eligibleShareProjects(LocalProjects repo) async {
  final all = await repo.watchSummaries().first;
  final out = <ProjectSummary>[];
  for (final s in all) {
    if (s.clipCount == 0) continue;
    if ((await repo.clips(s.project.id)).any((c) => !c.isImage)) out.add(s);
  }
  out.sort((a, b) => b.project.createdAt.compareTo(a.project.createdAt));
  return out;
}

/// Pure routing rules (Requirements 1.9, 1.12, 1.13, 2.12). Makes no network request.
/// [eligible] is only read when the share carries exactly one video.
ShareDecision decideShare(ShareResult share, List<ProjectSummary> eligible) {
  if (share.videoUris.length > 1) return const ShareManyVideos();
  if (share.videoUris.isEmpty) return const ShareLinkOnly();
  if (eligible.isEmpty) return const ShareNoEligibleProject();
  return ShareChooseProject(share.videoUris.first, eligible);
}

/// The Dart end of `MethodChannel("dev.storyforge/share")`.
class ShareChannel {
  ShareChannel([MethodChannel? channel]) : _channel = channel ?? const MethodChannel(name);

  static const name = 'dev.storyforge/share';
  final MethodChannel _channel;

  /// Emits the share that launched the app (if any), then every later one. The handler is set
  /// before `getInitialShare`, which also tells the native side Dart is ready.
  Stream<ShareResult> shares() {
    late final StreamController<ShareResult> controller;
    controller = StreamController<ShareResult>(
      onListen: () async {
        _channel.setMethodCallHandler((call) async {
          if (call.method != 'onShare') return null;
          final s = ShareResult.fromMap(call.arguments);
          if (s != null && !controller.isClosed) controller.add(s);
          return null;
        });
        try {
          final s = ShareResult.fromMap(await _channel.invokeMethod<Object?>('getInitialShare'));
          if (s != null && !controller.isClosed) controller.add(s);
        } on MissingPluginException {
          // Not running on Android (or in a test): no shares arrive.
        } on PlatformException {
          // The native side could not read the launch intent: treat as no share.
        }
      },
      onCancel: () => _channel.setMethodCallHandler(null),
    );
    return controller.stream;
  }
}

final shareChannelProvider = Provider<ShareChannel>((ref) => ShareChannel());

/// Every share that reaches the app. Read once at bootstrap (see `routerProvider`).
final shareStreamProvider = StreamProvider<ShareResult>((ref) => ref.watch(shareChannelProvider).shares());

/// Shares waiting for the app to be ready to route them (for example while signed out).
/// Oldest first; the router takes them one at a time.
class PendingShares extends Notifier<List<ShareResult>> {
  @override
  List<ShareResult> build() => const [];

  void add(ShareResult share) {
    share.markSensitive();
    state = [...state, share];
  }

  /// Removes and returns the oldest share, or null when none waits.
  ShareResult? take() {
    if (state.isEmpty) return null;
    final first = state.first;
    state = state.sublist(1);
    return first;
  }

  /// Forgets the registered Uris once nothing is waiting any more.
  void releaseIfIdle() {
    if (state.isEmpty) CrashReporter.clearSensitive();
  }
}

final pendingSharesProvider = NotifierProvider<PendingShares, List<ShareResult>>(PendingShares.new);
