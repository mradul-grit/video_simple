import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../editor/render_plan.dart' show kMaxTransitionS, kMinTransitionS;
import '../style/style_profile.dart';
import '../style/transition_planner.dart' show eligibleBoundaryCount, shotBoundaries, transitionMixOf;
import 'edit_controller.dart';

/// Plain-words name of a transition kind.
String transitionKindName(TransitionKind k) => switch (k) {
  TransitionKind.crossDissolve => 'Cross dissolve',
  TransitionKind.fadeColour => 'Fade through colour',
  TransitionKind.zoom => 'Zoom',
  TransitionKind.slidePush => 'Slide or push',
  TransitionKind.flash => 'Flash',
};

String _clock(double s) {
  final m = s ~/ 60, sec = (s % 60).floor();
  return '$m:${sec.toString().padLeft(2, '0')}';
}

/// The Hook_Line move as a switch (Requirement 13.11): "opening with your strongest line". Shown
/// only when the applied style found a hook line.
class HookMoveSwitch extends StatelessWidget {
  const HookMoveSwitch({super.key, required this.st, required this.ctl});

  final EditorState st;
  final EditorController ctl;

  @override
  Widget build(BuildContext context) {
    final p = st.settings.appliedStyle?.structure;
    if (p == null || p.hookLineId == null) return const SizedBox.shrink();
    return SwitchListTile(
      key: const Key('hook-move'),
      title: const Text('Open with your strongest line'),
      subtitle: const Text('Moves it to the start of the video'),
      value: p.hookMoveOn,
      onChanged: ctl.setHookMoveOn,
    );
  }
}

/// The planned transitions of the applied style (Requirement 12.16): a duration control and, for
/// each boundary, its time, kind and an on/off switch. Off makes that boundary a hard cut. Tapping
/// a row plays from just before the boundary. Shown only when the style planned transitions and
/// they are switched on.
class TransitionControls extends StatelessWidget {
  const TransitionControls({super.key, required this.st, required this.ctl, this.onSeekTime});

  final EditorState st;
  final EditorController ctl;
  final void Function(double outputSeconds)? onSeekTime;

  @override
  Widget build(BuildContext context) {
    final planned = st.settings.appliedStyle?.structure.transitions ?? const <PlanTransition>[];
    final userMix = st.settings.appliedStyle?.userTransitions.mix;
    if ((planned.isEmpty && userMix == null) || !st.settings.transitionsOn) return const SizedBox.shrink();
    final t = Theme.of(context).textTheme;
    final boundaries = eligibleBoundaryCount(shotBoundaries(st.plan?.timeline.segments ?? const []));
    final mix = userMix ?? transitionMixOf(planned, boundaries);
    final hardCuts = (1 - mix.values.fold(0.0, (a, b) => a + b)).clamp(0.0, 1.0);
    final mixControls = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.sm, SfSpace.lg, 0),
        child: Row(
          children: [
            Expanded(child: Text('Transition mix', style: t.bodyLarge)),
            Text('Hard cuts ${(hardCuts * 100).round()}%', key: const Key('mix-hard-cuts')),
          ],
        ),
      ),
      for (final k in TransitionKind.values)
        ListTile(
          dense: true,
          title: Text(transitionKindName(k)),
          subtitle: Slider(
            key: Key('mix-${k.key}'),
            value: (mix[k] ?? 0).clamp(0.0, 1.0).toDouble(),
            divisions: 20,
            label: '${((mix[k] ?? 0) * 100).round()}%',
            onChanged: (v) => ctl.setTransitionShare(k, v),
          ),
          trailing: Text('${((mix[k] ?? 0) * 100).round()}%'),
        ),
    ];
    if (planned.isEmpty) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: mixControls);
    final ends = {for (final seg in st.plan?.timeline.segments ?? const []) seg.id: seg.outEnd as double};
    final shown = [for (final p in planned) (p, ends[p.boundaryId])]..sort((a, b) => (a.$2 ?? 0).compareTo(b.$2 ?? 0));
    final duration = planned.first.durationS.clamp(kMinTransitionS, kMaxTransitionS).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...mixControls,
        Padding(
          padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.sm, SfSpace.lg, 0),
          child: Row(
            children: [
              Expanded(child: Text('Transition length', style: t.bodyLarge)),
              Text('${duration.toStringAsFixed(2)} s'),
            ],
          ),
        ),
        Slider(
          key: const Key('transition-duration'),
          value: duration,
          min: kMinTransitionS,
          max: kMaxTransitionS,
          divisions: 10,
          onChanged: ctl.setTransitionDuration,
        ),
        for (final (p, at) in shown)
          ListTile(
            key: Key('transition-${p.id}'),
            dense: true,
            onTap: at == null || onSeekTime == null ? null : () => onSeekTime!((at - 0.5).clamp(0.0, at).toDouble()),
            leading: SizedBox(width: 44, child: Text(at == null ? '' : _clock(at), style: t.bodySmall)),
            title: Text(transitionKindName(p.kind)),
            subtitle: Text('${p.durationS.toStringAsFixed(2)} s', style: t.bodySmall),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<TransitionKind>(
                  key: Key('transition-kind-${p.id}'),
                  tooltip: 'Change the kind',
                  icon: const Icon(Icons.swap_horiz),
                  onSelected: (k) => ctl.setTransitionKind(p.id, k),
                  itemBuilder:
                      (_) => [
                        for (final k in TransitionKind.values)
                          PopupMenuItem(value: k, child: Text(transitionKindName(k))),
                      ],
                ),
                Switch(value: p.on, onChanged: (v) => ctl.setTransitionOn(p.id, v)),
              ],
            ),
          ),
      ],
    );
  }
}
