import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../core/db/app_database.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../edit/edit_controller.dart';
import '../editor/render_plan.dart';
import 'enhance_advisor.dart';
import 'enhance_controller.dart';
import 'enhance_models.dart';

/// Whether the user agreed to send clip pictures to the server for AI sharpening (asked once).
abstract interface class EnhanceConsentStore {
  Future<bool> given();
  Future<void> give();
}

class PrefsEnhanceConsentStore implements EnhanceConsentStore {
  static const _key = 'sf.enhance_consent.v1';
  @override
  Future<bool> given() async => (await SharedPreferences.getInstance()).getBool(_key) ?? false;
  @override
  Future<void> give() async => (await SharedPreferences.getInstance()).setBool(_key, true);
}

final enhanceConsentStoreProvider = Provider<EnhanceConsentStore>((ref) => PrefsEnhanceConsentStore());

/// The facts the advisor needs about one clip, from the editor state.
ClipAdvice adviceFor({
  required ClipRow c,
  required RenderPlan plan,
  required EnhanceLimits? limits,
  required String network,
}) {
  final used = usedRanges(plan)[c.id];
  final out = plan.json['output']! as Map;
  final rotated = c.rotation % 180 == 90;
  return adviseAi(
    limits: limits,
    network: network,
    isImage: c.isImage,
    isHdr: c.isHdr,
    displayW: rotated ? c.height : c.width,
    displayH: rotated ? c.width : c.height,
    fps: c.fps,
    clipDurationS: c.durationMs / 1000,
    sizeBytes: c.sizeBytes,
    usedS: used == null ? 0 : used.end - used.start + 1,
    planW: out['width']! as int,
    planH: out['height']! as int,
  );
}

/// Entry to AI sharpening (cloud) from the Look sheet. Hidden when the server doesn't offer it.
class AiEnhanceTile extends ConsumerWidget {
  const AiEnhanceTile({super.key, required this.projectId, required this.st, required this.ctl});

  final String projectId;
  final EditorState st;
  final EditorController ctl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final limits = ref.watch(systemInfoProvider).value?.enhance;
    final plan = st.plan;
    if (limits == null || !limits.available || plan == null) return const SizedBox.shrink();
    final ai = ref.watch(enhanceProvider(projectId));
    final network = ref.watch(deviceProfileProvider).value?.network ?? 'wifi';
    final videos = [
      for (final c in st.clips)
        if (!c.isImage) c,
    ];
    final busy = [
      for (final c in videos)
        if (ai[c.id]?.busy ?? false) ai[c.id]!,
    ];
    final ready = videos.where((c) => ai[c.id]?.ready ?? false).length;
    final recommended =
        videos
            .where((c) => adviceFor(c: c, plan: plan, limits: limits, network: network).advice == AiAdvice.recommended)
            .length;
    final subtitle =
        busy.isNotEmpty
            ? '${busy.first.message ?? 'Working'} \u00b7 ${(busy.first.progress * 100).round()}%'
            : ready > 0
            ? '$ready of ${videos.length} clips sharpened${st.settings.aiEnhance ? '' : ' (showing originals)'}'
            : recommended > 0
            ? 'Recommended for $recommended ${recommended == 1 ? 'clip' : 'clips'}: they are low-quality'
            : 'For low-resolution or blurry clips';
    return ListTile(
      key: const Key('ai-enhance-tile'),
      leading: const Icon(Icons.auto_awesome_rounded),
      title: Text(limits.demo ? 'AI sharpen (demo server)' : 'AI sharpen'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap:
          () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (_) => AiEnhanceSheet(projectId: projectId, ctl: ctl),
          ),
    );
  }
}

/// Per clip: what AI sharpening would do, and its progress. Original footage is never changed.
class AiEnhanceSheet extends ConsumerStatefulWidget {
  const AiEnhanceSheet({super.key, required this.projectId, required this.ctl});

  final String projectId;
  final EditorController ctl;

  @override
  ConsumerState<AiEnhanceSheet> createState() => _AiEnhanceSheetState();
}

class _AiEnhanceSheetState extends ConsumerState<AiEnhanceSheet> {
  String _strength = 'natural';

  Future<bool> _consent() async {
    final store = ref.read(enhanceConsentStoreProvider);
    if (await store.given()) return true;
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Send this clip for AI sharpening?'),
            content: const Text(
              "The clip's picture (no sound) is uploaded to your StoryForge server and sharpened on a "
              'cloud GPU. Only the part you use is sent. The upload is deleted as soon as it is '
              'processed, the result within 24 hours. Your original video is not changed.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
              TextButton(
                key: const Key('enhance-consent-ok'),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Agree'),
              ),
            ],
          ),
    );
    if (ok == true) await store.give();
    return ok == true;
  }

  Future<void> _start(ClipRow c, ClipAdvice a, RenderPlan plan) async {
    if (!await _consent()) return;
    final r = usedRanges(plan)[c.id];
    if (r == null) return;
    await ref
        .read(enhanceProvider(widget.projectId).notifier)
        .start(clip: c, usedStartS: r.start, usedEndS: r.end, outW: a.outW, outH: a.outH, strength: _strength);
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(editorProvider(widget.projectId));
    final ai = ref.watch(enhanceProvider(widget.projectId));
    final limits = ref.watch(systemInfoProvider).value?.enhance;
    final network = ref.watch(deviceProfileProvider).value?.network ?? 'wifi';
    final plan = st.plan;
    final t = Theme.of(context).textTheme;
    if (plan == null) return const SizedBox(height: 120);
    final videos = [
      for (final c in st.clips)
        if (!c.isImage) c,
    ];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      builder:
          (context, scroll) => ListView(
            controller: scroll,
            padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
            children: [
              Text('AI sharpen', style: t.titleLarge),
              const SizedBox(height: SfSpace.xs),
              Text(
                'Makes low-quality clips sharper and cleaner, on a cloud GPU. Your phone already '
                'enhances every clip for free ("Enhance picture"); use this for the blurry ones.',
                style: t.bodyMedium,
              ),
              if (limits?.demo ?? false)
                Padding(
                  padding: const EdgeInsets.only(top: SfSpace.sm),
                  child: Text(
                    'This server runs a demo stand-in, not the AI model.',
                    style: t.bodySmall?.copyWith(color: SfColors.danger),
                  ),
                ),
              const SizedBox(height: SfSpace.sm),
              Wrap(
                spacing: SfSpace.sm,
                children: [
                  for (final (v, label) in const [('natural', 'Natural'), ('strong', 'Strong clean-up')])
                    ChoiceChip(
                      key: Key('ai-strength-$v'),
                      label: Text(label),
                      selected: _strength == v,
                      onSelected: (_) => setState(() => _strength = v),
                    ),
                ],
              ),
              SwitchListTile(
                key: const Key('ai-use-pictures'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Use the sharpened pictures'),
                subtitle: const Text('Off shows your original clips again'),
                value: st.settings.aiEnhance,
                onChanged: (v) => widget.ctl.update((s) => s.copyWith(aiEnhance: v)),
              ),
              if (network == 'cellular')
                Text('You are on mobile data: uploads use your data allowance.', style: t.bodySmall),
              const Divider(),
              for (final c in videos)
                _ClipRow(
                  clip: c,
                  advice: adviceFor(c: c, plan: plan, limits: limits, network: network),
                  state: ai[c.id],
                  onStart: (a) => _start(c, a, plan),
                  onCancel: () => ref.read(enhanceProvider(widget.projectId).notifier).cancel(c.id),
                ),
              const SizedBox(height: SfSpace.xl),
            ],
          ),
    );
  }
}

class _ClipRow extends StatelessWidget {
  const _ClipRow({
    required this.clip,
    required this.advice,
    required this.state,
    required this.onStart,
    required this.onCancel,
  });

  final ClipRow clip;
  final ClipAdvice advice;
  final EnhancedClip? state;
  final void Function(ClipAdvice) onStart;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final s = state;
    final mb = (advice.uploadBytes / 1e6).ceil();
    final rotated = clip.rotation % 180 == 90;
    final size = '${rotated ? clip.height : clip.width}\u00d7${rotated ? clip.width : clip.height}';
    Widget action;
    if (s != null && s.busy) {
      action = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(value: math.max(0.02, s.progress)),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(child: Text(s.message ?? 'Working', style: t.bodySmall)),
              TextButton(key: Key('ai-cancel-${clip.id}'), onPressed: onCancel, child: const Text('Cancel')),
            ],
          ),
        ],
      );
    } else if (s != null && s.ready) {
      action = Row(
        children: [
          const Icon(Icons.check_circle_rounded, color: SfColors.success, size: 18),
          const SizedBox(width: 6),
          Expanded(child: Text('${s.message ?? 'Sharpened'} \u00b7 ${s.width}\u00d7${s.height}', style: t.bodySmall)),
          TextButton(key: Key('ai-remove-${clip.id}'), onPressed: onCancel, child: const Text('Use original')),
        ],
      );
    } else {
      final failed = s != null && s.status == 'failed';
      action = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (failed)
            Text(
              s.message ?? 'Failed',
              key: Key('ai-error-${clip.id}'),
              style: t.bodySmall?.copyWith(color: SfColors.danger),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonal(
              key: Key('ai-start-${clip.id}'),
              onPressed: advice.canRun && (!failed || s.retryable) ? () => onStart(advice) : null,
              child: Text(failed ? 'Try again' : 'Sharpen${mb > 0 ? ' \u00b7 uploads ~$mb MB' : ''}'),
            ),
          ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SfSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 56,
              height: 72,
              child:
                  clip.thumbnailPath != null && File(clip.thumbnailPath!).existsSync()
                      ? Image.file(File(clip.thumbnailPath!), fit: BoxFit.cover, cacheWidth: 112)
                      : const ColoredBox(color: Colors.black26),
            ),
          ),
          const SizedBox(width: SfSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(clip.displayName ?? 'Clip', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall),
                Text(
                  '$size \u00b7 ${advice.advice == AiAdvice.recommended
                      ? 'Recommended'
                      : advice.advice == AiAdvice.optional
                      ? 'Optional'
                      : advice.advice == AiAdvice.notNeeded
                      ? 'Not needed'
                      : 'Unavailable'}',
                  style: t.bodySmall,
                ),
                Text(advice.reason, key: Key('ai-reason-${clip.id}'), style: t.bodySmall),
                const SizedBox(height: 4),
                action,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
