import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/analysis/audio_consent.dart';
import 'package:storyforge_mobile/core/api_client.dart';
import 'package:storyforge_mobile/core/cloud_auth.dart';
import 'package:storyforge_mobile/core/models.dart';
import 'package:storyforge_mobile/features/projects/project_screen.dart';

import 'fakes.dart';

AnalysisResult demoAnalysis() => AnalysisResult(
  segments: [
    TranscriptSegment(id: 's0', start: 0, end: 4, text: '[DEMO] Hello everyone', isSpeech: true, confidence: 0.9),
    TranscriptSegment(id: 's1', start: 4, end: 6, text: '', isSpeech: false),
    TranscriptSegment(id: 's2', start: 6, end: 20, text: '[DEMO] The key insight', isSpeech: true, confidence: 0.4),
  ],
  cuts: [
    CutProposal(id: 'c1', start: 4, end: 6, reason: '[DEMO] Silence detected', cutType: 'pause', confidence: 0.8),
    CutProposal(id: 'c2', start: 10, end: 12, reason: '[DEMO] Filler', cutType: 'filler', confidence: 0.5),
  ],
  captions: [
    EditorialCaption(
      id: 'k1',
      start: 0,
      end: 4,
      text: '[DEMO CAPTION] Hello',
      segmentIds: ['s0'],
      lowConfidence: false,
    ),
  ],
);

void main() {
  testWidgets('signed-out user sees dev sign-in and lands on an empty Home', (tester) async {
    final tokens = MemoryTokenStore();
    final api = FakeApi();
    await pumpApp(tester, api: api, tokens: tokens);

    expect(find.text('Development sign-in'), findsOneWidget);
    // Regression (seen on device): the logo badge stretched to the full column width.
    final badge = find.ancestor(of: find.byIcon(Icons.auto_awesome_motion_rounded), matching: find.byType(Container));
    expect(tester.getSize(badge.first), const Size(56, 56));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'me@example.com');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(tokens.token, 'token-for-me@example.com');
    expect(api.token, 'token-for-me@example.com');
    expect(find.text('Your videos'), findsOneWidget);
    expect(find.text('No projects yet'), findsOneWidget);
  });

  testWidgets('sign-in is not offered when the server is not in development mode', (tester) async {
    await pumpApp(tester, api: FakeApi(info: fakeSystemInfo(env: 'production')), tokens: MemoryTokenStore());
    expect(find.text('Sign-in is not set up on this server'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
  });

  group('email sign-in link', () {
    testWidgets('sends a link, signs in when it is opened, and survives a token refresh', (tester) async {
      final cloud = FakeCloudAuth();
      final api = FakeApi(info: fakeSystemInfo(env: 'production', cloud: fakeCloudConfig));
      await pumpApp(tester, api: api, tokens: MemoryTokenStore(), cloud: cloud);
      expect(find.text('Use a development test account'), findsNothing, reason: 'production server');
      await tester.tap(find.text('Email me a sign-in link instead'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Email me a sign-in link'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid email'), findsOneWidget);
      expect(cloud.sentLinks, isEmpty);

      await tester.enterText(find.byKey(const Key('sign-in-email')), ' Me@Example.com ');
      await tester.tap(find.text('Email me a sign-in link'));
      await tester.pump();
      expect(cloud.sentLinks, ['Me@Example.com']);
      expect(find.textContaining('We sent a sign-in link to Me@Example.com'), findsOneWidget);
      expect(find.text('Send again in 60 s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
      expect(find.text('Send the link again'), findsOneWidget);

      cloud.openLink('supabase-token-1');
      await tester.pumpAndSettle();
      expect(find.text('Your videos'), findsOneWidget);
      expect(api.token, 'supabase-token-1');

      cloud.refresh('supabase-token-2');
      await tester.pumpAndSettle();
      expect(api.token, 'supabase-token-2');
      expect(find.text('Your videos'), findsOneWidget);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Signed in as Me@Example.com.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign-out')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sign-out-confirm')));
      await tester.pumpAndSettle();
      expect(cloud.signOuts, 1);
      expect(api.token, isNull);
      expect(find.byKey(const Key('sign-in-submit')), findsOneWidget, reason: 'back at sign-in');
    });

    testWidgets('a saved session opens straight to Home and replaces a development token', (tester) async {
      final tokens = MemoryTokenStore('dev-token');
      final api = FakeApi(info: fakeSystemInfo(cloud: fakeCloudConfig));
      await pumpApp(tester, api: api, tokens: tokens, cloud: FakeCloudAuth(token: 'saved', email: 'a@b.co'));
      expect(find.text('Your videos'), findsOneWidget);
      expect(api.token, 'saved');
    });

    testWidgets('shows why the email could not be sent', (tester) async {
      final cloud = FakeCloudAuth()..sendError = const CloudAuthException('Too many sign-in emails were sent.');
      await pumpApp(
        tester,
        api: FakeApi(info: fakeSystemInfo(cloud: fakeCloudConfig)),
        tokens: MemoryTokenStore(),
        cloud: cloud,
      ); // fmt: skip
      await tester.tap(find.text('Email me a sign-in link instead'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sign-in-email')), 'me@example.com');
      await tester.tap(find.text('Email me a sign-in link'));
      await tester.pumpAndSettle();
      expect(find.text('Too many sign-in emails were sent.'), findsOneWidget);
      expect(find.text('Check your email'), findsNothing);
    });

    testWidgets('delete my account: cancel keeps it, confirm deletes and signs out', (tester) async {
      final cloud = FakeCloudAuth(token: 'saved', email: 'a@b.co');
      final api = FakeApi(info: fakeSystemInfo(cloud: fakeCloudConfig));
      await pumpApp(tester, api: api, cloud: cloud);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('delete-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.accountDeletes, 0);

      api.deleteAccountError = ApiException('Account deletion is not set up on this server yet. Nothing was deleted.');
      await tester.tap(find.byKey(const Key('delete-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nothing was deleted'), findsOneWidget);
      expect(find.text('Signed in as a@b.co.'), findsOneWidget, reason: 'still signed in');

      api.deleteAccountError = null;
      // The error snackbar covers the bottom of the list; dismiss it before trying again.
      tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).hideCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(api.accountDeletes, 1);
      expect(cloud.signOuts, 1);
      expect(find.byKey(const Key('sign-in-submit')), findsOneWidget);
    });

    testWidgets('development servers still offer the test account', (tester) async {
      final api = FakeApi(info: fakeSystemInfo(cloud: fakeCloudConfig));
      await pumpApp(tester, api: api, tokens: MemoryTokenStore());
      await tester.tap(find.text('Use a development test account'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sign-in-email')), 'dev@example.com');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(api.token, 'token-for-dev@example.com');
    });
  });

  group('password sign-in', () {
    Future<FakeCloudAuth> open(WidgetTester tester, FakeApi api) async {
      final cloud = FakeCloudAuth();
      await pumpApp(tester, api: api, tokens: MemoryTokenStore(), cloud: cloud);
      return cloud;
    }

    testWidgets('is the default on a production server: create an account, sign out, sign back in', (tester) async {
      final api = FakeApi(info: fakeSystemInfo(env: 'production', cloud: fakeCloudConfig));
      final cloud = await open(tester, api);
      expect(find.text('Use a development test account'), findsNothing);
      expect(find.byKey(const Key('sign-in-password')), findsOneWidget);

      await tester.tap(find.byKey(const Key('sign-in-toggle-create')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sign-in-email')), ' friend@example.com ');
      await tester.enterText(find.byKey(const Key('sign-in-password')), 'short');
      await tester.tap(find.byKey(const Key('sign-in-submit')));
      await tester.pumpAndSettle();
      expect(find.text('At least 8 characters'), findsOneWidget);
      expect(cloud.passwords, isEmpty);

      await tester.enterText(find.byKey(const Key('sign-in-password')), 'long enough');
      await tester.tap(find.byKey(const Key('sign-in-submit')));
      await tester.pumpAndSettle();
      expect(cloud.passwords, {'friend@example.com': 'long enough'});
      expect(find.text('Your videos'), findsOneWidget);
      expect(api.token, 'pw-token-friend@example.com');

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Signed in as friend@example.com.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign-out')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sign-out-confirm')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('sign-in-email')), 'friend@example.com');
      await tester.enterText(find.byKey(const Key('sign-in-password')), 'wrong password');
      await tester.tap(find.byKey(const Key('sign-in-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Wrong email or password.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('sign-in-password')), 'long enough');
      await tester.tap(find.byKey(const Key('sign-in-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Your videos'), findsOneWidget);
    });

    testWidgets('shows why it failed and stays on the form', (tester) async {
      final api = FakeApi(info: fakeSystemInfo(env: 'production', cloud: fakeCloudConfig));
      final cloud = await open(tester, api);
      cloud.passwordError = const CloudAuthException('Too many tries. Wait a few minutes and try again.');
      await tester.enterText(find.byKey(const Key('sign-in-email')), 'me@example.com');
      await tester.enterText(find.byKey(const Key('sign-in-password')), 'whatever1');
      await tester.tap(find.byKey(const Key('sign-in-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Too many tries. Wait a few minutes and try again.'), findsOneWidget);
      expect(api.token, isNull);
    });
  });

  testWidgets('bottom navigation reaches Exports and Settings with honest content', (tester) async {
    await pumpApp(tester, api: FakeApi());
    await tester.tap(find.text('Exports'));
    await tester.pumpAndSettle();
    expect(find.text('No exports yet'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Demo (placeholder text)'), findsNWidgets(2));
    expect(find.text('7 days'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sign-out')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-out-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Development sign-in'), findsOneWidget);
  });

  testWidgets('new video: title is suggested, a project needs at least one clip', (tester) async {
    await pumpApp(tester, api: FakeApi());
    await tester.tap(find.text('New video'));
    await tester.pumpAndSettle();
    expect(find.text('Choose videos or photos'), findsOneWidget);
    expect(find.textContaining('Video '), findsWidgets); // suggested title, e.g. "Video 29 Nov"

    // The "Video" format keeps the clips' own shape; the others are vertical 1080x1920.
    expect(find.textContaining('vertical 1080'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Video'));
    await tester.pumpAndSettle();
    expect(find.text('Exports keep your video\u2019s own size and shape. Nothing is cropped.'), findsOneWidget);

    await tester.tap(find.text('Create project'));
    await tester.pumpAndSettle();
    expect(find.text('Add at least one video or photo.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '   ');
    await tester.tap(find.text('Create project'));
    await tester.pumpAndSettle();
    expect(find.text('Give your video a title'), findsOneWidget);
  });

  testWidgets('audio is only sent after consent, and consent is remembered', (tester) async {
    final consent = MemoryConsentStore();
    late WidgetRef ref;
    late BuildContext ctx;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [consentStoreProvider.overrideWithValue(consent)],
        child: MaterialApp(
          home: Consumer(
            builder: (context, r, _) {
              ref = r;
              ctx = context;
              return const Scaffold();
            },
          ),
        ),
      ),
    );
    var result = ensureAudioConsent(ctx, ref);
    await tester.pumpAndSettle();
    expect(find.text('Send your voice for analysis?'), findsOneWidget);
    expect(find.textContaining('Your video stays on this phone'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    expect(consent.given, isFalse);

    result = ensureAudioConsent(ctx, ref);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send audio'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(consent.given, isTrue);

    // Asked once: the next call answers without a dialog.
    expect(await ensureAudioConsent(ctx, ref), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Send your voice for analysis?'), findsNothing);
  });

  testWidgets('declining the consent dialog uploads nothing', (tester) async {
    final api = FakeApi()..projects.add(project('p1', 'Draft'));
    await pumpApp(tester, api: api, picker: () async => (path: '/tmp/a.mp4', name: 'a.mp4', size: 10));
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.uploads, isEmpty);
  });

  testWidgets('unsupported and oversized files are rejected before upload', (tester) async {
    final api = FakeApi()..projects.add(project('p1', 'Draft'));
    VideoPick next = (path: '/tmp/a.exe', name: 'a.exe', size: 10);
    await pumpApp(tester, api: api, picker: () async => next);
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    expect(find.textContaining('isn\u2019t supported'), findsOneWidget);

    next = (path: '/tmp/big.mp4', name: 'big.mp4', size: 200 * 1024 * 1024);
    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The limit is 100.0 MB'), findsOneWidget);
    expect(api.uploads, isEmpty);
  });

  testWidgets('server-side validation failure is shown and the upload can be retried', (tester) async {
    final api =
        FakeApi()
          ..projects.add(project('p1', 'Draft'))
          ..validationResult = 'failed';
    await pumpApp(tester, api: api, picker: () async => (path: '/tmp/a.mp4', name: 'a.mp4', size: 10));
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();
    expect(find.textContaining('File signature does not match'), findsOneWidget);
    expect(find.text('Choose video'), findsOneWidget);
  });

  testWidgets('editor applies only accepted cuts when exporting', (tester) async {
    final api =
        FakeApi()
          ..projects.add(project('p1', 'Draft'))
          ..media['p1'] = [
            MediaAsset(
              id: 'm1',
              status: 'ready',
              originalFilename: 'a.mp4',
              durationSeconds: 20,
              width: 1080,
              height: 1920,
            ),
          ]
          ..analysis['p1'] = demoAnalysis();
    await pumpApp(tester, api: api);
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();

    expect(find.text('Review'), findsNWidgets(2));
    expect(find.textContaining('low, listen before cutting'), findsOneWidget);

    // Accept the first cut, keep the second.
    await tester.tap(find.widgetWithText(FilledButton, 'Cut').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Keep').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1)); // autosave debounce
    await tester.pumpAndSettle();
    expect(api.reviewed, {'c1': true, 'c2': false});
    expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget);

    await tester.tap(find.text('Export video'));
    await tester.pumpAndSettle();

    final items = (api.savedManifests.single['tracks'] as List).single['items'] as List;
    expect(
      [
        for (final i in items) [i['start'], i['end']],
      ],
      [
        [0.0, 4.0],
        [6.0, 20.0],
      ],
    );
    expect(api.savedManifests.single['audio_adjustments'], isNotNull);
    // Server renders of earlier projects play from that project; the Exports tab lists only
    // videos exported on this phone (architecture v2).
  });

  testWidgets('editor shows transcript and grounded key points', (tester) async {
    final api =
        FakeApi()
          ..projects.add(project('p1', 'Draft'))
          ..media['p1'] = [MediaAsset(id: 'm1', status: 'ready', durationSeconds: 20, width: 1080, height: 1920)]
          ..analysis['p1'] = demoAnalysis();
    await pumpApp(tester, api: api);
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Transcript'));
    await tester.pumpAndSettle();
    expect(find.text('[DEMO] Hello everyone'), findsOneWidget);
    expect(find.text('Low confidence, check this line'), findsOneWidget);

    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();
    expect(find.text('[DEMO CAPTION] Hello'), findsOneWidget);
    expect(find.textContaining('\u201c[DEMO] Hello everyone\u201d'), findsOneWidget);
  });

  testWidgets('deleting a project asks first and returns Home', (tester) async {
    final api = FakeApi()..projects.add(project('p1', 'Draft'));
    await pumpApp(tester, api: api);
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Project options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete project'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this project?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(api.projects, isEmpty);
    expect(find.text('No projects yet'), findsOneWidget);
  });

  testWidgets('Home works without the server: local projects stay, earlier ones are hidden', (tester) async {
    final api = _FailingProjectsApi();
    await pumpApp(tester, api: api);
    expect(find.text("Couldn't load this"), findsNothing);
    expect(find.text('Earlier projects'), findsNothing);
    expect(find.text('No projects yet'), findsOneWidget);
    expect(find.text('New video'), findsOneWidget);
  });
}

class _FailingProjectsApi extends FakeApi {
  bool fail = true;
  @override
  Future<List<Project>> listProjects() async {
    if (fail) throw Exception("Can't reach the StoryForge server.");
    return super.listProjects();
  }
}
