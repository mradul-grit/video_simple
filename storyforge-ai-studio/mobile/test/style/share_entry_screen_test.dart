import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';
import 'package:storyforge_mobile/features/style/reference_picker_flow.dart';
import 'package:storyforge_mobile/features/style/share_entry_screen.dart';
import 'package:storyforge_mobile/features/style/share_intent.dart';

Future<void> _show(WidgetTester tester, ShareDecision d, {Future<PickedVideo?> Function()? picker}) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [if (picker != null) referencePickerProvider.overrideWithValue(picker)],
        child: MaterialApp(home: ShareEntryScreen(decision: d)),
      ),
    );

void main() {
  testWidgets('a shared link shows the save-first message and no action', (tester) async {
    await _show(tester, const ShareLinkOnly());
    expect(find.text("Links can't be used"), findsOneWidget);
    expect(find.textContaining('Save the video to your phone first'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
  });

  testWidgets('no eligible project shows the message', (tester) async {
    await _show(tester, const ShareNoEligibleProject());
    expect(find.text('Needs a project with a video clip'), findsOneWidget);
    expect(find.text('Create a project'), findsOneWidget);
  });

  testWidgets('several videos show "one reference at a time" and open the file picker', (tester) async {
    var opened = 0;
    await _show(
      tester,
      const ShareManyVideos(),
      picker: () async {
        opened++;
        return null;
      },
    );
    expect(find.text('One reference at a time'), findsOneWidget);
    await tester.tap(find.text(ShareManyVideos.actionLabel));
    await tester.pump();
    expect(opened, 1);
    // Cancelled picker: the message stays.
    expect(find.text('One reference at a time'), findsOneWidget);
  });
}
