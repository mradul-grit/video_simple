import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_engine/media_engine.dart';

import '../../app/theme.dart';
import '../../core/db/db_providers.dart';
import '../analysis/analysis_runner.dart';
import '../analysis/audio_consent.dart';
import '../dub/dub_api.dart' show dubLanguageName;
import '../editor/render_plan.dart';
import '../projects/clip_importer.dart';
import '../projects/clip_list.dart';
import 'edit_controller.dart';
import 'edit_settings.dart';
import 'export_flow.dart';
import 'image_overlay_preview.dart';
import '../style/reference_picker_flow.dart';
import '../style/reference_style_chip.dart';
import '../style/style_controller.dart';
import '../style/style_summary_sheet.dart';
import 'sheets.dart';
import 'subtitle_overlay.dart';
import 'suggestions.dart';

/// The editor: the suggested edit plays at once; category chips switch things on and off.
class EditorV2Screen extends ConsumerStatefulWidget {
  const EditorV2Screen({super.key, required this.projectId, this.openStyleSummary = false});

  final String projectId;

  /// Opens the Style_Summary once the editor is on screen (used when a style was just matched,
  /// for example from a shared reference video).
  final bool openStyleSummary;

  @override
  ConsumerState<EditorV2Screen> createState() => _EditorV2ScreenState();
}

class _EditorV2ScreenState extends ConsumerState<EditorV2Screen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final MediaEngine _engine = ref.read(mediaEngineProvider);
  StreamSubscription<PreviewState>? _stateSub;
  StreamSubscription<String>? _errorSub;
  late final Ticker _ticker;
  int? _texture;
  String? _previewError;
  PreviewState _state = const PreviewState(positionMs: 0, durationMs: 0, playing: false, ended: false);
  DateTime _stateAt = DateTime.now();
  double _position = 0; // seconds, smoothed between engine updates
  bool _scrubbing = false;
  Timer? _planTimer;
  String? _sentPlan;
  List<TimedChunk> _chunks = const [];
  List<TimedChunk> _captions = const [];
  List<PreviewImage> _images = const [];

  /// Width / height of the frame the preview texture was made for.
  double _previewAspect = 9 / 16;
  bool _recreating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_tick)..start();
    unawaited(_startPreview());
    // Analysis runs in the background as soon as the editor opens (after a one-time consent).
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_startAnalysis()));
    if (widget.openStyleSummary) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(showStyleSummary(context, widget.projectId));
      });
    }
  }

  /// "Match a reference": the picker flow, then the summary when a profile is ready. After Apply
  /// the flow screen closes and the editor shows the styled edit.
  Future<void> _matchReference() => showReferencePickerFlow(
    context,
    projectId: widget.projectId,
    onProfileReady: (flow) async {
      await showStyleSummary(flow, widget.projectId);
      if (flow.mounted && ref.read(styleControllerProvider(widget.projectId)).phase == StylePhase.applied) {
        Navigator.of(flow).pop();
      }
    },
  );

  /// The applied-style chip: makes sure the stored style is bound to the editor (after a restart the
  /// controller knows nothing of it), then opens the summary.
  Future<void> _openStyleSummary() {
    ref.read(styleControllerProvider(widget.projectId).notifier).restoreApplied();
    return showStyleSummary(context, widget.projectId);
  }

  bool _consentDeclined = false;
  bool _styleRestored = false;

  Future<void> _startAnalysis() async {
    if (!mounted) return;
    final ok = await ensureAudioConsent(context, ref);
    if (!mounted) return;
    setState(() => _consentDeclined = !ok);
    if (ok) await ref.read(projectAnalysisProvider(widget.projectId).notifier).run();
  }

  Future<void> _startPreview() async {
    _stateSub = _engine.previewState.listen((s) {
      if (_scrubbing || !mounted) return;
      _state = s;
      _stateAt = DateTime.now();
      if (s.playing && !_ticker.isActive) _ticker.start();
    });
    _errorSub = _engine.previewErrors.listen(_onPreviewError);
    try {
      final plan = ref.read(editorProvider(widget.projectId)).plan;
      final id = await _createPreview(plan);
      if (mounted) setState(() => _texture = id);
      _sendPlan(plan, immediate: true);
    } catch (e) {
      if (mounted) setState(() => _previewError = '$e');
    }
  }

  /// Preview texture in the export's shape, longest side 960 px.
  Future<int> _createPreview(RenderPlan? plan) {
    final aspect = outputAspect(plan);
    _previewAspect = aspect;
    final (w, h) = aspect >= 1 ? (960, (960 / aspect).round()) : ((960 * aspect).round(), 960);
    return _engine.createPreview(width: w ~/ 2 * 2, height: h ~/ 2 * 2);
  }

  /// Times the preview was rebuilt after a playback error (see [_onPreviewError]).
  final List<DateTime> _recoveries = [];

  /// The player stopped on an error (a decoder or GPU hiccup on some phones). Rebuild it and go
  /// back to the same moment, at most 3 times a minute, so a fault that keeps coming back shows
  /// its message instead of looping. The export does not use this player.
  void _onPreviewError(String e) {
    if (!mounted) return;
    final now = DateTime.now();
    _recoveries.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    final plan = ref.read(editorProvider(widget.projectId)).plan;
    if (_recoveries.length >= 3 || plan == null || _recreating) {
      setState(() => _previewError = e);
      return;
    }
    _recoveries.add(now);
    unawaited(_recreatePreview(plan, resumeMs: _state.positionMs));
  }

  /// A new player for [plan]: when the export's shape changed (e.g. the first video of a "Video"
  /// project was replaced), or after a playback error, resuming at [resumeMs].
  Future<void> _recreatePreview(RenderPlan plan, {int? resumeMs}) async {
    if (_recreating) return;
    _recreating = true;
    try {
      setState(() => _texture = null);
      await _engine.disposePreview();
      final id = await _createPreview(plan);
      if (!mounted) return;
      _sentPlan = null;
      setState(() {
        _texture = id;
        _previewError = null;
      });
      final current = ref.read(editorProvider(widget.projectId)).plan;
      if (resumeMs != null && resumeMs > 0 && current != null) {
        // The new player must have the plan before it can seek into it.
        final json = jsonEncode(current.json);
        _sentPlan = json;
        await _engine.setPlan(json);
        await _engine.seekTo(resumeMs);
      } else {
        _sendPlan(current, immediate: true);
      }
    } catch (e) {
      if (mounted) setState(() => _previewError = '$e');
    } finally {
      _recreating = false;
    }
  }

  void _tick(Duration _) {
    final s = _state;
    var p = s.positionMs / 1000;
    if (s.playing && !_scrubbing) p += DateTime.now().difference(_stateAt).inMilliseconds / 1000;
    final d = (ref.read(editorProvider(widget.projectId)).plan?.durationS ?? 0);
    p = p.clamp(0, d == 0 ? 0 : d).toDouble();
    if ((p - _position).abs() > 0.04) setState(() => _position = p); // ~25 updates a second
    if (!s.playing && !_scrubbing && DateTime.now().difference(_stateAt).inMilliseconds > 400 && _ticker.isActive) {
      _ticker.stop(); // paused: no frame is requested until playback starts again
    }
  }

  /// Pushes the plan to the engine, debounced so dragging a slider doesn't rebuild every frame.
  void _sendPlan(RenderPlan? plan, {bool immediate = false}) {
    if (plan == null || _texture == null) return;
    if ((outputAspect(plan) - _previewAspect).abs() > 0.01) {
      unawaited(_recreatePreview(plan));
      return;
    }
    _planTimer?.cancel();
    void go() {
      final json = jsonEncode(plan.json);
      if (json == _sentPlan) return;
      _sentPlan = json;
      unawaited(
        _engine
            .setPlan(json)
            .then((_) {
              if (mounted && _previewError != null) setState(() => _previewError = null);
            })
            .catchError((Object e) {
              if (mounted) setState(() => _previewError = '$e');
            }),
      );
    }

    immediate ? go() : _planTimer = Timer(const Duration(milliseconds: 180), go);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(_engine.pause());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _planTimer?.cancel();
    _stateSub?.cancel();
    _errorSub?.cancel();
    unawaited(_engine.disposePreview());
    super.dispose();
  }

  void _togglePlay() => _state.playing ? _engine.pause() : _engine.play();

  void _seek(double s) {
    _state = PreviewState(
      positionMs: (s * 1000).round(),
      durationMs: _state.durationMs,
      playing: _state.playing,
      ended: false,
    );
    _stateAt = DateTime.now();
    setState(() => _position = s);
    if (_state.playing && !_ticker.isActive) _ticker.start();
    unawaited(_engine.seekTo((s * 1000).round()));
  }

  void _seekToItem(EditorState st, EditItem item) {
    final plan = st.plan;
    if (plan == null) return;
    // A cut is shown from a second before it, so you hear what joins up.
    final t = outputTimeFor(plan, item.clipId, item.kind.startsWith('cut.') ? item.start - 1 : item.start);
    if (t != null) _seek(t);
  }

  Future<void> _export(EditorState st) async {
    final plan = st.plan;
    if (plan == null) return;
    if (!st.analysed) {
      final go = await showDialog<bool>(
        context: context,
        builder:
            (d) => AlertDialog(
              title: const Text('Analysis still running'),
              content: const Text(
                'Cuts, subtitles and clean voice are not ready yet. Export the joined clips as they are?',
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Wait')),
                FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Export anyway')),
              ],
            ),
      );
      if (go != true || !mounted) return;
    }
    await runExport(context, ref, projectId: widget.projectId, plan: plan);
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(editorProvider(widget.projectId));
    final analysis = ref.watch(projectAnalysisProvider(widget.projectId));
    final project = ref.watch(localProjectProvider(widget.projectId)).value;
    final ctl = ref.read(editorProvider(widget.projectId).notifier);

    // A reopened project: hand the stored style to the style flow once, so its summary is correct.
    if (!_styleRestored && st.loaded && st.settings.appliedStyle != null) {
      _styleRestored = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(styleControllerProvider(widget.projectId).notifier).restoreApplied();
      });
    }

    ref.listen(editorProvider(widget.projectId), (prev, next) {
      _sendPlan(next.plan);
      if (next.plan != null && !identical(prev?.plan, next.plan)) {
        final clipOf = {for (final i in next.items) i.id: i.clipId};
        _chunks = timedChunks(next.plan!, clipOf);
        _captions = timedChunks(next.plan!, clipOf, kind: 'captions');
        _images = previewImages(next.plan!);
      }
    });
    if (_chunks.isEmpty && st.plan != null && st.items.isNotEmpty) {
      final clipOf = {for (final i in st.items) i.id: i.clipId};
      _chunks = timedChunks(st.plan!, clipOf);
      _captions = timedChunks(st.plan!, clipOf, kind: 'captions');
      _images = previewImages(st.plan!);
    }

    final duration = st.outputSeconds;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(project?.title ?? 'Editor', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: 'Undo', onPressed: st.canUndo ? ctl.undo : null, icon: const Icon(Icons.undo_rounded)),
          IconButton(tooltip: 'Redo', onPressed: st.canRedo ? ctl.redo : null, icon: const Icon(Icons.redo_rounded)),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'clips') context.push('/p/${widget.projectId}/clips');
            },
            itemBuilder: (_) => const [PopupMenuItem(value: 'clips', child: Text('Clips and order'))],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(SfSpace.md, SfSpace.sm, SfSpace.md, 0),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: outputAspect(st.plan),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(SfRadius.md),
                      child: ColoredBox(
                        color: Colors.black,
                        child: GestureDetector(
                          onTap: _togglePlay,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (_texture != null) Texture(textureId: _texture!),
                              if (_texture == null && _previewError == null)
                                const Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
                              // Paused: pictures and subtitles show an outline; drag to move, pinch to resize.
                              ImageOverlayPreview(
                                images: _images,
                                positionS: _position,
                                editable: !_state.playing && _texture != null,
                                onPlaced: ctl.placeImage,
                              ),
                              SubtitleOverlay(
                                chunks: _chunks,
                                positionS: _position,
                                settings: st.settings,
                                editable: !_state.playing && _texture != null,
                                onPlaced: ctl.placeSubtitles,
                              ),
                              if (st.settings.captions) CaptionOverlay(chunks: _captions, positionS: _position),
                              if (st.settings.dubLanguage != null &&
                                  st.plan?.json['voice'] is Map &&
                                  (st.plan!.json['voice']! as Map)['mode'] == 'dub')
                                Positioned(
                                  left: 8,
                                  top: 8,
                                  child: IgnorePointer(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        'AI voice \u00b7 ${dubLanguageName(st.settings.dubLanguage!)}',
                                        key: const Key('dub-badge'),
                                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ),
                                ),
                              if (!_state.playing && _texture != null)
                                const IgnorePointer(
                                  child: Center(
                                    child: Icon(Icons.play_circle_fill_rounded, size: 72, color: Colors.white70),
                                  ),
                                ),
                              if (_texture != null && ctl.hasEnhancement)
                                Positioned(
                                  right: 8,
                                  top: 8,
                                  child: Listener(
                                    key: const Key('compare-original'),
                                    onPointerDown: (_) => ctl.setCompare(true),
                                    onPointerUp: (_) => ctl.setCompare(false),
                                    onPointerCancel: (_) => ctl.setCompare(false),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: const Text(
                                        'Hold: original',
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ),
                                ),
                              if (_previewError != null)
                                Positioned(
                                  left: 12,
                                  right: 12,
                                  bottom: 12,
                                  child: Text(_previewError!, style: t.bodySmall?.copyWith(color: SfColors.danger)),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SfSpace.md),
              child: Row(
                children: [
                  IconButton(
                    onPressed: _texture == null ? null : _togglePlay,
                    icon: Icon(_state.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  ),
                  Text(formatClipDuration((_position * 1000).round()), style: t.bodySmall),
                  Expanded(
                    child: Slider(
                      value: _position.clamp(0, duration <= 0 ? 1 : duration).toDouble(),
                      max: duration <= 0 ? 1 : duration,
                      onChangeStart: (_) => _scrubbing = true,
                      onChanged: _seek,
                      onChangeEnd: (_) => _scrubbing = false,
                    ),
                  ),
                  Text(formatClipDuration((duration * 1000).round()), style: t.bodySmall),
                ],
              ),
            ),
            if (_consentDeclined && !st.analysed)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
                child: Row(
                  children: [
                    const Icon(Icons.mic_off_outlined, size: 18, color: SfColors.textSecondary),
                    const SizedBox(width: SfSpace.sm),
                    Expanded(child: Text('Cuts, subtitles and clean voice need your audio.', style: t.bodySmall)),
                    TextButton(onPressed: _startAnalysis, child: const Text('Allow')),
                  ],
                ),
              )
            else
              _StatusLine(
                st: st,
                analysis: analysis,
                onRetry: (id) => ref.read(projectAnalysisProvider(widget.projectId).notifier).retry(id),
                onRetryAi: () => ref.read(projectAnalysisProvider(widget.projectId).notifier).retryAi(),
              ),
            _ChipRow(
              st: st,
              onMatchReference: _matchReference,
              onOpenStyle: _openStyleSummary,
              onOpen:
                  (category) => showCategorySheet(
                    context,
                    projectId: widget.projectId,
                    category: category,
                    onSeek: (item) => _seekToItem(ref.read(editorProvider(widget.projectId)), item),
                    positionS: () => _position,
                    onSeekTime: _seek,
                  ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SfSpace.md, SfSpace.sm, SfSpace.md, SfSpace.md),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: st.plan == null ? null : () => _export(st),
                  icon: const Icon(Icons.ios_share_rounded),
                  label: const Text('Export'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Width / height of the export (9:16 until there is a plan).
double outputAspect(RenderPlan? plan) {
  final o = plan?.json['output'];
  if (o is! Map) return 9 / 16;
  final w = (o['width'] as num?)?.toDouble() ?? 1080, h = (o['height'] as num?)?.toDouble() ?? 1920;
  return h <= 0 ? 9 / 16 : w / h;
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.st, required this.analysis, required this.onRetry, required this.onRetryAi});

  final EditorState st;
  final ProjectAnalysisState analysis;
  final void Function(String clipId) onRetry;
  final VoidCallback onRetryAi;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (!st.loaded) return const SizedBox(height: 40);
    final failed = analysis.clips.entries.where((e) => e.value.phase == ClipPhase.failed).toList();
    if (failed.isNotEmpty) {
      final f = failed.first;
      final i = st.clips.indexWhere((c) => c.id == f.key);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
        child: Row(
          children: [
            const Icon(Icons.error_outline_rounded, color: SfColors.danger, size: 18),
            const SizedBox(width: SfSpace.sm),
            Expanded(
              child: Text(
                'Clip ${i + 1}: ${f.value.error ?? 'analysis failed'}',
                style: t.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (f.value.retryable) TextButton(onPressed: () => onRetry(f.key), child: const Text('Retry')),
          ],
        ),
      );
    }
    if (!st.analysed) {
      final current = analysis.clips.entries.where((e) => e.value.phase != ClipPhase.done).firstOrNull;
      final i = current == null ? -1 : st.clips.indexWhere((c) => c.id == current.key);
      final label =
          current == null
              ? 'Starting analysis'
              : '${current.value.detail ?? current.value.phase.label}${st.clips.length > 1 && i >= 0 ? ' \u00b7 clip ${i + 1} of ${st.clips.length}' : ''}';
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg, vertical: SfSpace.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: t.bodySmall),
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: analysis.overall == 0 ? null : analysis.overall,
              borderRadius: BorderRadius.circular(2),
            ),
          ],
        ),
      );
    }
    if (analysis.ai == AiPhase.running) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg, vertical: SfSpace.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Finding retakes and writing captions\u2026', style: t.bodySmall),
            const SizedBox(height: 4),
            LinearProgressIndicator(borderRadius: BorderRadius.circular(2)),
          ],
        ),
      );
    }
    if (analysis.ai == AiPhase.failed) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
        child: Row(
          children: [
            const Icon(Icons.auto_awesome_outlined, color: SfColors.warning, size: 18),
            const SizedBox(width: SfSpace.sm),
            Expanded(
              child: Text(
                'AI suggestions: ${analysis.aiError ?? 'not available'}',
                style: t.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(onPressed: onRetryAi, child: const Text('Retry')),
          ],
        ),
      );
    }
    final removed = st.cutSeconds;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg, vertical: SfSpace.xs),
      child: Text(
        '${formatClipDuration((st.sourceSeconds * 1000).round())} \u2192 ${formatClipDuration((st.outputSeconds * 1000).round())}'
        '${removed >= 0.5 ? ' \u00b7 ${removed.toStringAsFixed(0)} s of silence and fillers removed' : ''}',
        style: t.bodySmall,
      ),
    );
  }
}

class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.st, required this.onOpen, required this.onMatchReference, required this.onOpenStyle});

  final EditorState st;
  final void Function(String category) onOpen;
  final VoidCallback onMatchReference;
  final VoidCallback onOpenStyle;

  @override
  Widget build(BuildContext context) {
    final s = st.settings;
    final chips = <(String, IconData, String, bool)>[
      ('cuts', Icons.content_cut_rounded, 'Cuts', s.cuts),
      ('subtitles', Icons.subtitles_outlined, 'Subtitles', s.subtitles),
      ('voice', Icons.graphic_eq_rounded, 'Voice', s.voice != VoiceMode.off),
      ('look', Icons.wb_sunny_outlined, 'Look', s.light != LightPreset.off || s.autoZoom),
      ('music', Icons.music_note_outlined, 'Music', s.music && s.musicTrack != null),
      ('captions', Icons.title_rounded, 'Captions', s.captions && st.ofKind('caption').isNotEmpty),
      ('images', Icons.image_outlined, 'Images', (s.images && st.ofKind('image').isNotEmpty) || s.userMedia.isNotEmpty),
    ];
    // "Match a reference" needs a video clip to style (a project of photos only has none).
    final hasVideo = st.clips.any((c) => !c.isImage);
    final applied = s.appliedStyle;
    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: SfSpace.md, vertical: SfSpace.xs),
        itemCount: chips.length + (hasVideo ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(width: SfSpace.sm),
        itemBuilder: (context, index) {
          if (hasVideo && index == 0) {
            return ReferenceStyleChip(
              appliedName: applied?.profileName,
              onTap: applied == null ? onMatchReference : onOpenStyle,
            );
          }
          final i = hasVideo ? index - 1 : index;
          final (id, icon, label, on) = chips[i];
          return _CategoryChip(icon: icon, label: label, on: on, onTap: () => onOpen(id));
        },
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.icon, required this.label, required this.on, required this.onTap});

  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = on ? SfColors.accent : SfColors.textSecondary;
    return InkWell(
      borderRadius: BorderRadius.circular(SfRadius.md),
      onTap: onTap,
      child: Container(
        width: 72,
        decoration: BoxDecoration(
          color: on ? SfColors.accent.withValues(alpha: .12) : SfColors.surfaceRaised,
          borderRadius: BorderRadius.circular(SfRadius.md),
          border: Border.all(color: on ? SfColors.accent.withValues(alpha: .6) : SfColors.outline),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}
