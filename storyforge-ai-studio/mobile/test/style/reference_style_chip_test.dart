import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storyforge_mobile/features/style/reference_style_chip.dart';
import 'package:storyforge_mobile/features/style/style_flags.dart';

void main() {
  Future<void> pump(WidgetTester tester, {String? applied, required VoidCallback onTap}) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: ReferenceStyleChip(appliedName: applied, onTap: onTap))));

  testWidgets('shows "Match a reference" with the Beta badge while no style is applied', (tester) async {
    var taps = 0;
    await pump(tester, onTap: () => taps++);
    expect(find.text('Match a reference'), findsOneWidget);
    expect(find.byKey(const Key('match-reference-chip')), findsOneWidget);
    expect(find.byKey(const Key('reference-chip-beta')), kReferenceStyleBeta ? findsOneWidget : findsNothing);
    await tester.tap(find.byKey(const Key('match-reference-chip')));
    expect(taps, 1);
  });

  testWidgets('shows the applied style name and opens the summary in one tap', (tester) async {
    var taps = 0;
    await pump(tester, applied: 'My style', onTap: () => taps++);
    expect(find.text('My style'), findsOneWidget);
    expect(find.text('Match a reference'), findsNothing);
    await tester.tap(find.byKey(const Key('applied-style-chip')));
    expect(taps, 1);
  });
}
