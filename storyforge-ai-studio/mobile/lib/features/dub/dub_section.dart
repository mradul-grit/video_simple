import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../edit/edit_controller.dart';
import 'dub_api.dart';
import 'dub_controller.dart';
import 'my_voice_screen.dart';

/// "Dub into another language" in the Voice sheet: make a dub with your AI voice, switch between
/// the original speech and each dub, remove a dub.
class DubSection extends ConsumerStatefulWidget {
  const DubSection({super.key, required this.projectId, required this.st, required this.ctl});

  final String projectId;
  final EditorState st;
  final EditorController ctl;

  @override
  ConsumerState<DubSection> createState() => _DubSectionState();
}

class _DubSectionState extends ConsumerState<DubSection> {
  String _pick = 'hi';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final dubs = ref.watch(dubProvider(widget.projectId));
    final voices = ref.watch(myVoicesProvider);
    final voice = voices.value?.where((v) => v.ready).firstOrNull;
    final current = widget.st.settings.dubLanguage;
    final ctl = ref.read(dubProvider(widget.projectId).notifier);
    final pickState = dubs[_pick];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.md, SfSpace.lg, SfSpace.xs),
          child: Text('Dub into another language', style: t.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: Text(
            'Your words, translated and spoken in your own AI voice, timed to your video. Subtitles follow the new language.',
            style: t.bodyMedium,
          ),
        ),
        const SizedBox(height: SfSpace.sm),
        if (dubs.languages.values.any((d) => d.ready))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
            child: Wrap(
              spacing: SfSpace.sm,
              runSpacing: SfSpace.sm,
              children: [
                ChoiceChip(
                  label: const Text('Original speech'),
                  selected: current == null,
                  onSelected: (_) => widget.ctl.update((s) => s.withDub(null)),
                ),
                for (final d in dubs.languages.values.where((d) => d.ready))
                  InputChip(
                    key: Key('dub-chip-${d.language}'),
                    label: Text('${dubLanguageName(d.language)}${d.isDemo ? ' (demo)' : ''}'),
                    selected: current == d.language,
                    onSelected: (_) => widget.ctl.update((s) => s.withDub(d.language)),
                    onDeleted: () async {
                      if (current == d.language) widget.ctl.update((s) => s.withDub(null));
                      await ctl.remove(d.language);
                    },
                  ),
              ],
            ),
          ),
        if (voices.isLoading)
          const Padding(padding: EdgeInsets.all(SfSpace.lg), child: LinearProgressIndicator())
        else if (voice == null)
          ListTile(
            leading: const Icon(Icons.record_voice_over_outlined),
            title: const Text('Create your AI voice first'),
            subtitle: const Text('Read one sentence aloud, about 10 seconds'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              await context.push('/voice');
              ref.invalidate(myVoicesProvider);
            },
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.sm, SfSpace.lg, 0),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: const Key('dub-language'),
                    initialValue: _pick,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Language'),
                    items: [for (final (code, name) in dubLanguages) DropdownMenuItem(value: code, child: Text(name))],
                    onChanged: (v) => setState(() => _pick = v ?? _pick),
                  ),
                ),
                const SizedBox(width: SfSpace.sm),
                FilledButton(
                  key: const Key('dub-start'),
                  onPressed:
                      pickState?.running ?? false
                          ? null
                          : !widget.st.analysed
                          ? null
                          : () => ctl.start(_pick, voice.id),
                  child: Text(pickState?.ready ?? false ? 'Dub again' : 'Dub'),
                ),
              ],
            ),
          ),
          if (!widget.st.analysed)
            Padding(
              padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.xs, SfSpace.lg, 0),
              child: Text('Dubbing starts once the analysis is done.', style: t.bodySmall),
            ),
        ],
        for (final d in dubs.languages.values.where((d) => d.running || d.status == 'failed'))
          Padding(
            padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.sm, SfSpace.md, 0),
            child:
                d.running
                    ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${dubLanguageName(d.language)}: ${d.message ?? 'Dubbing'}',
                                style: t.bodySmall,
                              ),
                            ),
                            TextButton(onPressed: () => ctl.cancel(d.language), child: const Text('Stop')),
                          ],
                        ),
                        LinearProgressIndicator(value: d.progress <= 0 ? null : d.progress),
                      ],
                    )
                    : Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 18, color: SfColors.danger),
                        const SizedBox(width: SfSpace.sm),
                        Expanded(child: Text('${dubLanguageName(d.language)}: ${d.error}', style: t.bodySmall)),
                        if (d.retryable && voice != null)
                          TextButton(onPressed: () => ctl.start(d.language, voice.id), child: const Text('Retry')),
                        IconButton(
                          tooltip: 'Dismiss',
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () => ctl.remove(d.language),
                        ),
                      ],
                    ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.md, SfSpace.lg, SfSpace.lg),
          child: Text(
            'AI voice. When you publish a dubbed video, mark it as AI-altered. Lip movements are not changed yet.',
            style: t.bodySmall,
          ),
        ),
      ],
    );
  }
}
