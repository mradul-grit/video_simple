/// The screen behind "Match a reference" (Requirements 1.2 to 1.4, 2.1 to 2.5, 2.11, 3.1, 3.2, 18.3,
/// 18.4, 19.1 to 19.4, 20.5, 20.9, 20.10): the length and file note with the saved styles above
/// "Pick a new reference video", the file picker, the length checks, the Rights_Confirmation, the
/// progress with Cancel and the Problem_Messages.
///
/// The flow state (checks, analysis, progress, retry, cancel) lives in [StyleController]; this file
/// only draws it and does the checks that need the picked file before the analysis starts.
///
/// Hand-off: when the flow reaches [StylePhase.ready] (a measured or a saved style), [onProfileReady]
/// is called once. Task 11.4 uses it to open the Style_Summary sheet.
library;

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../shared/widgets.dart';
import '../projects/clip_importer.dart';
import 'saved_styles.dart';
import 'style_analyzer.dart';
import 'style_controller.dart';

/// Problem_Message codes of the checks made here, before the analysis starts.
const String kReferenceTooLongCode = 'TOO_LONG';
const String kReferenceTooShortCode = 'TOO_SHORT';
const String kReferenceAccessDeniedCode = 'ACCESS_DENIED';

/// Called once when the flow has a profile to show in the Style_Summary.
typedef ProfileReadyCallback = void Function(BuildContext context);

/// Opens the system picker for one video file on the phone. Null when the user cancels. Replaced
/// with a fake in widget tests.
final referencePickerProvider = Provider<Future<PickedVideo?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(
      type: FileType.video,
      // Read in place: the reference is never copied (Requirement 1.8).
      androidOptions: const FilePickerAndroidOptions(safOptions: AndroidSAFOptions(copyToCache: false)),
    );
    if (files.isEmpty) return null;
    final f = files.first;
    return (uri: f.path ?? f.uri.toString(), name: f.name);
  },
);

/// "3.5 seconds" or "200 seconds".
String formatReferenceLength(double seconds) {
  final n = seconds < 10 ? seconds.toStringAsFixed(1) : seconds.round().toString();
  return '$n seconds';
}

/// The Problem_Message for a reference of [durationMs] outside 5 to 180 seconds, or null when the
/// length is fine (Requirements 2.3 and 2.4). The message names the length and the limit.
ReferenceProblem? checkReferenceLength(int durationMs) {
  final s = durationMs / 1000;
  if (s > kMaxReferenceDurationS) {
    return ReferenceProblem(
      code: kReferenceTooLongCode,
      message:
          'This video is ${formatReferenceLength(s)} long. The longest reference is '
          '${kMaxReferenceDurationS.round()} seconds. Pick a shorter video.',
    );
  }
  if (s < kMinReferenceDurationS) {
    return ReferenceProblem(
      code: kReferenceTooShortCode,
      message:
          'This video is ${formatReferenceLength(s)} long. The shortest reference is '
          '${kMinReferenceDurationS.round()} seconds. Pick a longer video.',
    );
  }
  return null;
}

/// The Problem_Message for a picked file the phone could not probe (Requirements 2.1, 2.2, 2.5).
ReferenceProblem referenceProbeProblem(Object error) {
  if (error is PlatformException) {
    if (error.code == 'PROBE_NO_VIDEO') return mapReferenceError('REF_NO_VIDEO_TRACK') as ReferenceProblem;
    final text = '${error.code} ${error.message} ${error.details}'.toLowerCase();
    if (text.contains('permission') || text.contains('security') || text.contains('eacces')) {
      return const ReferenceProblem(
        code: kReferenceAccessDeniedCode,
        message: 'StoryForge cannot open this file any more. Pick the file again.',
      );
    }
  }
  return mapReferenceError('REF_UNREADABLE') as ReferenceProblem;
}

String _titleFor(String code) => switch (code) {
  ReferenceProblem.unreadable => "Can't read this video",
  ReferenceProblem.noVideoTrack => 'No picture in this file',
  ReferenceProblem.outOfMemory => 'The phone ran out of memory',
  ReferenceProblem.tooWarm => 'The phone is too warm',
  ReferenceProblem.tempLimit => 'The video needs too much space',
  ReferenceProblem.failed => "The analysis didn't finish",
  ReferenceProblem.nothingMeasured => "Can't use this video",
  kLowStorageCode => 'Not enough free space',
  kAnalysisBusyCode => 'Another analysis is running',
  kReferenceTooLongCode => 'This video is too long',
  kReferenceTooShortCode => 'This video is too short',
  kReferenceAccessDeniedCode => 'No access to this video',
  _ => 'Something went wrong',
};

/// Opens the flow for [projectId] as a full screen. [onProfileReady] gets the flow's context.
Future<void> showReferencePickerFlow(
  BuildContext context, {
  required String projectId,
  ProfileReadyCallback? onProfileReady,
  PickedVideo? sharedReference,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder:
        (_) =>
            ReferencePickerFlow(projectId: projectId, onProfileReady: onProfileReady, sharedReference: sharedReference),
  ),
);

class ReferencePickerFlow extends ConsumerStatefulWidget {
  const ReferencePickerFlow({super.key, required this.projectId, this.onProfileReady, this.sharedReference});

  final String projectId;

  /// Hand-off to the Style_Summary (task 11.4). Called once per time the flow reaches `ready`.
  final ProfileReadyCallback? onProfileReady;

  /// A video shared into the app (Requirement 1.10): used instead of the picker the first time
  /// the user continues from the note.
  final PickedVideo? sharedReference;

  @override
  ConsumerState<ReferencePickerFlow> createState() => _ReferencePickerFlowState();
}

class _ReferencePickerFlowState extends ConsumerState<ReferencePickerFlow> {
  ReferenceProblem? _local;
  bool _checking = false;
  late PickedVideo? _shared = widget.sharedReference;

  StyleController get _ctl => ref.read(styleControllerProvider(widget.projectId).notifier);

  Future<void> _pick() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _local = null;
    });
    try {
      final PickedVideo? picked;
      try {
        final shared = _shared;
        _shared = null;
        picked = shared ?? await ref.read(referencePickerProvider)();
      } on Object {
        _fail(referenceProbeProblem(Object()));
        return;
      }
      if (picked == null || !mounted) return;

      final int durationMs;
      try {
        final info = await ref.read(mediaEngineProvider).probe(picked.uri);
        if (info.isImage ?? false) {
          _fail(mapReferenceError('REF_NO_VIDEO_TRACK') as ReferenceProblem);
          return;
        }
        durationMs = info.durationMs;
      } on Object catch (e) {
        _fail(referenceProbeProblem(e));
        return;
      }
      if (!mounted) return;
      if (durationMs <= 0) {
        _fail(referenceProbeProblem(Object()));
        return;
      }
      final tooLongOrShort = checkReferenceLength(durationMs);
      if (tooLongOrShort != null) {
        _fail(tooLongOrShort);
        return;
      }

      final agreed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _RightsDialog(),
      );
      if (!mounted) return;
      if (agreed != true) {
        // Declined: nothing was started and nothing changed (Requirement 3.2).
        await Navigator.of(context).maybePop();
        return;
      }
      await _ctl.start(picked.uri, fileName: picked.name);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _fail(ReferenceProblem p) {
    if (mounted) setState(() => _local = p);
  }

  Future<void> _pickAnother() async {
    _ctl.dismiss();
    await _pick();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(styleControllerProvider(widget.projectId));
    ref.listen(styleControllerProvider(widget.projectId), (prev, next) {
      final was = prev?.phase;
      if (next.phase == StylePhase.ready && was != StylePhase.ready && was != StylePhase.applied) {
        widget.onProfileReady?.call(context);
      }
    });

    final Widget body;
    final local = _local;
    if (local != null && !state.busy) {
      body = _ProblemBody(problem: local, actionLabel: 'Pick another video', onAction: _pick);
    } else {
      body = switch (state.phase) {
        StylePhase.idle => _NoteBody(
          busy: _checking,
          onPick: _pick,
          onUseSaved: (s) => _ctl.useSaved(s),
          onDeleteSaved: (s) => _confirmDelete(s),
        ),
        StylePhase.lowBatteryWarning => _MessageBody(
          icon: Icons.battery_alert_rounded,
          title: 'The analysis uses battery',
          message:
              'Your battery is below 15% and the phone is not charging. '
              'You can continue or cancel and charge the phone first.',
          actionLabel: 'Continue',
          onAction: _ctl.confirmLowBattery,
          secondaryLabel: 'Cancel',
          onSecondary: _ctl.cancel,
        ),
        StylePhase.waitingForExport => _MessageBody(
          icon: Icons.hourglass_top_rounded,
          title: 'Waiting for the export',
          message: 'The analysis starts when your export has finished.',
          actionLabel: 'Cancel',
          onAction: _ctl.cancel,
        ),
        StylePhase.analysing => _ProgressBody(stage: state.stage, progress: state.progress, onCancel: _ctl.cancel),
        StylePhase.ready || StylePhase.applied => _MessageBody(
          icon: Icons.check_circle_outline_rounded,
          title: 'Style ready',
          message: 'The style of the reference is ready to look at.',
          actionLabel: 'Open style summary',
          onAction: () => widget.onProfileReady?.call(context),
        ),
        StylePhase.problem || StylePhase.stopped => _ProblemBody(
          problem: state.problem!,
          actionLabel: 'Pick another video',
          onAction: _pickAnother,
          retryLabel: state.canRetry && state.problem!.retryable ? 'Try again' : null,
          onRetry: _ctl.retry,
        ),
        StylePhase.cancelled => _MessageBody(
          icon: Icons.cancel_outlined,
          title: 'Analysis cancelled',
          message: 'Your project is unchanged.',
          actionLabel: state.canRetry ? 'Try again' : 'Pick another video',
          onAction: state.canRetry ? _ctl.retry : _pickAnother,
          secondaryLabel: state.canRetry ? 'Pick another video' : null,
          onSecondary: _pickAnother,
        ),
      };
    }
    return Scaffold(appBar: AppBar(title: const Text('Match a reference')), body: SafeArea(child: body));
  }

  Future<void> _confirmDelete(SavedStyle s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('Delete this saved style?'),
            content: Text('\u201c${s.name}\u201d will be removed from this phone.'),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep')),
              TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
            ],
          ),
    );
    if (ok == true) await _ctl.deleteSaved(s.id);
  }
}

class _NoteBody extends ConsumerWidget {
  const _NoteBody({required this.busy, required this.onPick, required this.onUseSaved, required this.onDeleteSaved});

  final bool busy;
  final VoidCallback onPick;
  final void Function(SavedStyle) onUseSaved;
  final void Function(SavedStyle) onDeleteSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final saved = ref.watch(savedStylesProvider);
    return ListView(
      padding: const EdgeInsets.all(SfSpace.lg),
      children: [
        Text('Edit like a video you like', style: t.titleLarge),
        const SizedBox(height: SfSpace.sm),
        Text(
          'The reference must be a video file saved on this phone. It cannot be a link. '
          'It must be 5 to 180 seconds long. The video stays on your phone.',
          style: t.bodyMedium,
        ),
        const SizedBox(height: SfSpace.lg),
        saved.when(
          data:
              (styles) =>
                  styles.isEmpty
                      ? const SizedBox.shrink()
                      : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SectionHeader('Saved styles'),
                          for (final s in styles)
                            ListTile(
                              key: ValueKey('saved-${s.id}'),
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.style_outlined),
                              title: Text(s.name),
                              onTap: () => onUseSaved(s),
                              trailing: IconButton(
                                tooltip: 'Delete ${s.name}',
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: () => onDeleteSaved(s),
                              ),
                            ),
                          const SizedBox(height: SfSpace.lg),
                        ],
                      ),
          loading: () => const SizedBox.shrink(),
          error: (_, _) => const SizedBox.shrink(),
        ),
        PrimaryButton(
          label: 'Pick a new reference video',
          icon: Icons.video_library_outlined,
          onPressed: onPick,
          busy: busy,
        ),
      ],
    );
  }
}

class _ProgressBody extends StatelessWidget {
  const _ProgressBody({required this.stage, required this.progress, required this.onCancel});

  final String stage;
  final double progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final percent = (progress.clamp(0.0, 1.0) * 100).round();
    final stageText = stage.isEmpty ? 'Starting' : stage;
    return Padding(
      padding: const EdgeInsets.all(SfSpace.xl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            label: '$stageText, $percent percent',
            child: ExcludeSemantics(
              child: Column(
                children: [
                  Text(stageText, style: t.titleMedium, textAlign: TextAlign.center),
                  const SizedBox(height: SfSpace.md),
                  LinearProgressIndicator(value: progress.clamp(0.0, 1.0)),
                  const SizedBox(height: SfSpace.sm),
                  Text('$percent%', style: t.bodyMedium),
                ],
              ),
            ),
          ),
          const SizedBox(height: SfSpace.xl),
          OutlinedButton(onPressed: onCancel, child: const Text('Cancel')),
        ],
      ),
    );
  }
}

/// A [MessageView] with room for a second, quieter action under it.
class _MessageBody extends StatelessWidget {
  const _MessageBody({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final bool isError;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: MessageView(
          icon: icon,
          title: title,
          message: message,
          actionLabel: actionLabel,
          onAction: onAction,
          isError: isError,
        ),
      ),
      if (secondaryLabel != null)
        Padding(
          padding: const EdgeInsets.only(bottom: SfSpace.lg),
          child: TextButton(onPressed: onSecondary, child: Text(secondaryLabel!)),
        ),
    ],
  );
}

class _ProblemBody extends StatelessWidget {
  const _ProblemBody({
    required this.problem,
    required this.actionLabel,
    required this.onAction,
    this.retryLabel,
    this.onRetry,
  });

  final ReferenceProblem problem;
  final String actionLabel;
  final VoidCallback onAction;
  final String? retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    // "Try again" leads when it helps; picking another video is then the quieter action.
    final retry = retryLabel != null && onRetry != null;
    return _MessageBody(
      icon: Icons.error_outline_rounded,
      title: _titleFor(problem.code),
      message: problem.message,
      actionLabel: retry ? retryLabel! : actionLabel,
      onAction: retry ? onRetry! : onAction,
      secondaryLabel: retry ? actionLabel : null,
      onSecondary: retry ? onAction : null,
      isError: true,
    );
  }
}

class _RightsDialog extends StatelessWidget {
  const _RightsDialog();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Use as inspiration only'),
    content: const Text(
      'I confirm that I use this video only as inspiration for the style of my own video. '
      'Nothing from it is copied into my video, and it never leaves my phone.',
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
      TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('I confirm')),
    ],
  );
}
