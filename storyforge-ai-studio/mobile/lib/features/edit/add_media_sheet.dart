import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/api_client.dart';
import 'edit_controller.dart';
import '../projects/clip_importer.dart';
import 'image_library.dart';
import 'media_importer.dart';
import 'user_media.dart';

String fmtTime(double s) {
  final m = s ~/ 60, sec = s - m * 60;
  return '$m:${sec.toStringAsFixed(1).padLeft(4, '0')}';
}

/// Search free pictures, or pick a video, photo or GIF from this phone, and add it to the edit at
/// the playhead. Returns the new item's id (the caller then opens its options), or null.
Future<String?> showAddMediaSheet(
  BuildContext context, {
  required String projectId,
  required EditorController ctl,
  required double Function() positionS,
  int initialTab = 0,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder:
      (_) => FractionallySizedBox(
        heightFactor: 0.88,
        child: AddMediaSheet(projectId: projectId, ctl: ctl, positionS: positionS, initialTab: initialTab),
      ),
);

class AddMediaSheet extends ConsumerStatefulWidget {
  const AddMediaSheet({
    super.key,
    required this.projectId,
    required this.ctl,
    required this.positionS,
    this.initialTab = 0,
  });

  final String projectId;
  final EditorController ctl;
  final double Function() positionS;
  final int initialTab;

  @override
  ConsumerState<AddMediaSheet> createState() => _AddMediaSheetState();
}

class _AddMediaSheetState extends ConsumerState<AddMediaSheet> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this, initialIndex: widget.initialTab);
  final _query = TextEditingController();
  List<ImageCandidate>? _results;
  String? _searched;
  bool _searching = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _tabs.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final found = await ref.read(imageBrowseProvider)(q);
      if (!mounted) return;
      setState(() {
        _results = found;
        _searched = q;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object {
      if (mounted) setState(() => _error = 'Search failed. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  String _newId() => 'um:${DateTime.now().microsecondsSinceEpoch}';

  /// Finishes an add: anchors the item at the playhead and closes with its id.
  void _finish(UserMedia Function(String id, String clipId, double clipStart) make) {
    final id = _newId();
    final added = widget.ctl.addMedia((clip, t) => make(id, clip, t), widget.positionS());
    if (added == null) {
      setState(() {
        _busy = false;
        _error = 'Add a video to the project first.';
      });
      return;
    }
    Navigator.pop(context, added);
  }

  Future<void> _addCandidate(ImageCandidate c) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final lib = ref.read(imageLibraryProvider(widget.projectId).notifier);
    await lib.download(c, retry: true);
    if (!mounted) return;
    final path = ref.read(imageLibraryProvider(widget.projectId)).files[c.id];
    if (path == null) {
      setState(() {
        _busy = false;
        _error = 'That picture could not be downloaded. Try another one.';
      });
      return;
    }
    _finish(
      (id, clip, t) => UserMedia(
        id: id,
        kind: MediaKind.image,
        path: path,
        clipId: clip,
        clipStart: t,
        duration: 3,
        srcW: c.width,
        srcH: c.height,
        title: c.title,
      ),
    );
  }

  Future<void> _pickFromPhone() async {
    if (_busy) return;
    final picked = await ref.read(mediaPickerProvider)();
    if (picked == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final dir = '${(await ref.read(projectsDirProvider)()).path}/${widget.projectId}/overlays';
      final m = await importDeviceMedia(ref.read(mediaEngineProvider), dir, picked);
      if (!mounted) return;
      _finish(
        (id, clip, t) => UserMedia(
          id: id,
          kind: m.kind,
          path: m.path,
          clipId: clip,
          clipStart: t,
          duration: m.kind == MediaKind.video ? m.durationS.clamp(0.5, 10).toDouble() : 3,
          srcW: m.width,
          srcH: m.height,
          title: m.title,
          // A tile for a video (it shows the speaker behind it); pictures start full screen.
          layout: m.kind == MediaKind.video ? 'card' : 'full',
          hasAudio: m.hasAudio,
          srcDuration: m.durationS,
        ),
      );
    } on MediaImportError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    // Keeps the picture library alive while downloads run.
    ref.watch(imageLibraryProvider(widget.projectId));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: Row(
            children: [
              Expanded(child: Text('Add to your video', style: t.titleLarge)),
              Text('at ${fmtTime(widget.positionS())}', key: const Key('add-at'), style: t.bodyMedium),
            ],
          ),
        ),
        TabBar(controller: _tabs, tabs: const [Tab(text: 'Search pictures'), Tab(text: 'From this phone')]),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(SfSpace.md),
            child: Text(_error!, key: const Key('add-error'), style: t.bodyMedium?.copyWith(color: SfColors.danger)),
          ),
        if (_busy) const LinearProgressIndicator(),
        Expanded(child: TabBarView(controller: _tabs, children: [_searchTab(context), _phoneTab(context)])),
      ],
    );
  }

  Widget _searchTab(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.md, SfSpace.lg, SfSpace.sm),
          child: TextField(
            key: const Key('media-query'),
            controller: _query,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: 'Search free pictures, like "tea" or "city at night"',
              suffixIcon: IconButton(
                key: const Key('media-search'),
                icon: const Icon(Icons.search_rounded),
                onPressed: _searching ? null : _search,
              ),
            ),
          ),
        ),
        Expanded(
          child:
              _searching
                  ? const Center(child: CircularProgressIndicator())
                  : _results == null
                  ? Center(child: Text('Free pictures, no credit needed.', style: t.bodyMedium))
                  : _results!.isEmpty
                  ? Center(
                    child: Text('No free pictures found for "$_searched". Try other words.', style: t.bodyMedium),
                  )
                  : GridView.builder(
                    padding: const EdgeInsets.all(SfSpace.md),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: SfSpace.sm,
                      crossAxisSpacing: SfSpace.sm,
                    ),
                    itemCount: _results!.length,
                    itemBuilder: (context, i) {
                      final c = _results![i];
                      return InkWell(
                        key: Key('result-${c.id}'),
                        borderRadius: BorderRadius.circular(SfRadius.md),
                        onTap: _busy ? null : () => _addCandidate(c),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(SfRadius.md),
                          child: Image.network(
                            c.thumbnailUrl,
                            fit: BoxFit.cover,
                            cacheWidth: 300,
                            errorBuilder:
                                (_, _, _) => const ColoredBox(
                                  color: SfColors.surfaceRaised,
                                  child: Icon(Icons.broken_image_outlined),
                                ),
                          ),
                        ),
                      );
                    },
                  ),
        ),
        const Padding(
          padding: EdgeInsets.all(SfSpace.sm),
          child: Text('Tap a picture to add it at the time shown above.', style: TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  Widget _phoneTab(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(SfSpace.lg),
      children: [
        Text('Add a video, a photo or a GIF from this phone.', style: t.bodyMedium),
        const SizedBox(height: SfSpace.md),
        FilledButton.icon(
          key: const Key('pick-from-phone'),
          onPressed: _busy ? null : _pickFromPhone,
          icon: const Icon(Icons.perm_media_outlined),
          label: const Text('Choose a file'),
        ),
        const SizedBox(height: SfSpace.lg),
        Text(
          'Videos can be cropped, shown full screen or as a tile, resized by pinching, and muted or turned up or down. '
          'Photos and GIFs can be shown full screen or as a card.',
          style: t.bodySmall,
        ),
      ],
    );
  }
}
