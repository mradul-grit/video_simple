import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'share_intent.dart';

// TODO(11.2): PLACEHOLDER. Task 11.2 replaces this screen with the real project picker, the
// Problem_Message screens and the hand-off into the reference flow (length/rights note).
// Until then it only shows what the routing decided, so a share is visibly handled.
class ShareEntryScreen extends ConsumerStatefulWidget {
  const ShareEntryScreen({super.key, required this.decision});

  final ShareDecision decision;

  @override
  ConsumerState<ShareEntryScreen> createState() => _ShareEntryScreenState();
}

class _ShareEntryScreenState extends ConsumerState<ShareEntryScreen> {
  late final PendingShares _pending = ref.read(pendingSharesProvider.notifier);

  @override
  void dispose() {
    // Forget the shared Uri once the screen is gone and no other share waits.
    Future(_pending.releaseIfIdle);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.decision;
    final (title, body) = switch (d) {
      ShareChooseProject() => ('Choose a project', 'Pick the project to match this reference to.'),
      ShareManyVideos() => ('One reference at a time', ShareManyVideos.message),
      ShareNoEligibleProject() => ('Needs a project with a video clip', ShareNoEligibleProject.message),
      ShareLinkOnly() => ("Links can't be used", ShareLinkOnly.message),
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(body),
          if (d is ShareChooseProject)
            for (final s in d.projects)
              ListTile(title: Text(s.project.title), onTap: () => context.go('/p/${s.project.id}')),
          const SizedBox(height: 16),
          TextButton(onPressed: () => context.go('/'), child: const Text('Close')),
        ],
      ),
    );
  }
}
