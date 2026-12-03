import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../projects/clip_importer.dart';
import 'add_media_sheet.dart' show fmtTime, showAddMediaSheet;
import 'edit_controller.dart';
import 'user_media.dart';
import 'video_crop_screen.dart';

/// Opens the options of one added item: when it appears, for how long, full screen or tile, and for
/// videos the crop and the sound. [onSeek] moves the preview to the item.
Future<void> showMediaOptions(
  BuildContext context, {
  required String projectId,
  required String mediaId,
  void Function(double outputSeconds)? onSeek,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => MediaOptionsSheet(projectId: projectId, mediaId: mediaId, onSeek: onSeek),
);

class MediaOptionsSheet extends ConsumerWidget {
  const MediaOptionsSheet({super.key, required this.projectId, required this.mediaId, this.onSeek});

  final String projectId;
  final String mediaId;
  final void Function(double outputSeconds)? onSeek;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(editorProvider(projectId));
    final ctl = ref.read(editorProvider(projectId).notifier);
    final m = st.settings.userMedia.where((x) => x.id == mediaId).firstOrNull;
    if (m == null) return const SizedBox(height: 120, child: Center(child: Text('This item was removed.')));
    final t = Theme.of(context).textTheme;
    final total = st.outputSeconds <= 0 ? 1.0 : st.outputSeconds;
    final start = (ctl.outputStartOf(m) ?? 0).clamp(0.0, total).toDouble();
    final maxLen = m.isVideo ? (m.srcDuration > 0.5 ? m.srcDuration : 1.0) : 20.0;
    final length = m.duration.clamp(0.5, maxLen).toDouble();

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(SfSpace.lg, 0, SfSpace.lg, SfSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(switch (m.kind) {
                  MediaKind.video => Icons.videocam_outlined,
                  MediaKind.gif => Icons.gif_box_outlined,
                  MediaKind.image => Icons.image_outlined,
                }, color: SfColors.accent),
                const SizedBox(width: SfSpace.sm),
                Expanded(
                  child: Text(
                    m.title.isEmpty ? m.kind.name : m.title,
                    style: t.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  key: const Key('media-delete'),
                  tooltip: 'Remove',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () {
                    ctl.removeMedia(m.id);
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
            _SliderRow(
              label: 'Appears at',
              value: fmtTime(start),
              child: Slider(
                key: const Key('media-start'),
                value: start,
                max: total,
                onChanged: (v) => ctl.moveMediaTo(m.id, v),
                onChangeEnd: (v) => onSeek?.call(v),
              ),
            ),
            _SliderRow(
              label: 'Shown for',
              value: '${length.toStringAsFixed(1)} s',
              child: Slider(
                key: const Key('media-length'),
                value: length,
                min: 0.5,
                max: maxLen < 0.51 ? 0.51 : maxLen,
                onChanged:
                    (v) => ctl.updateMedia(m.id, (x) => x.copyWith(duration: v), coalesce: 'media-length:${m.id}'),
              ),
            ),
            const SizedBox(height: SfSpace.xs),
            SegmentedButton<String>(
              key: const Key('media-layout'),
              segments: [
                const ButtonSegment(value: 'full', label: Text('Full screen'), icon: Icon(Icons.fullscreen_rounded)),
                ButtonSegment(
                  value: 'card',
                  label: Text(m.isVideo ? 'Tile' : 'Card'),
                  icon: const Icon(Icons.crop_portrait_rounded),
                ),
              ],
              selected: {m.layout},
              onSelectionChanged: (v) => ctl.updateMedia(m.id, (x) => x.copyWith(layout: v.first).resetPlace()),
            ),
            if (m.moved)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('media-reset'),
                  onPressed: () => ctl.updateMedia(m.id, (x) => x.resetPlace()),
                  icon: const Icon(Icons.center_focus_strong_outlined, size: 18),
                  label: const Text('Reset position and size'),
                ),
              ),
            if (m.isVideo) ...[
              const Divider(height: SfSpace.xl),
              ListTile(
                key: const Key('media-crop'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.crop_rounded),
                title: const Text('Crop'),
                subtitle: Text(m.crop == null ? 'Showing the whole picture' : 'Cropped'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  final dir =
                      '${(await ref.read(projectsDirProvider)()).path}/$projectId/overlays/thumbs/${m.id.replaceAll(':', '_')}';
                  if (!context.mounted) return;
                  final r = await showVideoCrop(context, m, dir);
                  if (r.changed) ctl.updateMedia(m.id, (x) => x.copyWith(crop: r.crop).resetPlace());
                },
              ),
              if (m.hasAudio) ...[
                SwitchListTile(
                  key: const Key('media-sound'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Play the video\u2019s sound'),
                  value: !m.muted,
                  onChanged: (v) => ctl.updateMedia(m.id, (x) => x.copyWith(muted: !v)),
                ),
                _SliderRow(
                  label: 'Volume',
                  value: '${(m.volume * 100).round()}%',
                  child: Slider(
                    key: const Key('media-volume'),
                    value: m.volume.clamp(0.0, 1.0).toDouble(),
                    onChanged:
                        m.muted
                            ? null
                            : (v) =>
                                ctl.updateMedia(m.id, (x) => x.copyWith(volume: v), coalesce: 'media-volume:${m.id}'),
                  ),
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.only(top: SfSpace.sm),
                  child: Text('This video has no sound.', style: t.bodySmall),
                ),
            ],
            const SizedBox(height: SfSpace.sm),
            Text('To move it, close this and drag it on the video; pinch to resize.', style: t.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({required this.label, required this.value, required this.child});

  final String label;
  final String value;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: SfSpace.sm),
          child: Row(children: [Expanded(child: Text(label, style: t.bodyMedium)), Text(value, style: t.bodyLarge)]),
        ),
        child,
      ],
    );
  }
}

/// "Search and add images" plus the items already added (tap one to change it).
class AddedMediaSection extends ConsumerWidget {
  const AddedMediaSection({super.key, required this.projectId, required this.positionS, this.onSeek});

  final String projectId;
  final double Function() positionS;
  final void Function(double outputSeconds)? onSeek;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(editorProvider(projectId));
    final ctl = ref.read(editorProvider(projectId).notifier);
    final t = Theme.of(context).textTheme;
    Future<void> add() async {
      final id = await showAddMediaSheet(context, projectId: projectId, ctl: ctl, positionS: positionS);
      if (id != null && context.mounted) {
        final m = ref.read(editorProvider(projectId)).settings.userMedia.where((x) => x.id == id).firstOrNull;
        final at = m == null ? null : ctl.outputStartOf(m);
        if (at != null) onSeek?.call(at);
        await showMediaOptions(context, projectId: projectId, mediaId: id, onSeek: onSeek);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: FilledButton.icon(
            key: const Key('search-and-add'),
            onPressed: st.plan == null ? null : add,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Search and add images'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.xs, SfSpace.lg, SfSpace.sm),
          child: Text(
            'Search free pictures or choose videos, photos and GIFs from this phone. They are added where the video is paused.',
            style: t.bodySmall,
          ),
        ),
        for (final m in st.settings.userMedia)
          ListTile(
            key: Key('added-${m.id}'),
            dense: true,
            leading: Icon(switch (m.kind) {
              MediaKind.video => Icons.videocam_outlined,
              MediaKind.gif => Icons.gif_box_outlined,
              MediaKind.image => Icons.image_outlined,
            }),
            title: Text(m.title.isEmpty ? m.kind.name : m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${ctl.outputStartOf(m) == null ? 'Cut out' : fmtTime(ctl.outputStartOf(m)!)} \u00b7 ${m.duration.toStringAsFixed(1)} s \u00b7 ${m.layout == 'full' ? 'Full screen' : (m.isVideo ? 'Tile' : 'Card')}',
            ),
            trailing: const Icon(Icons.tune_rounded, size: 20),
            onTap: () {
              final at = ctl.outputStartOf(m);
              if (at != null) onSeek?.call(at);
              showMediaOptions(context, projectId: projectId, mediaId: m.id, onSeek: onSeek);
            },
          ),
        if (st.settings.userMedia.isNotEmpty) const Divider(),
      ],
    );
  }
}
