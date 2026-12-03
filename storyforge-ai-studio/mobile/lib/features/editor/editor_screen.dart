import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/api_client.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../shared/widgets.dart';
import 'autosave.dart';
import 'captions_panel.dart';
import 'edit_decisions.dart';
import 'edit_plan.dart';
import 'editor_doc.dart';
import 'preview.dart';
import 'story_panel.dart';
import 'timeline.dart';

/// The editor: portrait result preview, a timeline with draggable cut handles, and panels
/// for cuts, captions and the transcript. Every change is one undoable step, saved on the
/// device at once and synced to the server shortly after.
class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  final _preview = GlobalKey<EditorPreviewState>();
  final _position = ValueNotifier<double>(0);
  EditHistory? _history;
  Autosave? _autosave;
  bool _opening = false;
  String? _selectedCut;
  AudioPreset _audio = AudioPreset.clean;
  bool _rendering = false;
  int _renderProgress = 0;
  String? _renderStage;
  AnalysisResult? _fresh; // newer analysis fetched while the story job runs
  Timer? _storyPoll;

  String get _id => widget.projectId;
  EditorDoc get _doc => _history!.current;

  /// Poll while story analysis runs; stop when it finishes or fails.
  void _watchStory(AnalysisResult a) {
    final working = a.story?.isWorking ?? false;
    if (working && _storyPoll == null) {
      _storyPoll = Timer.periodic(const Duration(seconds: 4), (_) => _refreshAnalysis());
    } else if (!working) {
      _storyPoll?.cancel();
      _storyPoll = null;
    }
  }

  Future<void> _refreshAnalysis() async {
    final AnalysisResult a;
    try {
      a = await ref.read(apiProvider).getAnalysis(_id);
    } catch (_) {
      return; // transient: the next tick tries again
    }
    if (!mounted || _history == null) return;
    final server = EditorDoc.fromAnalysis(a);
    setState(() {
      _fresh = a;
      // New captions and removal suggestions join the edit without touching the user's edits.
      if (_doc.lacksAnyOf(server)) {
        _history!.absorb(server);
        _autosave!.absorbServer(server);
      }
    });
    _watchStory(a);
  }

  Future<void> _retryStory(StoryStatus s) async {
    try {
      await ref.read(apiProvider).retryJob(s.jobId);
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
      return;
    }
    await _refreshAnalysis();
  }

  @override
  void dispose() {
    _storyPoll?.cancel();
    _autosave?.removeListener(_onSaveState);
    _autosave?.dispose();
    _position.dispose();
    super.dispose();
  }

  void _onSaveState() {
    if (mounted) setState(() {});
  }

  // --------------------------------------------------------------------------- open

  Future<void> _open(AnalysisResult a) async {
    _opening = true;
    final server = EditorDoc.fromAnalysis(a);
    final store = ref.read(draftStoreProvider);
    Map<String, dynamic>? draft;
    try {
      draft = await store.load(_id);
    } catch (_) {
      draft = null; // an unreadable draft must not block the editor
    }
    if (!mounted) return;
    final resolved = resolveDraft(server, draft);
    final autosave = Autosave(api: ref.read(apiProvider), store: store, projectId: _id, synced: server)
      ..addListener(_onSaveState);
    setState(() {
      _history = EditHistory(resolved.doc.restrictedTo(a));
      _autosave = autosave;
    });
    if (resolved.restored) {
      autosave.changed(_doc);
      showSnack(context, 'Restored edits saved on this device');
    }
    _watchStory(a);
  }

  // --------------------------------------------------------------------------- edits

  void _commit(EditorDoc next) {
    if (_history!.push(next)) {
      setState(() {});
      _autosave!.changed(_doc);
    }
  }

  void _undo() {
    if (_history!.undo()) {
      setState(() {});
      _autosave!.changed(_doc);
    }
  }

  void _redo() {
    if (_history!.redo()) {
      setState(() {});
      _autosave!.changed(_doc);
    }
  }

  CutEdit _cutEdit(CutProposal c) => _doc.cuts[c.id] ?? CutEdit(start: c.start, end: c.end, accepted: c.accepted);

  void _decide(CutProposal c, bool accepted) => _commit(_doc.withCut(c.id, _cutEdit(c).copyWith(accepted: accepted)));

  /// A handle drag sets the cut's bounds and applies it: you adjust what you are cutting.
  void _adjust(String id, double start, double end) {
    final e = _doc.cuts[id];
    if (e == null) return;
    _commit(_doc.withCut(id, CutEdit(start: start, end: end, accepted: true)));
  }

  void _nudge(CutProposal c, {required bool startEdge, required double delta, required double duration}) {
    final e = _cutEdit(c);
    final start = startEdge ? (e.start + delta).clamp(0.0, e.end - minCutSeconds) : e.start;
    final end = startEdge ? e.end : (e.end + delta).clamp(e.start + minCutSeconds, duration);
    _adjust(c.id, double.parse(start.toStringAsFixed(2)), double.parse(end.toStringAsFixed(2)));
    _seek(startEdge ? start : end);
  }

  void _showCaption(EditorialCaption c, bool shown) => _commit(
    _doc.withCaption(c.id, (_doc.captions[c.id] ?? CaptionEdit(text: c.text, shown: false)).copyWith(shown: shown)),
  );

  void _editCaption(EditorialCaption c, String text) => _commit(
    _doc.withCaption(c.id, (_doc.captions[c.id] ?? CaptionEdit(text: c.text, shown: false)).copyWith(text: text)),
  );

  void _seek(double s) {
    _position.value = s;
    _preview.currentState?.seek(s);
  }

  // --------------------------------------------------------------------------- derived

  // Laid out once per (text, size): the preview and the export manifest share these lines.
  final _lineCache = <(String, double), List<String>>{};

  /// The single set of decisions for the timeline, preview and export.
  EditDecisions _decisions(AnalysisResult a, MediaAsset media) => EditDecisions.resolve(
    doc: _doc,
    analysis: a,
    sourceDuration: media.durationSeconds ?? 0,
    audio: _audio,
    lineCache: _lineCache,
  );

  // --------------------------------------------------------------------------- export

  Future<void> _render(MediaAsset media, AnalysisResult a) async {
    final decisions = _decisions(a, media);
    if (decisions.isEmpty) {
      showSnack(context, 'Every part of the video is cut. Reject a cut to keep something.');
      return;
    }
    final api = ref.read(apiProvider);
    setState(() {
      _rendering = true;
      _renderProgress = 0;
      _renderStage = 'Saving your edit';
    });
    try {
      await _autosave!.flush();
      final manifest = decisions.toManifest(projectId: _id, mediaId: media.id);
      int version;
      try {
        version = await api.saveManifest(_id, manifest, expectedVersion: await api.latestManifestVersion(_id));
      } on ApiException catch (e) {
        if (!e.isConflict) rethrow;
        // Another save landed first. The manifest is built from this editor's state, so save on top.
        version = await api.saveManifest(_id, manifest, expectedVersion: await api.latestManifestVersion(_id));
      }
      final job = await api.startRender(_id, manifestVersion: version, preset: 'preview');
      final done = await pollUntil(
        () => api.getRender(job.id),
        isDone: (r) => r.isTerminal,
        isActive: () => mounted,
        onUpdate: (r) {
          if (mounted) {
            setState(() {
              _renderProgress = r.progress;
              _renderStage = r.stage;
            });
          }
        },
      );
      if (!mounted) return;
      ref.invalidate(exportsProvider(_id));
      ref.invalidate(allExportsProvider);
      if (done.succeeded) {
        showSnack(context, 'Export ready');
        context.go('/exports');
      } else {
        showSnack(context, done.message ?? 'The render failed. Please retry.');
      }
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  // --------------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final analysis = ref.watch(editorAnalysisProvider(_id));
    final media = ref.watch(mediaProvider(_id));
    final info = ref.watch(systemInfoProvider);
    if (analysis case AsyncData(:final value) when _history == null && !_opening) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _history == null && !_opening) unawaited(_open(value));
      });
    }
    final save = _autosave?.state;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Edit'),
            if (save != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  save.label,
                  key: const Key('save-state'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: switch (save) {
                      SaveState.failed => SfColors.danger,
                      SaveState.offline => SfColors.warning,
                      _ => SfColors.textSecondary,
                    },
                  ),
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Undo',
            onPressed: _history?.canUndo == true && !_rendering ? _undo : null,
            icon: const Icon(Icons.undo_rounded),
          ),
          IconButton(
            tooltip: 'Redo',
            onPressed: _history?.canRedo == true && !_rendering ? _redo : null,
            icon: const Icon(Icons.redo_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: switch ((analysis, media)) {
          (AsyncError(:final error), _) || (_, AsyncError(:final error)) => ErrorView(
            error: error,
            onRetry: () {
              ref.invalidate(editorAnalysisProvider(_id));
              ref.invalidate(mediaProvider(_id));
            },
          ),
          (AsyncData(value: final a), AsyncData(value: final m)) when _history != null => _buildEditor(
            context,
            _fresh ?? a,
            m.where((x) => x.isReady).lastOrNull,
            // The analysis says what produced it; older analyses fall back to the server mode.
            a.provenance?.isDemo ?? (info.value?.demoMode ?? false),
          ),
          _ => const LoadingView(label: 'Loading your edit'),
        },
      ),
    );
  }

  Widget _buildEditor(BuildContext context, AnalysisResult a, MediaAsset? media, bool demo) {
    if (media == null) {
      return const MessageView(
        icon: Icons.videocam_off_outlined,
        title: 'No video in this project',
        message: 'Go back and add a recording first.',
      );
    }
    final duration = media.durationSeconds ?? 0;
    final decisions = _decisions(a, media);
    final cuts = decisions.cuts;
    final kept = decisions.resultDuration;
    final pending = decisions.pendingCuts;
    final selected = cuts.where((c) => c.id == _selectedCut).firstOrNull;
    final t = Theme.of(context).textTheme;

    return LayoutBuilder(
      builder: (context, box) {
        // Height budget: the panel below the tabs always gets room for a full cut card
        // (Keep/Cut visible) before the preview takes the rest. Small phones get a smaller
        // preview; scrolling the panel collapses the header and the tabs stay pinned.
        final previewH = (box.maxHeight - _renderBarHeight - _headerChrome - _minPanelHeight).clamp(96.0, 440.0);
        return DefaultTabController(
          length: 4,
          child: Column(
            children: [
              Expanded(
                child: NestedScrollView(
                  headerSliverBuilder:
                      (context, _) => [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(SfSpace.md, 0, SfSpace.md, 0),
                          sliver: SliverList.list(
                            children: [
                              Center(
                                child: EditorPreview(
                                  key: _preview,
                                  projectId: _id,
                                  media: media,
                                  height: previewH,
                                  decisions: decisions,
                                  position: _position,
                                ),
                              ),
                              CutTimeline(
                                duration: duration,
                                cuts: cuts,
                                captions: a.captions,
                                isShown: (c) => _doc.captions[c.id]?.shown == true,
                                position: _position,
                                selectedCutId: _selectedCut,
                                onSeek: _seek,
                                onSelect: (id) => setState(() => _selectedCut = id),
                                onAdjust: _adjust,
                              ),
                              const SizedBox(height: SfSpace.xs),
                              SizedBox(
                                height: _resultRowHeight,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Result ${formatDuration(kept)} of ${formatDuration(duration)}'
                                        '${pending > 0 ? ' \u00b7 $pending cut${pending == 1 ? '' : 's'} to review' : ''}',
                                        style: t.bodyMedium,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    // Compact here; the full explanation is on the project screen.
                                    if (demo)
                                      Semantics(
                                        label: 'Demo mode: suggestions are placeholder data, not real AI output.',
                                        child: const ExcludeSemantics(
                                          child: StatusPill('Demo data', tone: PillTone.warning),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (selected != null)
                                _SelectedCutBar(
                                  cut: selected,
                                  onNudge:
                                      (startEdge, delta) =>
                                          _nudge(selected, startEdge: startEdge, delta: delta, duration: duration),
                                  onClose: () => setState(() => _selectedCut = null),
                                ),
                            ],
                          ),
                        ),
                        const SliverPersistentHeader(pinned: true, delegate: _PinnedTabs()),
                      ],
                  body: TabBarView(
                    children: [
                      _CutsList(
                        cuts: cuts,
                        selectedId: _selectedCut,
                        onDecide: _decide,
                        onSelect: (c) {
                          setState(() => _selectedCut = c.id);
                          _seek(c.start);
                        },
                      ),
                      CaptionsPanel(
                        captions: a.captions,
                        edits: _doc.captions,
                        segments: a.segments,
                        style: _doc.style,
                        onStyle: (s) => _commit(_doc.withStyle(s)),
                        onShow: _showCaption,
                        onEdit: _editCaption,
                        onSeek: _seek,
                      ),
                      StoryPanel(beats: a.beats, status: a.story, onSeek: _seek, onRetry: _retryStory),
                      _TranscriptList(segments: a.segments, provenance: a.provenance, onSeek: _seek),
                    ],
                  ),
                ),
              ),
              _RenderBar(
                audio: _audio,
                onAudio: _rendering ? null : (v) => setState(() => _audio = v),
                rendering: _rendering,
                progress: _renderProgress,
                stage: _renderStage,
                onRender: () => _render(media, a),
              ),
            ],
          ),
        );
      },
    );
  }
}

// Editor height budget (dp). Header chrome = preview controls 52 + timeline 68 + gap 4 +
// result row 28 + tabs 48. The minimum panel fits one full cut card with its Keep/Cut row.
const _renderBarHeight = 76.0;
const _resultRowHeight = 28.0;
const _headerChrome = 52.0 + CutTimeline.height + 4 + _resultRowHeight + 48;
const _minPanelHeight = 200.0;

/// Panel tabs that stay on screen when the preview and timeline scroll away.
class _PinnedTabs extends SliverPersistentHeaderDelegate {
  const _PinnedTabs();

  static const _tabs = TabBar(
    labelPadding: EdgeInsets.symmetric(horizontal: 4),
    tabs: [Tab(text: 'Cuts'), Tab(text: 'Captions'), Tab(text: 'Story'), Tab(text: 'Transcript')],
  );

  @override
  double get minExtent => _tabs.preferredSize.height;

  @override
  double get maxExtent => _tabs.preferredSize.height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      const ColoredBox(color: SfColors.canvas, child: _tabs);

  @override
  bool shouldRebuild(covariant _PinnedTabs oldDelegate) => false;
}

String _tenths(double s) {
  final m = s ~/ 60;
  final rest = s - m * 60;
  return '$m:${rest.toStringAsFixed(1).padLeft(4, '0')}';
}

// ---------------------------------------------------------------------------- selected cut

class _SelectedCutBar extends StatelessWidget {
  const _SelectedCutBar({required this.cut, required this.onNudge, required this.onClose});
  final CutProposal cut;
  final void Function(bool startEdge, double delta) onNudge;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget nudge(String label, bool startEdge) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '$label earlier',
          visualDensity: VisualDensity.compact,
          onPressed: () => onNudge(startEdge, -0.1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Text(_tenths(startEdge ? cut.start : cut.end), style: t.labelLarge),
        IconButton(
          tooltip: '$label later',
          visualDensity: VisualDensity.compact,
          onPressed: () => onNudge(startEdge, 0.1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: SfSpace.xs),
      child: Container(
        key: const Key('selected-cut'),
        padding: const EdgeInsets.symmetric(horizontal: SfSpace.xs),
        decoration: BoxDecoration(
          color: SfColors.surface,
          borderRadius: BorderRadius.circular(SfRadius.sm),
          border: Border.all(color: SfColors.outline),
        ),
        child: Row(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(children: [nudge('Start', true), Text('\u2013', style: t.labelLarge), nudge('End', false)]),
              ),
            ),
            IconButton(tooltip: 'Done', onPressed: onClose, icon: const Icon(Icons.check_rounded)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------- lists

class _CutsList extends StatelessWidget {
  const _CutsList({required this.cuts, required this.selectedId, required this.onDecide, required this.onSelect});

  final List<CutProposal> cuts;
  final String? selectedId;
  final void Function(CutProposal, bool) onDecide;
  final ValueChanged<CutProposal> onSelect;

  @override
  Widget build(BuildContext context) {
    if (cuts.isEmpty) {
      return const ScrollableFill(
        child: MessageView(
          icon: Icons.check_circle_outline_rounded,
          title: 'No cuts suggested',
          message: 'No long pauses or filler words were found. Your video is kept as recorded.',
        ),
      );
    }
    final t = Theme.of(context).textTheme;
    return ListView.separated(
      padding: const EdgeInsets.all(SfSpace.md),
      itemCount: cuts.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: SfSpace.sm),
      itemBuilder: (_, i) {
        if (i == cuts.length) {
          return Text('Tap a cut on the timeline, then drag its handles to adjust it.', style: t.bodyMedium);
        }
        final c = cuts[i];
        final a = c.accepted;
        final lowConfidence = c.confidence < 0.6;
        return Card(
          shape:
              c.id == selectedId
                  ? RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(SfRadius.md),
                    side: const BorderSide(color: SfColors.textPrimary, width: 1.5),
                  )
                  : null,
          child: Padding(
            padding: const EdgeInsets.all(SfSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => onSelect(c),
                        child: Text(
                          '${_tenths(c.start)} \u2013 ${_tenths(c.end)} \u00b7 ${cutTypeLabel(c.cutType)}',
                          style: t.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    StatusPill(
                      switch (a) {
                        true => 'Cut',
                        false => 'Kept',
                        null => 'Review',
                      },
                      tone: switch (a) {
                        true => PillTone.danger,
                        false => PillTone.success,
                        null => PillTone.warning,
                      },
                    ),
                  ],
                ),
                const SizedBox(height: SfSpace.xs),
                // One line each: a card's height must not depend on text width or font scale,
                // so Keep/Cut stay where the layout budget expects them.
                Text(c.reason, style: t.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  'Confidence ${(c.confidence * 100).round()}%${lowConfidence ? ' \u00b7 low, listen before cutting' : ''}',
                  style: t.bodyMedium?.copyWith(color: lowConfidence ? SfColors.warning : null),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: SfSpace.sm),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: a == false ? null : () => onDecide(c, false),
                        child: const Text('Keep'),
                      ),
                    ),
                    const SizedBox(width: SfSpace.sm),
                    Expanded(
                      child: FilledButton(
                        onPressed: a == true ? null : () => onDecide(c, true),
                        child: const Text('Cut'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Plain-language name for a cut proposal's type.
String cutTypeLabel(String type) => switch (type) {
  'pause' => 'pause',
  'silence' => 'silence',
  'filler' => 'filler word',
  'removal' => 'suggested removal',
  _ => type,
};

/// Who produced the analysis, in words a creator understands.
String provenanceLine(AnalysisProvenance p) {
  if (p.isDemo) return 'Demo data: placeholder text, not real AI output.';
  String one(ProviderInfo i) =>
      '${i.model ?? i.name} ${switch (i.runs) {
            'local' => 'on your StoryForge server',
            'cloud' => 'in the cloud',
            _ => '',
          }}'
          .trim();
  final story = p.story;
  return 'Transcribed by ${one(p.transcription)}'
      '${story == null ? '' : ' \u00b7 story by ${one(story)}'}';
}

class _TranscriptList extends StatelessWidget {
  const _TranscriptList({required this.segments, required this.provenance, required this.onSeek});
  final List<TranscriptSegment> segments;
  final AnalysisProvenance? provenance;
  final void Function(double) onSeek;

  @override
  Widget build(BuildContext context) {
    final speech = segments.where((s) => s.isSpeech && s.text.trim().isNotEmpty).toList();
    if (speech.isEmpty) {
      return const ScrollableFill(
        child: MessageView(
          icon: Icons.hearing_disabled_outlined,
          title: 'No speech found',
          message: 'The transcript is empty.',
        ),
      );
    }
    final t = Theme.of(context).textTheme;
    final p = provenance;
    final header = p == null ? 0 : 1;
    return ListView.builder(
      padding: const EdgeInsets.all(SfSpace.md),
      itemCount: speech.length + header,
      itemBuilder: (_, index) {
        if (index < header) {
          return Padding(
            padding: const EdgeInsets.only(bottom: SfSpace.sm),
            child: Text(
              provenanceLine(p!),
              key: const Key('provenance-line'),
              style: t.bodyMedium?.copyWith(color: p.isDemo ? SfColors.warning : null),
            ),
          );
        }
        final s = speech[index - header];
        final low = (s.confidence ?? 1) < 0.6;
        return InkWell(
          onTap: () => onSeek(s.start),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: SfSpace.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 48,
                  child: Text(formatDuration(s.start), style: t.labelSmall?.copyWith(color: SfColors.accent)),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.text, style: t.bodyLarge),
                      if (low)
                        Text('Low confidence, check this line', style: t.bodyMedium?.copyWith(color: SfColors.warning)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------- render bar

class _RenderBar extends StatelessWidget {
  const _RenderBar({
    required this.audio,
    required this.onAudio,
    required this.rendering,
    required this.progress,
    required this.stage,
    required this.onRender,
  });

  final AudioPreset audio;
  final ValueChanged<AudioPreset>? onAudio;
  final bool rendering;
  final int progress;
  final String? stage;
  final VoidCallback onRender;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('render-bar'),
    // Kept to one row (_renderBarHeight) so small screens keep room for the editing panel.
    padding: const EdgeInsets.fromLTRB(SfSpace.md, SfSpace.sm, SfSpace.md, 12),
    decoration: const BoxDecoration(color: SfColors.surface, border: Border(top: BorderSide(color: SfColors.outline))),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rendering) ...[
          Semantics(
            liveRegion: true,
            label: 'Rendering $progress percent',
            child: Text(
              '${switch (stage) {
                'rendering' => 'Rendering',
                'verifying' => 'Checking the export',
                'completed' => 'Done',
                null => 'Starting',
                _ => 'Preparing',
              }} \u00b7 $progress%',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          const SizedBox(height: SfSpace.sm),
          LinearProgressIndicator(value: progress > 0 ? progress / 100 : null),
          const SizedBox(height: SfSpace.sm),
        ],
        Row(
          children: [
            Expanded(
              flex: 5,
              child: Semantics(
                label: 'Audio',
                child: DropdownButton<AudioPreset>(
                  value: audio,
                  isExpanded: true,
                  underline: const SizedBox.shrink(),
                  onChanged: onAudio == null ? null : (v) => onAudio!(v!),
                  items: [
                    for (final p in AudioPreset.values)
                      DropdownMenuItem(
                        value: p,
                        child: Row(
                          children: [
                            const Icon(Icons.graphic_eq_rounded, size: 18, color: SfColors.textSecondary),
                            const SizedBox(width: SfSpace.xs),
                            Expanded(child: Text(p.label, overflow: TextOverflow.ellipsis)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: SfSpace.sm),
            Expanded(
              flex: 6,
              child: PrimaryButton(
                label: 'Export video',
                icon: Icons.ios_share_rounded,
                busy: rendering,
                onPressed: onRender,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
