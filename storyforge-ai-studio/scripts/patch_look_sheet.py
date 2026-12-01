"""Look sheet: Enhance (Off / Natural / Strong) and export size; free-space check by size."""

from pathlib import Path

lib = Path(__file__).resolve().parents[1] / "mobile/lib"


def patch(rel: str, pairs: list[tuple[str, str]]) -> None:
    p = lib / rel
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if new in s:
            continue
        if old not in s:
            raise SystemExit(f"{rel}: missing {old[:80]!r}")
        s = s.replace(old, new, 1)
    p.write_text(s, encoding="utf-8")
    print("ok", rel)


patch(
    "features/edit/export_flow.dart",
    [
        (
            "      // 12 Mbit/s video + audio, about 1.6 MB per output second; the gallery copy needs the same again.\n"
            "      final need = (plan.durationS * 1.6e6).round();\n",
            "      // 12 Mbit/s at 1080x1920 (up to 40 at 4K) + audio; the gallery copy needs the same again.\n"
            "      final out0 = plan.json['output']! as Map;\n"
            "      final px = (out0['width']! as int) * (out0['height']! as int);\n"
            "      final mbps = (12 * px / (1080 * 1920)).clamp(12, 40);\n"
            "      final need = (plan.durationS * (mbps * 1e6 / 8 + 40e3)).round();\n",
        ),
        (
            "      final out0 = plan.json['output']! as Map;\n      result.complete(",
            "      result.complete(",
        ),
    ],
)

patch(
    "features/edit/sheets.dart",
    [
        (
            "class _LookSheet extends StatelessWidget {\n"
            "  const _LookSheet({required this.st, required this.ctl, required this.scroll});\n",
            "class _LookSheet extends ConsumerWidget {\n"
            "  const _LookSheet({required this.st, required this.ctl, required this.scroll});\n",
        ),
        (
            "  @override\n  Widget build(BuildContext context) {\n    final s = st.settings;\n    return ListView(\n"
            "      controller: scroll,\n      children: [\n        const _Header(title: 'Look', subtitle: 'Light, zoom and framing'),\n",
            "  @override\n  Widget build(BuildContext context, WidgetRef ref) {\n    final s = st.settings;\n"
            "    final maxShort = maxShortSide(ref.watch(deviceProfileProvider).value);\n"
            "    return ListView(\n"
            "      controller: scroll,\n      children: [\n        const _Header(title: 'Look', subtitle: 'Picture, light, zoom and framing'),\n"
            "        ListTile(\n"
            "          title: const Text('Enhance picture'),\n"
            "          subtitle: const Text('Less grain, more detail. Done on your phone, free, in the preview too.'),\n"
            "        ),\n"
            "        Padding(\n"
            "          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),\n"
            "          child: Wrap(\n"
            "            spacing: SfSpace.sm,\n"
            "            children: [\n"
            "              for (final e in EnhanceLevel.values)\n"
            "                ChoiceChip(\n"
            "                  key: Key('enhance-${e.name}'),\n"
            "                  label: Text(e.label),\n"
            "                  selected: s.enhance == e,\n"
            "                  onSelected: (_) => ctl.update((s) => s.copyWith(enhance: e)),\n"
            "                ),\n"
            "            ],\n"
            "          ),\n"
            "        ),\n"
            "        AiEnhanceTile(projectId: ctl.projectId, st: st, ctl: ctl),\n"
            "        ListTile(\n"
            "          title: const Text('Export size'),\n"
            "          subtitle: Text(\n"
            "            maxShort < 2160\n"
            "                ? 'This phone exports up to ${maxShort == 1440 ? '2K' : '1080p'}.'\n"
            "                : 'Bigger files; worth it for clips that are sharp (or AI-sharpened).',\n"
            "          ),\n"
            "        ),\n"
            "        Padding(\n"
            "          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),\n"
            "          child: Wrap(\n"
            "            spacing: SfSpace.sm,\n"
            "            children: [\n"
            "              for (final q in OutputQuality.values)\n"
            "                ChoiceChip(\n"
            "                  key: Key('quality-${q.name}'),\n"
            "                  label: Text(q.label),\n"
            "                  selected: s.outputQuality == q,\n"
            "                  onSelected: q.shortSide > maxShort ? null : (_) => ctl.update((s) => s.copyWith(outputQuality: q)),\n"
            "                ),\n"
            "            ],\n"
            "          ),\n"
            "        ),\n"
            "        const Divider(),\n",
        ),
    ],
)
