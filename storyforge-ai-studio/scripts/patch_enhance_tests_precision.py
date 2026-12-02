"""Tests for microsecond offsets, the AI picture's duration and the download probe."""

from pathlib import Path

root = Path(__file__).resolve().parents[1] / "mobile"


def patch(rel: str, pairs: list[tuple[str, str]]) -> None:
    p = root / rel
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if new in s:
            continue
        if old not in s:
            raise SystemExit(f"{rel}: missing {old[:90]!r}")
        s = s.replace(old, new, 1)
    p.write_text(s, encoding="utf-8")
    print("ok", rel)


patch(
    "test/enhance_test.dart",
    [
        (
            "class _Host extends MediaEngineHostApi {\n  int cuts = 0;\n",
            "class _Host extends MediaEngineHostApi {\n  int cuts = 0;\n  bool unreadable = false;\n",
        ),
        (
            "    return VideoCutResult(path: outPath, startMs: start, durationMs: endMs - start, frames: 90, bytes: 4000);\n  }\n",
            "    // Key frames are rarely on a whole millisecond: 1/3 ms past it here, like a 30 fps clip.\n"
            "    return VideoCutResult(path: outPath, startMs: start, startUs: start * 1000 + 333, durationMs: endMs - start, frames: 90, bytes: 4000);\n"
            "  }\n\n"
            "  @override\n"
            "  Future<ClipInfo> probe(String uri) async {\n"
            "    if (unreadable) throw Exception('not a video');\n"
            "    return ClipInfo(uri: uri, durationMs: 19567, width: 1080, height: 1920, rotation: 0, fps: 30, hasAudio: false, isHdr: false);\n"
            "  }\n",
        ),
        (
            "      // The cut starts on the key frame before 11.8 s (11 s); the picture covers 11..30.5 s.\n"
            "      expect(e.offsetS, 11);\n"
            "      expect(e.endS, 30.5);\n",
            "      // The cut starts on the key frame before 11.8 s (11.000333 s, kept to the microsecond); the\n"
            "      // picture covers 11.000333..30.500333 s and the file, measured after the download, is 19.567 s.\n"
            "      expect(e.offsetS, closeTo(11.000333, 1e-9));\n"
            "      expect(e.endS, closeTo(30.500333, 1e-9));\n"
            "      expect(e.durationS, 19.567);\n",
        ),
        (
            "      expect(src['video'], {'uri': e.path, 'offset_s': 0.0});\n",
            "      expect(src['video'], {'uri': e.path, 'offset_s': 0.0, 'duration_s': 60.1});\n",
        ),
        (
            "          videoUri: '/ai.mp4',\n          videoOffsetS: 2,\n        ),\n",
            "          videoUri: '/ai.mp4',\n          videoOffsetS: 2.0333333333,\n          videoDurationS: 0.9666666,\n        ),\n",
        ),
        (
            "    expect(src['video'], {'uri': '/ai.mp4', 'offset_s': 2.0});\n",
            "    // To the microsecond (milliseconds would move a frame across a cut that falls on a frame time).\n"
            "    expect(src['video'], {'uri': '/ai.mp4', 'offset_s': 2.033333, 'duration_s': 0.966667});\n",
        ),
        (
            "    test('a short download is refused, not used', () async {",
            "    test('a download the phone cannot read is refused and deleted', () async {\n"
            "      final c = container();\n"
            "      final clip = await project(c);\n"
            "      final sub = c.listen(enhanceProvider('p1'), (_, _) {});\n"
            "      host.unreadable = true;\n"
            "      await c.read(enhanceProvider('p1').notifier).start(clip: clip, usedStartS: 0, usedEndS: 5, outW: 1080, outH: 1920, strength: 'natural');\n"
            "      final e = await waitFor(c, (e) => e?.status == 'failed' || (e?.ready ?? false));\n"
            "      expect(e!.status, 'failed');\n"
            "      expect(e.message, contains('could not be read'));\n"
            "      expect(root.listSync(recursive: true).whereType<File>().where((f) => f.path.contains('clip_c1_')), isEmpty);\n"
            "      sub.close();\n"
            "    });\n\n"
            "    test('a short download is refused, not used', () async {",
        ),
    ],
)

patch(
    "integration_test/enhance_cloud_e2e_test.dart",
    [
        ("          videoOffsetS: cut.startMs / 1000,\n", "          videoOffsetS: cut.startUs / 1e6,\n          videoDurationS: aiInfo.durationMs / 1000,\n"),
        ("    print('CUT start ${cut.startMs} ms,", "    print('CUT start ${cut.startUs} us,"),
    ],
)
