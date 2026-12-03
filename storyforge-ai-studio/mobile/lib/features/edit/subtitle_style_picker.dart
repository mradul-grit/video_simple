import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import 'edit_settings.dart';
import 'subtitle_look.dart';
import 'subtitle_overlay.dart';

/// The line every style sample shows: three words spoken at 0-0.4, 0.5-0.9 and 1.0-1.4 s, with
/// what the styles that need more use (a key word, an emoji, a speaker, a translation).
TimedChunk sampleChunk(SubtitleLook look) => TimedChunk(
  0,
  1.6,
  'make more money',
  const [('make', 0.0, 0.4), ('more', 0.5, 0.9), ('money', 1.0, 1.4)],
  keys: const [2],
  emoji: look.emoji ? '💰' : null,
  speaker: look.speaker ? 'Priya' : null,
  speakerColor: look.speaker ? speakerPalette.first : null,
  second: look.bilingual ? 'ज़्यादा पैसे कमाओ' : null,
);

/// A small picture of a style: its look drawn by the same code as the video, on a dark frame.
class StyleSample extends StatelessWidget {
  const StyleSample({super.key, required this.look, this.width = 116, this.height = 64, this.positionS = 1.2});

  final SubtitleLook look;
  final double width;
  final double height;

  /// The moment shown (1.2 s: "money" is being spoken).
  final double positionS;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: Container(
      width: width,
      height: height,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A4A5C), Color(0xFF1B2230)],
        ),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SubtitleLine(
          chunk: sampleChunk(look),
          positionS: positionS,
          look: look,
          fontSize: height * 0.26 * look.sizeScale,
        ),
      ),
    ),
  );
}

/// The same sample, bigger and playing on a loop, so effects (bounce, typewriter, karaoke) show.
class AnimatedStyleSample extends StatefulWidget {
  const AnimatedStyleSample({super.key, required this.look});
  final SubtitleLook look;

  @override
  State<AnimatedStyleSample> createState() => _AnimatedStyleSampleState();
}

class _AnimatedStyleSampleState extends State<AnimatedStyleSample> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200))
    ..repeat();

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _clock,
    builder:
        (context, _) => LayoutBuilder(
          builder:
              (context, box) => StyleSample(
                key: const Key('subtitle-live-sample'),
                look: widget.look,
                width: box.maxWidth,
                height: math.min(150, box.maxWidth * 0.42),
                positionS: _clock.value * 2.0,
              ),
        ),
  );
}

/// Dropdown of every subtitle style, each with its sample picture, name and one-line hint.
class SubtitleStylePicker extends StatelessWidget {
  const SubtitleStylePicker({super.key, required this.value, required this.onChanged});

  final SubtitleStyle value;
  final ValueChanged<SubtitleStyle> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return DropdownButtonFormField<SubtitleStyle>(
      key: const Key('subtitle-style-picker'),
      initialValue: value,
      isExpanded: true,
      itemHeight: 80,
      menuMaxHeight: 520,
      decoration: const InputDecoration(labelText: 'Style', border: OutlineInputBorder()),
      selectedItemBuilder:
          (context) => [
            for (final s in SubtitleStyle.values)
              Row(
                children: [
                  // The field lines its text up by baseline; the scaled sample has none to give.
                  IgnoreBaseline(child: StyleSample(look: presetLook(s), width: 72, height: 40)),
                  const SizedBox(width: SfSpace.sm),
                  Expanded(child: Text(s.label, overflow: TextOverflow.ellipsis)),
                ],
              ),
          ],
      items: [
        for (final s in SubtitleStyle.values)
          DropdownMenuItem(
            key: Key('subtitle-style-${s.name}'),
            value: s,
            child: Row(
              children: [
                StyleSample(look: presetLook(s)),
                const SizedBox(width: SfSpace.md),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s == SubtitleStyle.highlight ? '${s.label} (default)' : s.label,
                        style: t.bodyLarge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(s.hint, style: t.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
      onChanged: (s) {
        if (s != null) onChanged(s);
      },
    );
  }
}

/// Text, highlight and outline/box/3D colours of the chosen style: quick swatches or any colour.
class SubtitleColorControls extends StatelessWidget {
  const SubtitleColorControls({super.key, required this.settings, required this.onChanged});

  final EditSettings settings;

  /// Called with the new settings (one undo step per change).
  final ValueChanged<EditSettings> onChanged;

  @override
  Widget build(BuildContext context) {
    final look = resolveLook(settings);
    final preset = presetLook(settings.subtitleStyle);
    final back = switch (preset.backSlot) {
      'outline' => ('Outline', look.outline ?? 0),
      'box' => ('Box', look.boxColor),
      'depth' => ('3D', look.depthColor),
      _ => null,
    };
    final changed =
        settings.subtitleTextColor != null ||
        settings.subtitleHighlightColor != null ||
        settings.subtitleBoxColor != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ColorRow(
          label: look.gradientEnd != null ? 'Top colour' : 'Text',
          slot: 'text',
          value: look.text,
          onPicked: (c) => onChanged(settings.withSubtitleColors(text: c)),
        ),
        if (preset.highlightMode != SubtitleHighlight.none)
          _ColorRow(
            label: 'Highlight',
            slot: 'highlight',
            value: look.highlight,
            onPicked: (c) => onChanged(settings.withSubtitleColors(highlight: c)),
          ),
        if (back != null)
          _ColorRow(
            label: back.$1,
            slot: 'back',
            value: back.$2,
            onPicked: (c) => onChanged(settings.withSubtitleColors(box: c)),
          ),
        if (changed)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              key: const Key('subtitle-colors-reset'),
              onPressed: () => onChanged(settings.withSubtitleColors(reset: true)),
              child: const Text("Use the style's colours"),
            ),
          ),
      ],
    );
  }
}

class _ColorRow extends StatelessWidget {
  const _ColorRow({required this.label, required this.slot, required this.value, required this.onPicked});

  final String label;
  final String slot;
  final int value;
  final ValueChanged<int> onPicked;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        SizedBox(width: 76, child: Text(label)),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                IconButton(
                  key: Key('swatch-$slot-custom'),
                  tooltip: 'Any colour',
                  icon: const Icon(Icons.palette_outlined),
                  onPressed: () async {
                    final c = await showColorDialog(context, value);
                    if (c != null) onPicked(c);
                  },
                ),
                for (final c in swatchColors)
                  _Swatch(
                    key: Key('swatch-$slot-${c.toRadixString(16)}'),
                    color: c,
                    selected: (c & 0xFFFFFF) == (value & 0xFFFFFF),
                    // Keep the style's transparency (soft boxes stay soft) with a new hue.
                    onTap: () => onPicked((value & 0xFF000000 == 0 ? 0xFF000000 : value & 0xFF000000) | (c & 0xFFFFFF)),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({super.key, required this.color, required this.selected, required this.onTap});

  final int color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 3),
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: Color(color),
          shape: BoxShape.circle,
          border: Border.all(color: selected ? SfColors.accent : Colors.white24, width: selected ? 3 : 1),
        ),
      ),
    ),
  );
}

/// Pick any colour by hue, strength and brightness. Returns ARGB (opaque), or null on cancel.
Future<int?> showColorDialog(BuildContext context, int start) {
  final hsv = HSVColor.fromColor(Color(start | 0xFF000000));
  var h = hsv.hue, s = hsv.saturation, v = hsv.value;
  return showDialog<int>(
    context: context,
    builder:
        (d) => StatefulBuilder(
          builder: (d, setState) {
            final c = HSVColor.fromAHSV(1, h, s, v).toColor();
            return AlertDialog(
              title: const Text('Choose a colour'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(height: 48, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8))),
                  _Slider(label: 'Colour', value: h, max: 360, onChanged: (x) => setState(() => h = x)),
                  _Slider(label: 'Strength', value: s, max: 1, onChanged: (x) => setState(() => s = x)),
                  _Slider(label: 'Brightness', value: v, max: 1, onChanged: (x) => setState(() => v = x)),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
                FilledButton(
                  key: const Key('color-dialog-ok'),
                  onPressed: () => Navigator.pop(d, c.toARGB32()),
                  child: const Text('Use'),
                ),
              ],
            );
          },
        ),
  );
}

class _Slider extends StatelessWidget {
  const _Slider({required this.label, required this.value, required this.max, required this.onChanged});

  final String label;
  final double value;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 84, child: Text(label)),
      Expanded(child: Slider(value: value.clamp(0, max).toDouble(), max: max, onChanged: onChanged)),
    ],
  );
}
