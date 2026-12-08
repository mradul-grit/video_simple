/// The Style_Summary sheet (Requirements 2.9, 3.5, 11.6, 11.7, 12.17, 13.9 to 13.14, 14.8 to 14.11,
/// 15.3, 15.11, 16.1 to 16.3, 16.8, 16.9, 17.2, 19.7, 20.19, 21.3, 21.9): one plain line per
/// dimension with its status, the reference's value, the value the app sets and a switch, then what
/// could not be matched, the length comparison and the actions.
///
/// [showStyleSummary] opens it. [StyleSummaryView] draws a [StyleFlowState] and holds no providers,
/// so it can be tested with plain data.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../shared/widgets.dart';
import '../analysis/analysis_runner.dart';
import '../edit/edit_controller.dart';
import '../edit/edit_settings.dart';
import '../edit/sheets.dart' show pickMusicTrack;
import '../projects/output_format.dart';
import 'style_applier.dart' show musicLevelForVolume;
import 'style_controller.dart';
import 'style_flags.dart';
import 'style_profile.dart';

/// Opens the Style_Summary of [projectId]'s style flow.
Future<void> showStyleSummary(BuildContext context, String projectId) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder:
      (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (context, scroll) => _SummarySheet(projectId: projectId, scroll: scroll),
      ),
);

/// Dimensions that need the clip analysis before they can be matched (Requirement 15.11).
const Set<String> kNeedsClipAnalysis = {'pacing', 'transitions', 'subtitle_look', 'headline', 'pictures', 'structure'};

const Map<String, String> _titles = {
  'pacing': 'Pace of cuts',
  'zoom_framing': 'Zoom and framing',
  'subtitle_look': 'Subtitles',
  'headline': 'Headline',
  'pictures': 'Pictures',
  'music': 'Music',
  'colour_look': 'Colour and light',
  'format': 'Video shape',
  'transitions': 'Transitions',
  'structure': 'Length and opening',
};

/// Fixed note on what the app cannot add (Requirement 14.10).
const String kCannotAddNote =
    'StoryForge cannot add other kinds of transitions, animated text and graphics, stickers, '
    'other fonts, speed changes, sound effects or camera moves within a shot.';

/// Copy-nothing statement (Requirement 14.11).
const String kCopyNothingNote = 'StoryForge copies the style and structure only. No footage, music or words are used.';

/// Opening-habit statement (Requirement 13.14).
const String kOpeningHabitNote =
    'The opening starts with your strongest line. StoryForge does not read the reference\u2019s speech.';

const Map<TransitionKind, String> _kindLabels = {
  TransitionKind.crossDissolve: 'Dissolve',
  TransitionKind.fadeColour: 'Fade through a colour',
  TransitionKind.zoom: 'Zoom',
  TransitionKind.slidePush: 'Slide',
  TransitionKind.flash: 'Flash',
};

String _s(double v) => v.toStringAsFixed(1);
String _pct(double v) => '${(v * 100).round()}%';

/// The reference's value for [key], as one short sentence. Null when nothing was measured.
String? referenceLine(String key, StyleProfile p) {
  switch (key) {
    case 'pacing':
      final d = p.pacing;
      final shot = d.avgShotLengthS;
      final pace = _paceLabel(d.pace);
      if (shot == null && pace == null) return null;
      return [if (shot != null) 'Shots last ${_s(shot)} s on average.', if (pace != null) 'Cuts feel $pace.'].join(' ');
    case 'zoom_framing':
      final d = p.zoomFraming;
      final rate = d.punchInRate;
      if (rate == null) return null;
      if (rate <= 0) return 'No zoom-ins on the speaker.';
      final strength = d.punchInStrength;
      return 'Zooms in at ${_pct(rate.clamp(0.0, 1.0).toDouble())} of cuts${strength == null ? '' : ', ${_s(strength)}x'}.';
    case 'subtitle_look':
      final d = p.subtitleLook;
      if (d.hasSubtitles == false) return 'No subtitles.';
      final words = d.wordsPerChunk;
      return 'Subtitles${words == null ? '' : ', $words ${words == 1 ? 'word' : 'words'} at a time'}'
          '${d.uppercase == true ? ', in capitals' : ''}.';
    case 'headline':
      final d = p.headline;
      if (d.hasHeadline == null) return null;
      if (d.hasHeadline == false) return 'No headline at the start.';
      final t = d.durationS;
      return 'A headline stays${t == null ? '' : ' ${_s(t)} s'} at the start.';
    case 'pictures':
      final d = p.pictures;
      final rate = d.ratePerMin;
      if (rate == null) return null;
      if (rate <= 0) return 'No pictures over the speaker.';
      final t = d.medianOnScreenS;
      return '${_s(rate)} pictures a minute${t == null ? '' : ', each ${_s(t)} s'}.';
    case 'music':
      final d = p.music;
      if (d.hasMusic == null) return null;
      if (d.hasMusic == false) return 'No music.';
      final level = d.levelDb;
      return 'Music${level == null ? '' : ' at ${_s(level)} dB against speech'}'
          '${d.duckClass == 'ducked' ? ', lowered while speaking' : ', at a steady level'}.';
    case 'colour_look':
      final d = p.colourLook;
      if (d.brightness == null && d.warmth == null) return null;
      final w = d.warmth;
      final parts = [
        if (d.brightness != null) 'Brightness ${_pct(d.brightness!)}',
        if (d.contrast != null) 'contrast ${_pct(d.contrast!)}',
        if (d.saturation != null) 'colour ${_pct(d.saturation!)}',
        if (w != null) w > 0.05 ? 'warm tone' : (w < -0.05 ? 'cool tone' : 'neutral tone'),
      ];
      return '${parts.join(', ')}.';
    case 'format':
      final d = p.format;
      final shape = _shapeLabel(d.shapeClass);
      if (shape == null) return null;
      final t = d.durationS;
      return '$shape video${t == null ? '' : ', ${_s(t)} s long'}.';
    case 'transitions':
      final d = p.transitions;
      if (d.status.isNotMeasured) return null;
      final hard = d.hardCutRate;
      return hard != null && hard >= 0.999 ? 'Only hard cuts.' : '${_pct(hard ?? 0)} of cuts are plain hard cuts.';
    case 'structure':
      final hook = p.structure.hasHookLine;
      final len = p.format.durationS;
      final parts = [
        if (len != null) 'The reference is ${_s(len)} s long.',
        if (hook == true) 'It opens with a strong line.',
      ];
      return parts.isEmpty ? null : parts.join(' ');
  }
  return null;
}

String? _paceLabel(String? pace) => switch (pace) {
  'natural' => 'natural',
  'tight' => 'tight',
  'veryTight' => 'very tight',
  _ => null,
};

String? _shapeLabel(String? shape) => switch (shape) {
  'vertical' => 'Vertical',
  'horizontal' => 'Wide',
  'square' => 'Square',
  'portrait45' => 'Tall (4:5)',
  'other' => 'Other shaped',
  _ => null,
};

/// The value the app sets for [key] in the applied style, as one short sentence. Null before Apply.
String? appliedLine(String key, StyleFlowState st) {
  final app = st.application;
  if (app == null || !st.isOn(key)) return null;
  final s = app.settings;
  switch (key) {
    case 'pacing':
      return 'Silence is set to ${s.pace.label.toLowerCase()}.';
    case 'zoom_framing':
      final frame = s.reframe ? 'Fills the frame.' : 'Fits the frame.';
      return s.autoZoom ? 'Zooms in ${_s(s.punchInStrength)}x. $frame' : 'No zoom-ins. $frame';
    case 'subtitle_look':
      return s.subtitles
          ? 'Style ${s.subtitleStyle.label}, ${s.subtitleWordsPerChunk} words at a time.'
          : 'Subtitles are off.';
    case 'headline':
      final t = s.appliedStyle?.hookDurationS;
      return t == null ? 'The hook caption is off.' : 'The hook caption stays ${_s(t)} s.';
    case 'pictures':
      if (!s.images) return 'Pictures are off.';
      final t = s.appliedStyle?.pictureOnScreenS;
      return t == null ? 'Pictures are on.' : 'Pictures stay ${_s(t)} s each.';
    case 'music':
      if (!s.music) return 'Music is off.';
      return 'Music at ${_s(musicLevelForVolume(s.musicVolume))} dB against speech.';
    case 'colour_look':
      return s.colourAdjustStrength > 0
          ? 'Colour is adjusted by ${_pct(s.colourAdjustStrength)}.'
          : 'Your colour stays as it is.';
    case 'format':
      final label = outputPresets.where((e) => e.$1 == app.preset).map((e) => e.$2).firstOrNull;
      return label == null ? null : 'Video shape is set to $label.';
    case 'transitions':
      return s.transitionsOn ? 'Transitions are drawn between shots.' : 'Hard cuts only.';
    case 'structure':
      return null;
  }
  return null;
}

/// ARGB colours to show as swatches for the subtitle row: the reference's, or the applied ones.
List<int> subtitleSwatches(StyleProfile p, {EditSettings? applied}) {
  final d = p.subtitleLook;
  final list =
      applied == null
          ? [d.textColor, d.highlightColor, d.boxColor]
          : [applied.subtitleTextColor, applied.subtitleHighlightColor, applied.subtitleBoxColor];
  return [
    for (final c in list)
      if (c != null) c,
  ];
}

class _SummarySheet extends ConsumerWidget {
  const _SummarySheet({required this.projectId, required this.scroll});

  final String projectId;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(styleControllerProvider(projectId));
    final ctl = ref.read(styleControllerProvider(projectId).notifier);
    final seconds = ref.watch(editorProvider(projectId).select((s) => s.outputSeconds));
    final analysed = ref.watch(editorProvider(projectId).select((s) => s.analysed));
    final track = ref.watch(editorProvider(projectId).select((s) => s.settings.musicTrack));
    // Rankings follow the clip analysis (Requirement 13.13).
    ref.listen(editorProvider(projectId).select((s) => s.analysed), (before, now) {
      if (now && before == false) ctl.requestPriorities();
    });
    return StyleSummaryView(
      state: st,
      scroll: scroll,
      styledSeconds: seconds,
      clipsAnalysed: analysed,
      hasMusicTrack: track != null && track.isNotEmpty,
      onSwitch: (key, on) => ctl.setDimension(key, on: on),
      onApply: ctl.apply,
      onRemove: ctl.remove,
      onSave: ctl.saveStyle,
      onChooseMusic: () => pickMusicTrack(ref, ref.read(editorProvider(projectId).notifier), projectId),
      onTryAgainStructure: ctl.requestPriorities,
      onStartClipAnalysis: () => ref.read(projectAnalysisProvider(projectId).notifier).run(),
    );
  }
}

/// Draws the summary of [state]. All actions are callbacks.
class StyleSummaryView extends StatefulWidget {
  const StyleSummaryView({
    super.key,
    required this.state,
    required this.scroll,
    required this.onSwitch,
    required this.onApply,
    required this.onRemove,
    required this.onSave,
    required this.onChooseMusic,
    required this.onTryAgainStructure,
    required this.onStartClipAnalysis,
    this.styledSeconds = 0,
    this.clipsAnalysed = true,
    this.hasMusicTrack = true,
  });

  final StyleFlowState state;
  final ScrollController scroll;

  /// The styled edit's length now, in seconds (0 when not known).
  final double styledSeconds;

  /// Whether every video clip has its clip analysis.
  final bool clipsAnalysed;
  final bool hasMusicTrack;
  final void Function(String dimension, bool on) onSwitch;
  final VoidCallback onApply;
  final VoidCallback onRemove;
  final Future<bool> Function(String name) onSave;
  final VoidCallback onChooseMusic;
  final VoidCallback onTryAgainStructure;
  final VoidCallback onStartClipAnalysis;

  @override
  State<StyleSummaryView> createState() => _StyleSummaryViewState();
}

class _StyleSummaryViewState extends State<StyleSummaryView> {
  late final TextEditingController _name = TextEditingController(text: widget.state.profile?.name ?? '');

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final p = st.profile;
    final t = Theme.of(context).textTheme;
    if (p == null) {
      return ListView(
        controller: widget.scroll,
        padding: const EdgeInsets.all(SfSpace.lg),
        children: [
          Text('Style summary', style: t.titleLarge),
          const SizedBox(height: SfSpace.sm),
          Text(st.problem?.message ?? 'No style yet. Pick a reference video first.', style: t.bodyMedium),
        ],
      );
    }
    final applied = st.phase == StylePhase.applied;
    final refS = p.format.durationS;
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(SfSpace.lg, 0, SfSpace.lg, SfSpace.xl),
      children: [
        Row(
          children: [
            Expanded(child: Text('Style summary', style: t.titleLarge)),
            if (kReferenceStyleBeta) const StatusPill('Beta', key: Key('style-beta'), tone: PillTone.progress),
          ],
        ),
        const SizedBox(height: SfSpace.xs),
        Text(
          applied ? 'Applied to your edit. Use the switches to change it.' : 'Nothing changes until you tap Apply.',
          style: t.bodyMedium,
        ),
        const SizedBox(height: SfSpace.md),
        for (final key in kStyleDimensionKeys) _dimension(context, key, p),
        const Divider(height: SfSpace.xl),
        if (refS != null)
          Padding(
            key: const Key('style-duration'),
            padding: const EdgeInsets.only(bottom: SfSpace.md),
            child: Text(
              widget.styledSeconds > 0
                  ? 'Reference: ${_s(refS)} s. Your styled edit: ${_s(widget.styledSeconds)} s.'
                  : 'Reference: ${_s(refS)} s.',
              style: t.titleSmall,
            ),
          ),
        if (st.notMatched.isNotEmpty) ...[
          Text('Not matched', style: t.titleMedium),
          const SizedBox(height: SfSpace.xs),
          for (final n in st.notMatched)
            Padding(
              padding: const EdgeInsets.only(bottom: SfSpace.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2, right: SfSpace.sm),
                    child: Icon(Icons.remove_circle_outline, size: 16, color: SfColors.textSecondary),
                  ),
                  Expanded(
                    child: Text(
                      '${n.count > 1 ? '${n.count} \u00d7 ' : ''}${n.kind}: ${n.reason}',
                      key: const Key('style-not-matched'),
                      style: t.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: SfSpace.sm),
        ],
        Text(kCannotAddNote, key: const Key('style-cannot-add'), style: t.bodySmall),
        const SizedBox(height: SfSpace.xs),
        Text(kCopyNothingNote, key: const Key('style-copy-nothing'), style: t.bodySmall),
        const SizedBox(height: SfSpace.xs),
        Text(kOpeningHabitNote, key: const Key('style-opening-habit'), style: t.bodySmall),
        const SizedBox(height: SfSpace.lg),
        if (st.notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: SfSpace.sm),
            child: Text(st.notice!, key: const Key('style-notice'), style: t.bodyMedium),
          ),
        if (!applied)
          PrimaryButton(
            label: 'Apply',
            icon: Icons.auto_fix_high,
            onPressed: st.phase == StylePhase.ready ? widget.onApply : null,
          )
        else
          OutlinedButton.icon(
            key: const Key('style-remove'),
            onPressed: widget.onRemove,
            icon: const Icon(Icons.layers_clear_outlined),
            label: const Text('Remove style'),
          ),
        const SizedBox(height: SfSpace.md),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('style-name'),
                controller: _name,
                maxLength: 40,
                inputFormatters: [LengthLimitingTextInputFormatter(40)],
                decoration: const InputDecoration(labelText: 'Name for this style', counterText: ''),
              ),
            ),
            const SizedBox(width: SfSpace.sm),
            OutlinedButton(
              key: const Key('style-save'),
              onPressed: () => widget.onSave(_name.text.trim()),
              child: const Text('Save style'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _dimension(BuildContext context, String key, StyleProfile p) {
    final st = widget.state;
    final t = Theme.of(context).textTheme;
    final status = st.statusOf(key) ?? p.dimensions[key]!.status;
    final measured = !(p.dimensions[key]?.status.isNotMeasured ?? true);
    final waiting = measured && !widget.clipsAnalysed && kNeedsClipAnalysis.contains(key);
    final on = st.isOn(key);
    final ref = referenceLine(key, p);
    final set = appliedLine(key, st);
    final notes = st.application?.notes[key] ?? const <String>[];

    final (label, tone) = switch (status.state) {
      DimensionState.matched => ('Matched', PillTone.success),
      DimensionState.partlyMatched => ('Partly matched', PillTone.warning),
      DimensionState.notMeasured => ('Not measured', PillTone.neutral),
    };
    final reasons = [if (notes.isNotEmpty) ...notes else if ((status.reason ?? '').isNotEmpty) status.reason!];
    final swatches =
        key == 'subtitle_look'
            ? subtitleSwatches(p, applied: set != null ? st.application?.settings : null)
            : const <int>[];

    return Container(
      key: Key('style-row-$key'),
      margin: const EdgeInsets.only(bottom: SfSpace.sm),
      padding: const EdgeInsets.fromLTRB(SfSpace.md, SfSpace.sm, SfSpace.sm, SfSpace.sm),
      decoration: BoxDecoration(
        color: SfColors.surface,
        borderRadius: BorderRadius.circular(SfRadius.md),
        border: Border.all(color: SfColors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(_titles[key]!, style: t.titleSmall)),
              StatusPill(label, tone: tone),
              Switch(
                key: Key('style-switch-$key'),
                value: on,
                onChanged: st.canSwitch(key) ? (v) => widget.onSwitch(key, v) : null,
              ),
            ],
          ),
          if (ref != null && measured) Text('Reference: $ref', style: t.bodyMedium),
          if (set != null) Text('Set to: $set', style: t.bodyMedium),
          if (swatches.isNotEmpty) _Swatches(colours: swatches),
          if (key == 'transitions' && measured) _TransitionShares(profile: p.transitions),
          if (waiting)
            Padding(
              padding: const EdgeInsets.only(top: SfSpace.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Waiting for the clip analysis.', key: Key('style-waiting-$key'), style: t.bodyMedium),
                  ),
                  TextButton(
                    key: Key('style-analyse-$key'),
                    onPressed: widget.onStartClipAnalysis,
                    child: const Text('Analyse clips'),
                  ),
                ],
              ),
            ),
          for (final r in reasons)
            Padding(
              padding: const EdgeInsets.only(top: SfSpace.xs),
              child: Text(
                r,
                key: Key('style-reason-$key'),
                style: t.bodySmall?.copyWith(color: SfColors.textSecondary),
              ),
            ),
          if (key == 'structure' && measured && on) _structureState(context),
          if (key == 'music' && measured && !widget.hasMusicTrack)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('style-choose-music'),
                onPressed: widget.onChooseMusic,
                icon: const Icon(Icons.library_music_outlined),
                label: const Text('Choose a music track'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _structureState(BuildContext context) {
    final info = widget.state.structure;
    final t = Theme.of(context).textTheme;
    final retry = TextButton(
      key: const Key('style-structure-retry'),
      onPressed: widget.onTryAgainStructure,
      child: const Text('Try again'),
    );
    Widget line(String text, {Widget? action, bool busy = false}) => Padding(
      padding: const EdgeInsets.only(top: SfSpace.xs),
      child: Row(
        children: [
          if (busy)
            const Padding(
              padding: EdgeInsets.only(right: SfSpace.sm),
              child: SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          Expanded(child: Text(text, key: const Key('style-structure-state'), style: t.bodyMedium)),
          if (action != null) action,
        ],
      ),
    );
    switch (info.phase) {
      case StructurePhase.notRequested:
        return const SizedBox.shrink();
      case StructurePhase.waitingForAnalysis:
        return line(
          'Waiting for the clip analysis.',
          action: TextButton(onPressed: widget.onStartClipAnalysis, child: const Text('Analyse clips')),
        );
      case StructurePhase.loading:
        return line('Loading the line rankings.', busy: true);
      case StructurePhase.ready:
        return line('The line rankings are in use.');
      case StructurePhase.waitingForConnection:
        return line('Waiting for a connection. The edit is applied without the rankings.', action: retry);
      case StructurePhase.unavailable:
        final secs = info.retryAfterSeconds;
        final why = (info.reason ?? '').trim();
        final text =
            secs != null && secs > 0
                ? 'The server is busy. Try again in $secs seconds.'
                : (why.isEmpty ? 'The line rankings are missing.' : 'The line rankings are missing: $why.');
        return line(text, action: info.tryAgain ? retry : null);
    }
  }
}

class _Swatches extends StatelessWidget {
  const _Swatches({required this.colours});

  final List<int> colours;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: SfSpace.xs),
    child: Row(
      children: [
        for (final c in colours)
          Container(
            key: Key('style-swatch-${c.toRadixString(16)}'),
            width: 22,
            height: 22,
            margin: const EdgeInsets.only(right: SfSpace.sm),
            decoration: BoxDecoration(
              color: Color(c),
              shape: BoxShape.circle,
              border: Border.all(color: SfColors.outline),
            ),
          ),
      ],
    ),
  );
}

class _TransitionShares extends StatelessWidget {
  const _TransitionShares({required this.profile});

  final TransitionsStyle profile;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final parts = [
      for (final k in TransitionKind.values)
        if ((profile.rates[k] ?? 0) > 0) '${_kindLabels[k]} ${_pct(profile.rates[k]!)}',
      if ((profile.hardCutRate ?? 0) > 0) 'Hard cut ${_pct(profile.hardCutRate!)}',
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: SfSpace.xs),
      child: Text(parts.join(' \u00b7 '), key: const Key('style-transition-shares'), style: t.bodySmall),
    );
  }
}
