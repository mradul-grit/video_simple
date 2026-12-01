"""Hold-to-compare: the preview shows the original picture while the button is held."""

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
    "features/edit/edit_controller.dart",
    [
        (
            "  int _maxShort = 1080;\n",
            "  int _maxShort = 1080;\n  bool _compare = false;\n",
        ),
        (
            "    final plan = _clips.isEmpty ? null : _plan(s, items);\n",
            "    // Comparing: the same edit with the original pictures (no enhancement, no AI pictures).\n"
            "    final shown = _compare ? s.copyWith(enhance: EnhanceLevel.off, aiEnhance: false) : s;\n"
            "    final plan = _clips.isEmpty ? null : _plan(shown, items);\n",
        ),
        (
            "  // ---- Changes ----\n",
            "  /// Whether the picture is enhanced at all (on-phone or an AI picture in use).\n"
            "  bool get hasEnhancement =>\n"
            "      _history.current.enhance != EnhanceLevel.off ||\n"
            "      (_history.current.aiEnhance && _ai.clips.values.any((c) => c.ready));\n\n"
            "  /// While true the preview shows the original pictures (not part of undo).\n"
            "  void setCompare(bool on) {\n"
            "    if (on == _compare) return;\n"
            "    _compare = on;\n"
            "    _rebuild();\n"
            "  }\n\n"
            "  // ---- Changes ----\n",
        ),
    ],
)

patch(
    "features/edit/editor_v2_screen.dart",
    [
        (
            "                              if (!_state.playing && _texture != null)\n"
            "                                const IgnorePointer(child: Center(child: Icon(Icons.play_circle_fill_rounded, size: 72, color: Colors.white70))),\n",
            "                              if (!_state.playing && _texture != null)\n"
            "                                const IgnorePointer(child: Center(child: Icon(Icons.play_circle_fill_rounded, size: 72, color: Colors.white70))),\n"
            "                              if (_texture != null && ctl.hasEnhancement)\n"
            "                                Positioned(\n"
            "                                  right: 8,\n"
            "                                  top: 8,\n"
            "                                  child: Listener(\n"
            "                                    key: const Key('compare-original'),\n"
            "                                    onPointerDown: (_) => ctl.setCompare(true),\n"
            "                                    onPointerUp: (_) => ctl.setCompare(false),\n"
            "                                    onPointerCancel: (_) => ctl.setCompare(false),\n"
            "                                    child: Container(\n"
            "                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),\n"
            "                                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),\n"
            "                                      child: const Text('Hold: original', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),\n"
            "                                    ),\n"
            "                                  ),\n"
            "                                ),\n",
        ),
    ],
)
