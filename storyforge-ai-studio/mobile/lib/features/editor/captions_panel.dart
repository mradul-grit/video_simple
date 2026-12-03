import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/models.dart';
import '../../shared/widgets.dart';
import 'edit_plan.dart';
import 'editor_doc.dart';

/// Caption style controls plus one card per editorial caption: wording, whether it is
/// burned into the export, and the transcript lines it is grounded in.
class CaptionsPanel extends StatelessWidget {
  const CaptionsPanel({
    super.key,
    required this.captions,
    required this.edits,
    required this.segments,
    required this.style,
    required this.onStyle,
    required this.onShow,
    required this.onEdit,
    required this.onSeek,
  });

  final List<EditorialCaption> captions;
  final Map<String, CaptionEdit> edits;
  final List<TranscriptSegment> segments;
  final CaptionStyle style;
  final ValueChanged<CaptionStyle> onStyle;
  final void Function(EditorialCaption, bool) onShow;
  final void Function(EditorialCaption, String) onEdit;
  final ValueChanged<double> onSeek;

  @override
  Widget build(BuildContext context) {
    if (captions.isEmpty) {
      return const ScrollableFill(
        child: MessageView(
          icon: Icons.short_text_rounded,
          title: 'No captions',
          message: 'No key-point captions were suggested for this video.',
        ),
      );
    }
    final t = Theme.of(context).textTheme;
    final byId = {for (final s in segments) s.id: s};
    return ListView(
      padding: const EdgeInsets.all(SfSpace.md),
      children: [
        _StyleControls(style: style, onStyle: onStyle),
        const SizedBox(height: SfSpace.md),
        for (final c in captions) ...[
          _CaptionCard(
            caption: c,
            edit: edits[c.id] ?? CaptionEdit(text: c.text, shown: false),
            sources: [for (final id in c.segmentIds) byId[id]].whereType<TranscriptSegment>().toList(),
            onShow: (v) => onShow(c, v),
            onEdit: () async {
              final text = await editCaptionDialog(
                context,
                current: edits[c.id]?.text ?? c.text,
                original: c.originalText,
              );
              if (text != null) onEdit(c, text);
            },
            onSeek: () => onSeek(c.start),
          ),
          const SizedBox(height: SfSpace.sm),
        ],
        Text('Shown captions are burned into the export inside the safe zone.', style: t.bodyMedium),
      ],
    );
  }
}

class _StyleControls extends StatelessWidget {
  const _StyleControls({required this.style, required this.onStyle});
  final CaptionStyle style;
  final ValueChanged<CaptionStyle> onStyle;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget row(String label, Widget control) => Padding(
      padding: const EdgeInsets.only(bottom: SfSpace.sm),
      child: Row(children: [SizedBox(width: 72, child: Text(label, style: t.titleMedium)), Expanded(child: control)]),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row(
          'Position',
          SegmentedButton<CaptionPosition>(
            showSelectedIcon: false,
            segments: [for (final p in CaptionPosition.values) ButtonSegment(value: p, label: Text(p.label))],
            selected: {style.position},
            onSelectionChanged: (s) => onStyle(style.copyWith(position: s.single)),
          ),
        ),
        row(
          'Size',
          SegmentedButton<CaptionSize>(
            showSelectedIcon: false,
            segments: [
              for (final s in CaptionSize.values)
                ButtonSegment(value: s, label: Text(s.label), tooltip: 'Caption size ${s.label}'),
            ],
            selected: {style.size},
            onSelectionChanged: (s) => onStyle(style.copyWith(size: s.single)),
          ),
        ),
      ],
    );
  }
}

class _CaptionCard extends StatelessWidget {
  const _CaptionCard({
    required this.caption,
    required this.edit,
    required this.sources,
    required this.onShow,
    required this.onEdit,
    required this.onSeek,
  });

  final EditorialCaption caption;
  final CaptionEdit edit;
  final List<TranscriptSegment> sources;
  final ValueChanged<bool> onShow;
  final VoidCallback onEdit;
  final VoidCallback onSeek;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final edited = edit.text != caption.originalText;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SfSpace.md, SfSpace.sm, SfSpace.sm, SfSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TextButton(
                  key: Key('caption-seek-${caption.id}'),
                  onPressed: onSeek,
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(56, 40)),
                  child: Text(
                    '${formatDuration(caption.start)}\u2013${formatDuration(caption.end)}',
                    style: t.labelSmall?.copyWith(color: SfColors.accent),
                  ),
                ),
                const Spacer(),
                if (caption.lowConfidence) const StatusPill('Needs review', tone: PillTone.warning),
                if (edited) ...[const SizedBox(width: SfSpace.xs), const StatusPill('Edited')],
                IconButton(tooltip: 'Edit caption', onPressed: onEdit, icon: const Icon(Icons.edit_outlined)),
              ],
            ),
            Text(edit.text, style: t.titleMedium),
            const SizedBox(height: SfSpace.xs),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Show in video'),
              subtitle:
                  caption.isGrounded
                      ? null
                      : Text('Not linked to the transcript', style: t.bodyMedium?.copyWith(color: SfColors.warning)),
              value: edit.shown,
              onChanged: caption.isGrounded ? onShow : null,
            ),
            if (sources.isNotEmpty) ...[
              Text('From the transcript', style: t.labelSmall?.copyWith(color: SfColors.textSecondary)),
              for (final s in sources) Text('${formatDuration(s.start)}  \u201c${s.text}\u201d', style: t.bodyMedium),
            ],
          ],
        ),
      ),
    );
  }
}

/// Returns the new caption text, or null when cancelled. Whitespace is collapsed the same
/// way the server does, so what you see is what is saved.
Future<String?> editCaptionDialog(BuildContext context, {required String current, required String original}) =>
    showDialog<String>(context: context, builder: (_) => _EditCaptionDialog(current: current, original: original));

/// Owns its TextEditingController so it is disposed only after the dialog's exit animation.
class _EditCaptionDialog extends StatefulWidget {
  const _EditCaptionDialog({required this.current, required this.original});
  final String current;
  final String original;

  @override
  State<_EditCaptionDialog> createState() => _EditCaptionDialogState();
}

class _EditCaptionDialogState extends State<_EditCaptionDialog> {
  late final _controller = TextEditingController(text: widget.current);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final text = _controller.text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
    if (text.isEmpty) {
      setState(() => _error = "A caption can't be empty");
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit caption'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('caption-text-field'),
            controller: _controller,
            autofocus: true,
            maxLength: maxCaptionChars,
            maxLines: 3,
            minLines: 1,
            decoration: InputDecoration(errorText: _error),
            onChanged: (_) => setState(() => _error = null),
          ),
          if (widget.current != widget.original || _controller.text != widget.original)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _controller.text = widget.original),
                child: const Text('Use the suggestion'),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
