import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_engine/media_engine.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/theme.dart';
import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../../shared/widgets.dart';
import '../exports/local_exports.dart';
import '../projects/clip_importer.dart';
import '../projects/clip_list.dart';
import 'render_plan.dart';

PlanClip planClipFromRow(ClipRow c) => PlanClip(
  id: c.id,
  uri: c.uri,
  durationS: c.durationMs / 1000,
  width: c.width,
  height: c.height,
  rotation: c.rotation,
  fps: c.fps,
  hasAudio: c.hasAudio,
  isHdr: c.isHdr,
);

/// Joined preview of a local project, played by the on-device engine, with export.
/// Cuts, subtitles and the other toggles arrive with the analysis steps (B6+).
class PlanPreviewScreen extends ConsumerStatefulWidget {
  const PlanPreviewScreen({super.key, required this.projectId});

  final String projectId;

  @override
  ConsumerState<PlanPreviewScreen> createState() => _PlanPreviewScreenState();
}

class _PlanPreviewScreenState extends ConsumerState<PlanPreviewScreen> with WidgetsBindingObserver {
  late final MediaEngine _engine = ref.read(mediaEngineProvider);
  StreamSubscription<PreviewState>? _stateSub;
  StreamSubscription<String>? _errorSub;
  int? _texture;
  PreviewState _state = const PreviewState(positionMs: 0, durationMs: 0, playing: false, ended: false);
  String? _error;
  RenderPlan? _plan;
  bool _scrubbing = false;
  double? _exportProgress;
  ExportRow? _exported;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final clips = await ref.read(localProjectsRepoProvider).clips(widget.projectId);
      if (clips.isEmpty) throw StateError('This project has no clips.');
      _plan = buildRenderPlan(
        projectId: widget.projectId,
        clips: [for (final c in clips) planClipFromRow(c)],
        suggestions: const [],
      );
      _stateSub = _engine.previewState.listen((s) {
        if (mounted && !_scrubbing) setState(() => _state = s);
      });
      _errorSub = _engine.previewErrors.listen((e) {
        if (mounted) setState(() => _error = e);
      });
      final texture = await _engine.createPreview();
      await _engine.setPlan(jsonEncode(_plan!.json), keepPosition: false);
      if (mounted) setState(() => _texture = texture);
    } catch (e) {
      if (mounted) setState(() => _error = e is Exception ? e.toString() : '$e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _texture != null) unawaited(_engine.pause());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stateSub?.cancel();
    _errorSub?.cancel();
    unawaited(_engine.disposePreview());
    super.dispose();
  }

  Future<void> _export() async {
    final plan = _plan;
    if (plan == null || _exportProgress != null) return;
    await _engine.pause();
    final base = await getApplicationSupportDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final out = '${base.path}/exports/${widget.projectId}_$stamp.mp4';
    setState(() {
      _exportProgress = 0;
      _exported = null;
      _error = null;
    });
    try {
      final path = await _engine.exportPlan(
        jsonEncode(plan.json),
        out,
        onProgress: (p) {
          if (mounted) setState(() => _exportProgress = p);
        },
      );
      final thumbs = await _engine
          .thumbnails(path, outDir: '${base.path}/exports/thumbs/$stamp', count: 1, maxSize: 360)
          .catchError((_) => <String>[]);
      final project = await ref.read(localProjectsRepoProvider).project(widget.projectId);
      final row = await ref
          .read(localExportsRepoProvider)
          .add(
            projectId: widget.projectId,
            title: project?.title ?? 'Video',
            path: path,
            durationMs: (plan.durationS * 1000).round(),
            width: (plan.json['output']! as Map)['width']! as int,
            height: (plan.json['output']! as Map)['height']! as int,
            thumbnailPath: thumbs.isEmpty ? null : thumbs.first,
          );
      if (mounted) setState(() => _exported = row);
    } catch (e) {
      if (mounted) setState(() => _error = "Export failed. $e");
    } finally {
      if (mounted) setState(() => _exportProgress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final duration = _plan == null ? 0 : (_plan!.durationS * 1000).round();
    final position = _state.positionMs.clamp(0, duration == 0 ? 1 : duration);
    return Scaffold(
      appBar: AppBar(title: const Text('Preview')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(SfSpace.lg),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 520),
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(SfRadius.md),
                    child: ColoredBox(
                      color: Colors.black,
                      child:
                          _texture == null
                              ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
                              : GestureDetector(
                                onTap: () => _state.playing ? _engine.pause() : _engine.play(),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Texture(textureId: _texture!),
                                    if (!_state.playing)
                                      const Center(
                                        child: Icon(Icons.play_circle_fill_rounded, size: 72, color: Colors.white70),
                                      ),
                                  ],
                                ),
                              ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: SfSpace.sm),
            Row(
              children: [
                Text(formatClipDuration(position), style: t.bodySmall),
                Expanded(
                  child: Slider(
                    value: position.toDouble(),
                    max: (duration == 0 ? 1 : duration).toDouble(),
                    onChangeStart: (_) => _scrubbing = true,
                    onChanged: (v) {
                      setState(
                        () =>
                            _state = PreviewState(
                              positionMs: v.round(),
                              durationMs: duration,
                              playing: _state.playing,
                              ended: false,
                            ),
                      );
                      unawaited(_engine.seekTo(v.round()));
                    },
                    onChangeEnd: (_) => _scrubbing = false,
                  ),
                ),
                Text(formatClipDuration(duration), style: t.bodySmall),
              ],
            ),
            if (_error != null) ...[
              Text(_error!, style: t.bodyMedium?.copyWith(color: SfColors.danger)),
              const SizedBox(height: SfSpace.sm),
            ],
            if (_exported != null) ...[
              Text(
                'Exported \u00b7 ${formatClipDuration(_exported!.durationMs)} \u00b7 '
                '${(_exported!.sizeBytes / (1 << 20)).toStringAsFixed(1)} MB',
                style: t.bodyMedium?.copyWith(color: SfColors.success),
              ),
              const SizedBox(height: SfSpace.sm),
              ExportActions(export: _exported!),
              const SizedBox(height: SfSpace.md),
            ],
            if (_exportProgress != null) ...[
              LinearProgressIndicator(value: _exportProgress == 0 ? null : _exportProgress),
              const SizedBox(height: SfSpace.xs),
              Text('Exporting ${(100 * (_exportProgress ?? 0)).round()}%', style: t.bodySmall),
              const SizedBox(height: SfSpace.sm),
            ],
            PrimaryButton(
              label: 'Export video',
              icon: Icons.ios_share_rounded,
              onPressed: _plan == null || _exportProgress != null ? () {} : _export,
              busy: _exportProgress != null,
            ),
          ],
        ),
      ),
    );
  }
}
