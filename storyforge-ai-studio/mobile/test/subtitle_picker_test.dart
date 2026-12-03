import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/subtitle_look.dart';
import 'package:storyforge_mobile/features/edit/subtitle_style_picker.dart';

Future<ValueNotifier<EditSettings>> _pump(WidgetTester tester, EditSettings start) async {
  final settings = ValueNotifier(start);
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: settings,
          builder:
              (context, s, _) => ListView(
                children: [
                  SubtitleStylePicker(
                    value: s.subtitleStyle,
                    onChanged: (v) => settings.value = s.copyWith(subtitleStyle: v),
                  ),
                  SubtitleColorControls(settings: s, onChanged: (n) => settings.value = n),
                ],
              ),
        ),
      ),
    ),
  );
  return settings;
}

void main() {
  testWidgets('every style draws its sample without errors', (tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Wrap(children: [for (final s in SubtitleStyle.values) StyleSample(look: presetLook(s))]),
          ),
        ),
      ),
    );
    expect(find.byType(StyleSample), findsNWidgets(SubtitleStyle.values.length));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the dropdown lists every style with a picture and picks one', (tester) async {
    final settings = await _pump(tester, const EditSettings());
    expect(find.text('Yellow highlight'), findsOneWidget, reason: 'the default, shown closed');
    await tester.tap(find.byKey(const Key('subtitle-style-picker')));
    await tester.pumpAndSettle();
    expect(find.text('Yellow highlight (default)'), findsOneWidget);
    expect(find.byType(StyleSample), findsAtLeastNWidgets(6), reason: 'each visible row has its picture');
    await tester.scrollUntilVisible(find.text('MrBeast').last, 120, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('MrBeast').last);
    await tester.pumpAndSettle();
    expect(settings.value.subtitleStyle, SubtitleStyle.mrBeast);
  });

  testWidgets('colours: quick swatches, the right controls per style, reset', (tester) async {
    final settings = await _pump(tester, const EditSettings().copyWith(subtitleStyle: SubtitleStyle.hormozi));
    expect(find.text('Outline'), findsOneWidget);
    expect(find.text('Highlight'), findsOneWidget);
    await tester.tap(find.byKey(const Key('swatch-text-ffff4d4d')));
    await tester.pump();
    expect(settings.value.subtitleTextColor, 0xFFFF4D4D);
    expect(resolveLook(settings.value).text, 0xFFFF4D4D);
    await tester.tap(find.byKey(const Key('swatch-back-ff4dd4ff')));
    await tester.pump();
    expect(resolveLook(settings.value).outline, 0xFF4DD4FF);
    await tester.tap(find.byKey(const Key('subtitle-colors-reset')));
    await tester.pump();
    expect(resolveLook(settings.value), presetLook(SubtitleStyle.hormozi));

    settings.value = settings.value.copyWith(subtitleStyle: SubtitleStyle.cinematic);
    await tester.pump();
    expect(find.text('Highlight'), findsNothing, reason: 'Cinematic highlights nothing');
    settings.value = settings.value.copyWith(subtitleStyle: SubtitleStyle.bubbleBox);
    await tester.pump();
    expect(find.text('Box'), findsOneWidget);
  });

  testWidgets('a soft box keeps its transparency when its colour changes', (tester) async {
    final settings = await _pump(tester, const EditSettings().copyWith(subtitleStyle: SubtitleStyle.minimalClean));
    await tester.tap(find.byKey(const Key('swatch-back-ff4dd4ff')));
    await tester.pump();
    expect(resolveLook(settings.value).boxColor, 0x664DD4FF);
  });

  testWidgets('any colour from the dialog', (tester) async {
    final settings = await _pump(tester, const EditSettings());
    await tester.tap(find.byKey(const Key('swatch-text-custom')));
    await tester.pumpAndSettle();
    expect(find.text('Choose a colour'), findsOneWidget);
    await tester.tap(find.byKey(const Key('color-dialog-ok')));
    await tester.pumpAndSettle();
    expect(settings.value.subtitleTextColor, 0xFFFFFFFF, reason: 'unchanged sliders give the same colour');
  });
}
