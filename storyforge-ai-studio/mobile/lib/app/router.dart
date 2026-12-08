import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/crash_reporter.dart';
import '../core/db/db_providers.dart';
import '../core/db/local_projects.dart';
import '../core/providers.dart';
import '../features/style/share_entry_screen.dart';
import '../features/style/share_intent.dart';
import '../features/auth/sign_in_screen.dart';
import '../features/editor/editor_screen.dart';
import '../features/dub/my_voice_screen.dart';
import '../features/settings/report_problem_screen.dart';
import '../features/edit/editor_v2_screen.dart';
import '../features/editor/plan_preview_screen.dart';
import '../features/exports/exports_screen.dart';
import '../features/projects/home_screen.dart';
import '../features/projects/local_project_screen.dart';
import '../features/projects/new_project_screen.dart';
import '../features/projects/project_screen.dart';
import '../features/settings/settings_screen.dart';
import 'shell.dart';

/// Bridges Riverpod session changes to GoRouter's redirect.
class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) {
    ref.listen(sessionProvider, (_, _) => notifyListeners());
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _SessionListenable(ref);
  ref.onDispose(refresh.dispose);

  late final GoRouter router;
  var draining = false;

  // Shares wait in a queue until the user is signed in, then are routed one at a time, so a
  // share that arrives while signed out (or during start-up) is kept, not lost.
  Future<void> drainShares() async {
    if (draining) return;
    draining = true;
    try {
      while (ref.read(sessionProvider).value != null && ref.read(pendingSharesProvider).isNotEmpty) {
        final share = ref.read(pendingSharesProvider.notifier).take();
        if (share == null) break;
        final eligible =
            share.videoUris.length == 1
                ? await eligibleShareProjects(ref.read(localProjectsRepoProvider))
                : const <ProjectSummary>[];
        // Signed out while the projects loaded: put it back for after the next sign-in.
        if (ref.read(sessionProvider).value == null) {
          ref.read(pendingSharesProvider.notifier).add(share);
          break;
        }
        unawaited(router.push<void>('/share', extra: decideShare(share, eligible)));
      }
    } on Object catch (e, s) {
      CrashReporter.instance.report(e, s, where: 'share');
    } finally {
      draining = false;
    }
  }

  // The share stream starts here, once, with the router: cold-start and onNewIntent shares
  // both land in the same queue.
  ref.listen(shareStreamProvider, (_, next) {
    final share = next.value;
    if (share != null) ref.read(pendingSharesProvider.notifier).add(share);
  }, fireImmediately: true);
  ref.listen(pendingSharesProvider, (_, _) => unawaited(drainShares()));
  ref.listen(sessionProvider, (_, _) => unawaited(drainShares()));

  router = GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      if (session.isLoading) return state.matchedLocation == '/loading' ? null : '/loading';
      final signedIn = session.value != null;
      final atSignIn = state.matchedLocation == '/sign-in';
      if (!signedIn) return atSignIn ? null : '/sign-in';
      if (atSignIn || state.matchedLocation == '/loading') return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/loading', builder: (_, _) => const _Splash()),
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInScreen()),
      GoRoute(path: '/voice', builder: (_, _) => const MyVoiceScreen()),
      GoRoute(path: '/report', builder: (_, _) => const ReportProblemScreen()),
      GoRoute(
        path: '/share',
        builder: (_, s) {
          final d = s.extra;
          // Lost on a process restore: nothing to show, so go home.
          if (d is! ShareDecision) return const HomeScreen();
          return ShareEntryScreen(decision: d);
        },
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/', builder: (_, _) => const HomeScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/exports', builder: (_, _) => const ExportsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen())]),
        ],
      ),
      GoRoute(path: '/new', builder: (_, _) => const NewProjectScreen()),
      GoRoute(
        path: '/p/:id',
        builder: (_, s) => EditorV2Screen(projectId: s.pathParameters['id']!),
        routes: [
          GoRoute(path: 'clips', builder: (_, s) => LocalProjectScreen(projectId: s.pathParameters['id']!)),
          GoRoute(path: 'preview', builder: (_, s) => PlanPreviewScreen(projectId: s.pathParameters['id']!)),
        ],
      ),
      GoRoute(
        path: '/projects/:id',
        builder: (_, s) => ProjectScreen(projectId: s.pathParameters['id']!),
        routes: [GoRoute(path: 'editor', builder: (_, s) => EditorScreen(projectId: s.pathParameters['id']!))],
      ),
    ],
  );
  return router;
});

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator(strokeWidth: 2.5)));
}
