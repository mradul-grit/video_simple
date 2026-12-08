/// What the user sees after "Share to StoryForge" (Requirements 1.9, 1.10, 1.12, 1.13, 2.12): the
/// project picker for one video, or a Problem_Message for several videos, no eligible project and
/// a shared link. No case makes a network request; links are never opened.
///
/// After a project is chosen, the reference flow opens at its length/file note and uses the shared
/// video as the first pick, then the length checks and the Rights_Confirmation run as usual.
/// When the flow has a profile, the user is taken to the editor of that project with the
/// Style_Summary sheet open on top.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db/db_providers.dart';
import '../../shared/widgets.dart';
import 'reference_picker_flow.dart';
import 'share_intent.dart';
import 'share_project_picker.dart';
import 'style_summary_sheet.dart';

class ShareEntryScreen extends ConsumerStatefulWidget {
  const ShareEntryScreen({super.key, required this.decision});

  final ShareDecision decision;

  @override
  ConsumerState<ShareEntryScreen> createState() => _ShareEntryScreenState();
}

class _ShareEntryScreenState extends ConsumerState<ShareEntryScreen> {
  late final PendingShares _pending;
  late ShareDecision _decision = widget.decision;
  String? _pickedName;
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    _pending = ref.read(pendingSharesProvider.notifier);
  }

  @override
  void dispose() {
    // Forget the shared Uri once the screen is gone and no other share waits.
    scheduleMicrotask(() {
      try {
        _pending.releaseIfIdle();
      } on Object {
        // The provider scope is already gone (app shutdown): nothing is left to release.
      }
    });
    super.dispose();
  }

  void _close() => context.go('/');

  void _choose(String videoUri, String projectId) {
    final router = GoRouter.of(context);
    unawaited(
      showReferencePickerFlow(
        context,
        projectId: projectId,
        sharedReference: (uri: videoUri, name: _pickedName),
        onProfileReady: (_) {
          // Editor of the project first, then the summary sheet over it.
          router.go('/p/$projectId');
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final ctx = router.routerDelegate.navigatorKey.currentContext;
            if (ctx != null && ctx.mounted) unawaited(showStyleSummary(ctx, projectId));
          });
        },
      ),
    );
  }

  /// "Open file picker" after several videos were shared: one pick, then the same project step.
  Future<void> _openPicker() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await ref.read(referencePickerProvider)();
      if (picked == null || !mounted) return;
      final eligible = await eligibleShareProjects(ref.read(localProjectsRepoProvider));
      if (!mounted) return;
      setState(() {
        _pickedName = picked.name;
        _decision = decideShare(ShareResult(videoUris: [picked.uri]), eligible);
      });
    } on Object {
      // The picker failed or was closed: stay on the message so the user can try again.
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _decision;
    final Widget body = switch (d) {
      ShareChooseProject() => ShareProjectPicker(
        projects: d.projects,
        onChosen: (s) => _choose(d.videoUri, s.project.id),
      ),
      ShareManyVideos() => _Message(
        icon: Icons.video_library_outlined,
        title: 'One reference at a time',
        message: ShareManyVideos.message,
        actionLabel: ShareManyVideos.actionLabel,
        onAction: _picking ? null : _openPicker,
        onClose: _close,
      ),
      ShareNoEligibleProject() => _Message(
        icon: Icons.movie_creation_outlined,
        title: 'Needs a project with a video clip',
        message: ShareNoEligibleProject.message,
        actionLabel: 'Create a project',
        onAction: () => context.go('/new'),
        onClose: _close,
      ),
      ShareLinkOnly() => _Message(
        icon: Icons.link_off_rounded,
        title: "Links can't be used",
        message: ShareLinkOnly.message,
        onClose: _close,
      ),
    };
    return Scaffold(appBar: AppBar(title: const Text('Match a reference')), body: SafeArea(child: body));
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.message,
    required this.onClose,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: MessageView(icon: icon, title: title, message: message, actionLabel: actionLabel, onAction: onAction),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextButton(onPressed: onClose, child: const Text('Close')),
      ),
    ],
  );
}
