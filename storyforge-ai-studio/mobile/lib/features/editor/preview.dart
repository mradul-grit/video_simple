import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../shared/widgets.dart';
import 'caption_layout.dart';
import 'edit_decisions.dart';
import 'edit_plan.dart';
import 'editor_doc.dart';

// Canvas geometry and caption layout come from caption_layout.dart (shared with the export).

/// Portrait preview of the *result*: the 1080x1920 canvas with the source letterboxed the
/// way the renderer pads it, accepted cuts skipped during playback, and the caption that
/// is on screen at the playhead drawn in its chosen position and size.
class EditorPreview extends ConsumerStatefulWidget {
  const EditorPreview({
    super.key,
    required this.projectId,
    required this.media,
    required this.height,
    required this.decisions,
    required this.position,
  });

  /// Playhead in source seconds, owned by the editor and shared with the timeline.
  final ValueNotifier<double> position;

  final String projectId;
  final MediaAsset media;
  final double height;

  /// The same decisions the export uses: skipped ranges, captions and their style.
  final EditDecisions decisions;

  List<TimeRange> get skip => decisions.removed;
  CaptionStyle get style => decisions.style;

  @override
  ConsumerState<EditorPreview> createState() => EditorPreviewState();
}

class EditorPreviewState extends ConsumerState<EditorPreview> {
  VideoPlayerController? _c;
  Object? _error;
  bool _playing = false;

  ValueNotifier<double> get position => widget.position;

  double get _duration => widget.media.durationSeconds ?? 0;

  @override
  void initState() {
    super.initState();
    if (ref.read(videoPreviewEnabledProvider)) _load();
  }

  Future<void> _load() async {
    try {
      final url = await ref.read(apiProvider).mediaPreviewUrl(widget.projectId, widget.media.id);
      final c = VideoPlayerController.networkUrl(url);
      await c.initialize();
      if (!mounted) return c.dispose();
      c.addListener(() => _onTick(c));
      setState(() => _c = c);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _onTick(VideoPlayerController c) {
    final v = c.value;
    final s = v.position.inMilliseconds / 1000;
    if (v.isPlaying) {
      // Play the result: jump over any accepted cut the playhead enters.
      for (final r in widget.skip) {
        if (s >= r.start && s < r.end - 0.03) {
          if (r.end >= _duration - 0.05) {
            c.pause();
            c.seekTo(Duration.zero);
          } else {
            c.seekTo(Duration(milliseconds: (r.end * 1000).round()));
          }
          break;
        }
      }
    }
    position.value = s;
    if (v.isPlaying != _playing && mounted) setState(() => _playing = v.isPlaying);
  }

  /// Move the playhead without starting playback.
  void seek(double seconds) {
    final s = seconds.clamp(0, _duration).toDouble();
    position.value = s;
    _c?.seekTo(Duration(milliseconds: (s * 1000).round()));
  }

  void togglePlay() {
    final c = _c;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      if (position.value >= _duration - 0.05) c.seekTo(Duration.zero);
      c.play();
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.height;
    final w = h * canvasWidth / canvasHeight;
    final c = _c;
    final ready = c != null && c.value.isInitialized;
    final vw = (widget.media.width ?? 9).toDouble();
    final vh = (widget.media.height ?? 16).toDouble();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: togglePlay,
          child: Semantics(
            label: 'Video preview, ${_playing ? 'playing' : 'paused'}. Tap to ${_playing ? 'pause' : 'play'}.',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(SfRadius.sm),
              child: SizedBox(
                width: w,
                height: h,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Colors.black),
                    if (ready)
                      FittedBox(
                        fit: BoxFit.contain,
                        child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
                      )
                    else
                      Center(
                        child: AspectRatio(
                          aspectRatio: vw / vh,
                          child: ColoredBox(
                            color: SfColors.surfaceRaised,
                            child: Center(
                              child:
                                  _error != null
                                      ? const Padding(
                                        padding: EdgeInsets.all(SfSpace.sm),
                                        child: Text('Preview unavailable', textAlign: TextAlign.center),
                                      )
                                      : ref.read(videoPreviewEnabledProvider)
                                      ? const CircularProgressIndicator(strokeWidth: 2)
                                      : const Icon(Icons.movie_outlined, color: SfColors.textSecondary),
                            ),
                          ),
                        ),
                      ),
                    ValueListenableBuilder<double>(
                      valueListenable: position,
                      builder:
                          (context, s, _) => _CaptionOverlay(
                            caption: _activeCaption(s),
                            style: widget.style,
                            frameWidth: w,
                            frameHeight: h,
                          ),
                    ),
                    if (ready && !_playing)
                      const Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                          child: Padding(
                            padding: EdgeInsets.all(SfSpace.sm),
                            child: Icon(Icons.play_arrow_rounded, size: 36),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: SfSpace.xs),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: _playing ? 'Pause' : 'Play',
              onPressed: ready ? togglePlay : null,
              icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
            ValueListenableBuilder<double>(
              valueListenable: position,
              builder:
                  (context, s, _) => Text(
                    '${formatDuration(s)} / ${formatDuration(_duration)}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
            ),
          ],
        ),
      ],
    );
  }

  /// The caption on screen at source time [s], by the renderer's own rules.
  CaptionItem? _activeCaption(double s) => widget.decisions.captionAt(s);
}

class _CaptionOverlay extends StatelessWidget {
  const _CaptionOverlay({
    required this.caption,
    required this.style,
    required this.frameWidth,
    required this.frameHeight,
  });

  final CaptionItem? caption;
  final CaptionStyle style;
  final double frameWidth;
  final double frameHeight;

  @override
  Widget build(BuildContext context) {
    final c = caption;
    if (c == null) return const SizedBox.shrink();
    final k = frameWidth / canvasWidth; // canvas px -> screen px
    final lines = c.lines ?? layoutCaption(c.text, scale: style.size.scale);
    if (lines.isEmpty) return const SizedBox.shrink();
    // Same geometry as the renderer's drawtext: per-line top, size, box padding and outline.
    final geo = captionGeometry(scale: style.size.scale, positionY: style.position.y, lines: lines.length);
    final fontSize = geo.size * k;
    TextStyle text(Paint? stroke) => TextStyle(
      fontFamily: captionFontFamily,
      fontSize: fontSize,
      height: 1,
      foreground: stroke,
      color: stroke == null ? Colors.white : null,
    );
    return Stack(
      key: const Key('preview-caption'),
      fit: StackFit.expand,
      children: [
        for (var j = 0; j < lines.length; j++)
          Positioned(
            left: 0,
            right: 0,
            top: (geo.lineTop(j) - boxBorderW) * k,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45)),
                child: Padding(
                  padding: EdgeInsets.all(boxBorderW * k),
                  child: Stack(
                    children: [
                      // Outline (drawtext borderw=3, black at 80 %), then the white fill on top.
                      Text(
                        lines[j],
                        maxLines: 1,
                        softWrap: false,
                        style: text(
                          Paint()
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = 2 * borderW * k
                            ..color = Colors.black.withValues(alpha: 0.8),
                        ),
                      ),
                      Text(lines[j], maxLines: 1, softWrap: false, style: text(null)),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
