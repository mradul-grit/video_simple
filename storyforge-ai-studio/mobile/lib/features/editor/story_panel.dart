import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/models.dart';
import '../../shared/widgets.dart';

/// Story analysis in progress, or failed with the server's reason and a retry when allowed.
/// The transcript, pauses and filler cuts are already usable either way.
class _StoryState extends StatelessWidget {
  const _StoryState({required this.status, required this.onRetry, required this.hasOlderResults});

  final StoryStatus status;
  final ValueChanged<StoryStatus>? onRetry;
  final bool hasOlderResults;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final working = status.isWorking;
    return ListView(
      key: const Key('story-state'),
      padding: const EdgeInsets.all(SfSpace.md),
      children: [
        Row(
          children: [
            if (working)
              const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
            else
              const Icon(Icons.error_outline_rounded, color: SfColors.warning),
            const SizedBox(width: SfSpace.sm),
            Expanded(
              child: Text(
                working ? 'Finding the hook, key points and captions\u2026' : 'Story analysis didn\u2019t finish',
                style: t.titleMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: SfSpace.sm),
        Text(
          working
              ? 'This can take a few minutes. Your transcript, pauses and filler cuts are ready to edit now.'
              : '${status.message ?? 'Something went wrong.'} Your transcript, pauses and filler cuts are kept.',
          style: t.bodyMedium,
        ),
        if (!working && status.retryable && onRetry != null) ...[
          const SizedBox(height: SfSpace.md),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => onRetry!(status),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry story analysis'),
            ),
          ),
        ],
        if (hasOlderResults) ...[
          const SizedBox(height: SfSpace.md),
          Text('Earlier results stay in place until the new analysis finishes.', style: t.bodyMedium),
        ],
      ],
    );
  }
}

/// Human labels and tones for story-beat roles (from the backend's story analysis).
const storyRoles = <String, (String, PillTone)>{
  'hook': ('Hook', PillTone.success),
  'context': ('Context', PillTone.neutral),
  'key_point': ('Key point', PillTone.progress),
  'example': ('Example', PillTone.neutral),
  'transition': ('Transition', PillTone.neutral),
  'conclusion': ('Conclusion', PillTone.success),
  'call_to_action': ('Call to action', PillTone.progress),
  'tangent': ('Off topic', PillTone.warning),
};

/// The video's structure: hook, key points, conclusion and off-topic parts, in order.
/// Tap a beat to jump the preview there.
class StoryPanel extends StatelessWidget {
  const StoryPanel({super.key, required this.beats, required this.onSeek, this.status, this.onRetry});

  final List<StoryBeat> beats;
  final ValueChanged<double> onSeek;
  final StoryStatus? status;
  final ValueChanged<StoryStatus>? onRetry;

  @override
  Widget build(BuildContext context) {
    final s = status;
    if (s != null && (s.isWorking || s.failed)) {
      return _StoryState(status: s, onRetry: onRetry, hasOlderResults: beats.isNotEmpty);
    }
    if (beats.isEmpty) {
      return const ScrollableFill(
        child: MessageView(
          icon: Icons.account_tree_outlined,
          title: 'No story structure yet',
          message: 'Analyse the video to find its hook, key points and conclusion.',
        ),
      );
    }
    final t = Theme.of(context).textTheme;
    final tangents = beats.where((b) => b.role == 'tangent').length;
    return ListView.separated(
      padding: const EdgeInsets.all(SfSpace.md),
      itemCount: beats.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: SfSpace.sm),
      itemBuilder: (_, i) {
        if (i == beats.length) {
          return Text(
            tangents > 0
                ? 'Off-topic parts are suggested as cuts in the Cuts tab. Nothing is removed until you choose Cut.'
                : 'Story structure is a suggestion. Your edits decide the final video.',
            style: t.bodyMedium,
          );
        }
        final b = beats[i];
        final (label, tone) = storyRoles[b.role] ?? ('Section', PillTone.neutral);
        return Card(
          key: Key('beat-${b.id}'),
          child: InkWell(
            borderRadius: BorderRadius.circular(SfRadius.md),
            onTap: () => onSeek(b.start),
            child: Padding(
              padding: const EdgeInsets.all(SfSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      StatusPill(label, tone: tone),
                      const SizedBox(width: SfSpace.sm),
                      Text(
                        '${formatDuration(b.start)}\u2013${formatDuration(b.end)}',
                        style: t.labelSmall?.copyWith(color: SfColors.accent),
                      ),
                    ],
                  ),
                  if ((b.topic ?? '').isNotEmpty) ...[
                    const SizedBox(height: SfSpace.xs),
                    Text(b.topic!, style: t.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                  if ((b.summary ?? '').isNotEmpty)
                    Text(b.summary!, style: t.bodyMedium, maxLines: 3, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
