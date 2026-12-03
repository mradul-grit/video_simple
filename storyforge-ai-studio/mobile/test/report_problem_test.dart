import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/api_client.dart';
import 'package:storyforge_mobile/core/providers.dart';
import 'package:storyforge_mobile/features/settings/report_problem_screen.dart';

import 'fakes.dart';

const _log = '2026-12-01T10:00:00Z [zone] StateError: Bad state: export\n#0 main';

Future<FakeApi> _open(WidgetTester tester, {String log = _log}) async {
  final api = FakeApi();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(api), crashLogProvider.overrideWithValue(() async => log)],
      child: const MaterialApp(home: Scaffold(body: _Opener())),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return api;
}

class _Opener extends StatelessWidget {
  const _Opener();

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ReportProblemScreen())),
    child: const Text('open'),
  );
}

void main() {
  testWidgets('sends the message, category, device and log, then closes', (tester) async {
    final api = await _open(tester);
    final send = find.byKey(const Key('report-send'));
    expect(tester.widget<FilledButton>(send).onPressed, isNull); // nothing typed yet
    await tester.tap(find.byKey(const Key('report-idea')));
    await tester.enterText(find.byKey(const Key('report-message')), '  Add a dark mode please  ');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(api.feedback, hasLength(1));
    final sent = api.feedback.single;
    expect(sent['category'], 'idea');
    expect(sent['message'], 'Add a dark mode please');
    expect(sent['log'], _log);
    expect(sent['device'], isNotEmpty);
    expect(sent['appVersion'], 'dev');
    expect(find.byType(ReportProblemScreen), findsNothing);
    expect(find.text('Thanks. Your report was sent.'), findsOneWidget);
  });

  testWidgets('the log can be previewed and left out', (tester) async {
    final api = await _open(tester);
    await tester.tap(find.byKey(const Key('report-show-log')));
    await tester.pumpAndSettle();
    expect(find.textContaining('StateError: Bad state: export'), findsOneWidget);
    await tester.tap(find.byKey(const Key('report-include-log')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('report-log')), findsNothing);
    await tester.enterText(find.byKey(const Key('report-message')), 'Export froze');
    await tester.pump();
    await tester.tap(find.byKey(const Key('report-send')));
    await tester.pumpAndSettle();
    expect(api.feedback.single['log'], isNull);
    expect(api.feedback.single['category'], 'bug');
  });

  testWidgets('an empty log says so', (tester) async {
    await _open(tester, log: '');
    await tester.tap(find.byKey(const Key('report-show-log')));
    await tester.pumpAndSettle();
    expect(find.text('No errors recorded on this phone.'), findsOneWidget);
  });

  testWidgets('a refused send stays open with the reason and keeps the text', (tester) async {
    final api = await _open(tester);
    api.feedbackError = ApiException('Too many requests. Try again later.', statusCode: 429);
    await tester.enterText(find.byKey(const Key('report-message')), 'Crash on export');
    await tester.pump();
    await tester.tap(find.byKey(const Key('report-send')));
    await tester.pumpAndSettle();
    expect(find.byType(ReportProblemScreen), findsOneWidget);
    expect(find.text('Too many requests. Try again later.'), findsOneWidget);
    expect(find.text('Crash on export'), findsOneWidget);
  });

  testWidgets('Settings opens the report screen', (tester) async {
    await pumpApp(tester, api: FakeApi());
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('report-problem')));
    await tester.pumpAndSettle();
    expect(find.byType(ReportProblemScreen), findsOneWidget);
  });
}
