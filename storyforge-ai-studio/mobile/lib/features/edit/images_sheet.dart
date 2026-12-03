import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import 'edit_controller.dart';
import 'edit_settings.dart';
import 'image_library.dart';
import 'media_options_sheet.dart';
import 'suggestions.dart';

/// Pictures for the moments the AI picked: three free pictures or your own photo per moment,
/// full screen or as a card, each moment on or off.
class ImagesSheet extends ConsumerStatefulWidget {
  const ImagesSheet({
    super.key,
    required this.st,
    required this.ctl,
    required this.scroll,
    required this.onSeek,
    required this.projectId,
    this.positionS = _zero,
    this.onSeekTime,
  });

  static double _zero() => 0;

  /// The playhead (output seconds): added media appears there.
  final double Function() positionS;
  final void Function(double outputSeconds)? onSeekTime;
  final EditorState st;
  final EditorController ctl;
  final ScrollController scroll;
  final void Function(EditItem) onSeek;
  final String projectId;

  @override
  ConsumerState<ImagesSheet> createState() => _ImagesSheetState();
}

class _ImagesSheetState extends ConsumerState<ImagesSheet> {
  List<EditItem> get _moments => widget.st.ofKind('image').toList()..sort((a, b) => a.start.compareTo(b.start));

  @override
  void initState() {
    super.initState();
    // Show the choices even before pictures are switched on.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(imageLibraryProvider(widget.projectId).notifier).ensureCandidates(_moments));
    });
  }

  void _setPick(EditItem m, ImagePick pick) {
    widget.ctl.update((s) {
      final overrides = {...s.overrides}..remove(m.id); // choosing a picture means: show it
      return s.copyWith(images: true, imagePicks: {...s.imagePicks, m.id: pick}, overrides: overrides);
    });
    widget.onSeek(m);
  }

  Future<void> _ownPhoto(EditItem m) async {
    final lib = ref.read(imageLibraryProvider(widget.projectId).notifier);
    final layout = widget.st.settings.imagePicks[m.id]?.layout ?? ImageLayout.full;
    try {
      final path = await lib.importOwnPhoto();
      if (path != null && mounted) _setPick(m, ImagePick(ownPath: path, layout: layout));
    } on Object catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not use that photo: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.st;
    final s = st.settings;
    final lib = ref.watch(imageLibraryProvider(widget.projectId));
    final libCtl = ref.read(imageLibraryProvider(widget.projectId).notifier);
    final moments = _moments;
    final t = Theme.of(context).textTheme;
    return ListView(
      controller: widget.scroll,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SfSpace.lg, 0, SfSpace.md, SfSpace.sm),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Images', style: t.titleLarge),
                    const SizedBox(height: 2),
                    Text(
                      '${moments.length} ${moments.length == 1 ? 'moment' : 'moments'} where a picture helps. '
                      'Free pictures, no credit needed. Pause on one, then drag it on the video to move, pinch to resize.',
                      style: t.bodyMedium,
                    ),
                  ],
                ),
              ),
              Switch(
                key: const Key('images-switch'),
                value: s.images,
                onChanged: (v) => widget.ctl.update((s) => s.copyWith(images: v)),
              ),
            ],
          ),
        ),
        AddedMediaSection(projectId: widget.projectId, positionS: widget.positionS, onSeek: widget.onSeekTime),
        if (moments.isEmpty)
          Padding(
            padding: const EdgeInsets.all(SfSpace.lg),
            child: Text(
              st.analysed
                  ? 'The AI found no moment that needs a picture. Add your own above.'
                  : 'Picture suggestions appear when the analysis is done.',
              style: t.bodyMedium,
            ),
          ),
        for (final m in moments)
          _MomentCard(
            moment: m,
            on: st.isOn(m),
            enabled: s.images,
            pick: s.imagePicks[m.id],
            images: lib.moments[m.id],
            lib: lib,
            failed: libCtl.downloadFailed,
            onSeek: () => widget.onSeek(m),
            onToggle: () => widget.ctl.toggleItem(m),
            onPick:
                (c) =>
                    _setPick(m, ImagePick(candidateId: c.id, layout: s.imagePicks[m.id]?.layout ?? ImageLayout.full)),
            onOwn: () => _ownPhoto(m),
            onLayout: (l) => _setPick(m, (s.imagePicks[m.id] ?? const ImagePick()).copyWith(layout: l)),
            onRetrySearch: () => unawaited(libCtl.ensureCandidates([m], retry: true)),
            onRetryDownload: (c) => unawaited(libCtl.download(c, retry: true)),
            onResetPlace:
                () => widget.ctl.update(
                  (s) => s.copyWith(imagePicks: {...s.imagePicks, m.id: s.imagePicks[m.id]!.resetPlacement()}),
                ),
          ),
        const SizedBox(height: SfSpace.lg),
      ],
    );
  }
}

class _MomentCard extends StatelessWidget {
  const _MomentCard({
    required this.moment,
    required this.on,
    required this.enabled,
    required this.pick,
    required this.images,
    required this.lib,
    required this.failed,
    required this.onSeek,
    required this.onToggle,
    required this.onPick,
    required this.onOwn,
    required this.onLayout,
    required this.onRetrySearch,
    required this.onRetryDownload,
    required this.onResetPlace,
  });

  final EditItem moment;
  final bool on;
  final bool enabled;
  final ImagePick? pick;
  final MomentImages? images;
  final ImageLibraryState lib;
  final bool Function(String candidateId) failed;
  final VoidCallback onSeek;
  final VoidCallback onToggle;
  final void Function(ImageCandidate) onPick;
  final VoidCallback onOwn;
  final void Function(ImageLayout) onLayout;
  final VoidCallback onRetrySearch;
  final void Function(ImageCandidate) onRetryDownload;
  final VoidCallback onResetPlace;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final why = (moment.payload['why'] as String? ?? '').trim();
    final candidates = images?.candidates ?? const <ImageCandidate>[];
    final chosen = pick?.ownPath != null ? null : lib.candidateFor(moment.id, pick);
    final layout = pick?.layout ?? ImageLayout.full;
    final m = moment.start ~/ 60, sec = (moment.start % 60).floor();
    return Padding(
      padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.sm, SfSpace.md, SfSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TextButton(
                onPressed: onSeek,
                style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(44, 32)),
                child: Text('$m:${sec.toString().padLeft(2, '0')}'),
              ),
              const SizedBox(width: SfSpace.xs),
              Expanded(
                child: Text(
                  why.isEmpty ? moment.label : why,
                  style: t.bodyMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Switch(value: on, onChanged: enabled ? (_) => onToggle() : null),
            ],
          ),
          const SizedBox(height: SfSpace.xs),
          SizedBox(
            height: 104,
            child: Row(
              children: [
                if (images == null || images!.loading)
                  for (var i = 0; i < 3; i++)
                    const _Tile(
                      child: Center(
                        child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      ),
                    )
                else
                  for (final c in candidates)
                    _Tile(
                      key: Key('candidate-${c.id}'),
                      selected: c.id == chosen?.id,
                      onTap: () => failed(c.id) && c.id == chosen?.id ? onRetryDownload(c) : onPick(c),
                      busy: c.id == chosen?.id && lib.downloading.contains(c.id),
                      problem: failed(c.id) ? 'Tap to retry' : null,
                      child:
                          lib.files[c.id] != null
                              ? Image.file(
                                File(lib.files[c.id]!),
                                fit: BoxFit.cover,
                                cacheWidth: 320,
                                errorBuilder: _broken,
                              )
                              : Image.network(
                                c.thumbnailUrl,
                                fit: BoxFit.cover,
                                cacheWidth: 320,
                                errorBuilder: _broken,
                              ),
                    ),
                if (images?.error != null && candidates.isEmpty)
                  Expanded(
                    flex: 3,
                    child: InkWell(
                      onTap: onRetrySearch,
                      child: Padding(
                        padding: const EdgeInsets.only(right: SfSpace.sm),
                        child: Center(child: Text('${images!.error}\nTap to search again.', style: t.bodySmall)),
                      ),
                    ),
                  ),
                _Tile(
                  key: Key('own-${moment.id}'),
                  selected: pick?.ownPath != null,
                  onTap: onOwn,
                  child:
                      pick?.ownPath != null
                          ? Image.file(File(pick!.ownPath!), fit: BoxFit.cover, cacheWidth: 320, errorBuilder: _broken)
                          : const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.add_photo_alternate_outlined, color: SfColors.textSecondary),
                              SizedBox(height: 4),
                              Text('Your photo', style: TextStyle(fontSize: 11, color: SfColors.textSecondary)),
                            ],
                          ),
                ),
              ],
            ),
          ),
          const SizedBox(height: SfSpace.sm),
          SegmentedButton<ImageLayout>(
            segments: const [
              ButtonSegment(value: ImageLayout.full, label: Text('Full screen'), icon: Icon(Icons.fullscreen_rounded)),
              ButtonSegment(value: ImageLayout.card, label: Text('Card'), icon: Icon(Icons.crop_portrait_rounded)),
            ],
            selected: {layout},
            onSelectionChanged: (v) => onLayout(v.first),
          ),
          if (pick?.moved ?? false)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: onResetPlace,
                icon: const Icon(Icons.center_focus_strong_outlined, size: 18),
                label: const Text('Reset position and size'),
              ),
            ),
          const Divider(height: SfSpace.lg),
        ],
      ),
    );
  }

  static Widget _broken(BuildContext context, Object error, StackTrace? stack) => const ColoredBox(
    color: SfColors.surfaceRaised,
    child: Center(child: Icon(Icons.broken_image_outlined, size: 20)),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.child, this.selected = false, this.onTap, this.busy = false, this.problem});

  final Widget child;
  final bool selected;
  final VoidCallback? onTap;
  final bool busy;
  final String? problem;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: const EdgeInsets.only(right: SfSpace.sm),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: SfColors.surfaceRaised,
            borderRadius: BorderRadius.circular(SfRadius.md),
            border: Border.all(color: selected ? SfColors.accent : SfColors.outline, width: selected ? 2.5 : 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(SfRadius.md - 2),
            child: Stack(
              fit: StackFit.expand,
              children: [
                child,
                if (busy)
                  const ColoredBox(
                    color: Colors.black38,
                    child: Center(
                      child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    ),
                  ),
                if (problem != null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      width: double.infinity,
                      color: Colors.black54,
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        problem!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 10, color: Colors.white),
                      ),
                    ),
                  ),
                if (selected)
                  const Positioned(
                    top: 4,
                    right: 4,
                    child: Icon(Icons.check_circle_rounded, size: 18, color: SfColors.accent),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
