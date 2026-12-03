import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// What the list needs to draw one clip. Both the new-project screen (unsaved clips) and the
/// project screen (clips from the database) map onto this.
class ClipItem {
  const ClipItem({
    required this.id,
    required this.name,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.rotation,
    required this.hasAudio,
    required this.isHdr,
    this.recordedAtMs,
    this.thumbnailPath,
    this.needsRepick = false,
    this.isImage = false,
  });

  final String id;
  final String name;
  final int durationMs;
  final int width;
  final int height;
  final int rotation;
  final bool hasAudio;
  final bool isHdr;
  final int? recordedAtMs;
  final String? thumbnailPath;
  final bool needsRepick;

  /// A photo: [durationMs] is how long it shows.
  final bool isImage;

  /// "1080x1920" as the viewer sees it (after rotation).
  String get displaySize => (rotation % 180 == 90) ? '${height}x$width' : '${width}x$height';
}

String formatClipDuration(int ms) {
  final s = (ms / 1000).round();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

String formatRecorded(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.day}/${d.month}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

/// On-screen times offered for a photo.
const photoDurationsMs = [2000, 3000, 5000, 8000];

/// Reorderable list of videos and photos: drag the handle to reorder, the X to remove.
class ClipList extends StatelessWidget {
  const ClipList({super.key, required this.clips, required this.onReorder, this.onRemove, this.onPhotoDuration});

  final List<ClipItem> clips;

  /// Called with the new order of clip ids.
  final void Function(List<String> orderedIds) onReorder;
  final void Function(String id)? onRemove;

  /// Called when the user picks another on-screen time for a photo. Null hides the choice.
  final void Function(String id, int durationMs)? onPhotoDuration;

  @override
  Widget build(BuildContext context) {
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: clips.length,
      onReorderItem: (from, to) {
        final ids = [for (final c in clips) c.id];
        ids.insert(to, ids.removeAt(from));
        onReorder(ids);
      },
      proxyDecorator: (child, _, _) => Material(color: Colors.transparent, child: child),
      itemBuilder:
          (context, i) => Padding(
            key: ValueKey(clips[i].id),
            padding: const EdgeInsets.only(bottom: SfSpace.sm),
            child: _ClipTile(
              index: i,
              clip: clips[i],
              onRemove: onRemove == null ? null : () => onRemove!(clips[i].id),
              onDuration:
                  onPhotoDuration == null || !clips[i].isImage ? null : (ms) => onPhotoDuration!(clips[i].id, ms),
            ),
          ),
    );
  }
}

class _ClipTile extends StatelessWidget {
  const _ClipTile({required this.index, required this.clip, this.onRemove, this.onDuration});

  final int index;
  final ClipItem clip;
  final VoidCallback? onRemove;
  final void Function(int ms)? onDuration;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final notes = <String>[
      if (!clip.hasAudio && !clip.isImage) 'No audio',
      if (clip.isHdr) 'HDR',
      if (clip.needsRepick) 'Pick again to keep editing',
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(SfSpace.sm),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: SfSpace.sm, vertical: SfSpace.md),
                child: Icon(Icons.drag_indicator_rounded, color: SfColors.textSecondary),
              ),
            ),
            _Thumb(path: clip.thumbnailPath, number: index + 1, isImage: clip.isImage),
            const SizedBox(width: SfSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(clip.name, style: t.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  if (clip.isImage && onDuration != null)
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final ms in photoDurationsMs)
                          ChoiceChip(
                            label: Text('${ms ~/ 1000} s'),
                            selected: clip.durationMs == ms,
                            visualDensity: VisualDensity.compact,
                            labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                            onSelected: (_) => onDuration!(ms),
                          ),
                      ],
                    )
                  else
                    Text(
                      '${clip.isImage ? 'Photo \u00b7 ${(clip.durationMs / 1000).toStringAsFixed(0)} s' : formatClipDuration(clip.durationMs)} \u00b7 ${clip.displaySize}'
                      '${clip.recordedAtMs == null ? '' : ' \u00b7 ${formatRecorded(clip.recordedAtMs!)}'}',
                      style: t.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (notes.isNotEmpty)
                    Text(notes.join(' \u00b7 '), style: t.bodySmall?.copyWith(color: SfColors.warning)),
                ],
              ),
            ),
            if (onRemove != null)
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close_rounded, color: SfColors.textSecondary),
                onPressed: onRemove,
              ),
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.path, required this.number, this.isImage = false});

  final String? path;
  final int number;
  final bool isImage;

  @override
  Widget build(BuildContext context) {
    final file = path == null ? null : File(path!);
    return ClipRRect(
      borderRadius: BorderRadius.circular(SfRadius.sm),
      child: SizedBox(
        width: 48,
        height: 72,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (file != null && file.existsSync())
              Image.file(file, fit: BoxFit.cover, cacheWidth: 144)
            else
              ColoredBox(
                color: SfColors.surfaceRaised,
                child: Icon(isImage ? Icons.image_outlined : Icons.movie_outlined, color: SfColors.textSecondary),
              ),
            Positioned(
              left: 4,
              top: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .65),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('$number', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
              ),
            ),
            if (isImage)
              const Positioned(right: 3, bottom: 3, child: Icon(Icons.photo_rounded, size: 14, color: Colors.white)),
          ],
        ),
      ),
    );
  }
}
