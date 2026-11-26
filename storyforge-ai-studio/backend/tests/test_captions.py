"""Editable captions: API, layout on the output timeline, and real burn-in checked in the pixels."""

from __future__ import annotations

import re
import subprocess
import uuid
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.services import captions as cl
from app.services.renderer import SourceMedia, build_command

# --- API ---------------------------------------------------------------------------------


@pytest.fixture()
def caption_project(client: TestClient, alice, make_project, upload_video, paused_video: Path):
    pid = make_project(alice)
    upload_video(alice, pid, paused_video)
    client.post(f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "a"}, headers=alice)
    caps = client.get(f"/api/v1/projects/{pid}/analysis", headers=alice).json()[
        "editorial_captions"
    ]
    assert caps
    return pid, caps[0]


def _patch(client, headers, pid, cid, **body):
    return client.patch(f"/api/v1/projects/{pid}/captions/{cid}", json=body, headers=headers)


def test_edit_caption_is_non_destructive(client: TestClient, alice, caption_project) -> None:
    pid, cap = caption_project
    r = _patch(client, alice, pid, cap["id"], text="  Washers  stop\nthe drip  ", accepted=True)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["edited_text"] == "Washers stop the drip"  # whitespace collapsed
    assert body["text"] == cap["text"]  # the AI suggestion is preserved
    assert body["accepted"] is True
    assert body["transcript_segment_ids"] == cap["transcript_segment_ids"]  # grounding unchanged

    reverted = _patch(client, alice, pid, cap["id"], text=cap["text"]).json()
    assert reverted["edited_text"] is None and reverted["accepted"] is True

    hidden = _patch(client, alice, pid, cap["id"], accepted=False).json()
    assert hidden["accepted"] is False


def test_edit_caption_validation(client: TestClient, alice, caption_project) -> None:
    pid, cap = caption_project
    for body, status in (({"text": "   "}, 422), ({"text": "x" * 121}, 422), ({}, 422)):
        r = _patch(client, alice, pid, cap["id"], **body)
        assert r.status_code == status, (body, r.text)
        assert r.json()["error"]["code"] == "VALIDATION_ERROR"
    assert _patch(client, alice, pid, str(uuid.uuid4()), accepted=True).status_code == 404


def test_edit_caption_is_private(
    client: TestClient, alice, bob, make_project, caption_project
) -> None:
    pid, cap = caption_project
    assert _patch(client, bob, pid, cap["id"], text="mine now").status_code == 404
    # A caption id is only valid under its own project, even for the same owner.
    other = make_project(alice, "Another of Alice's projects")
    assert _patch(client, alice, other, cap["id"], text="moved").status_code == 404
    # No token: rejected before any lookup.
    r = client.patch(f"/api/v1/projects/{pid}/captions/{cap['id']}", json={"text": "anon"})
    assert r.status_code == 401
    after = client.get(f"/api/v1/projects/{pid}/analysis", headers=alice).json()
    mine = next(c for c in after["editorial_captions"] if c["id"] == cap["id"])
    assert mine["edited_text"] is None  # none of the rejected calls changed it


def test_ungrounded_caption_cannot_be_shown(
    client: TestClient, alice, caption_project, session_factory
) -> None:
    from app.db.models import EditorialCaption

    pid, cap = caption_project
    with session_factory() as db:
        db.get(EditorialCaption, cap["id"]).transcript_segment_ids = []
        db.commit()
    r = _patch(client, alice, pid, cap["id"], accepted=True)
    assert r.status_code == 409 and r.json()["error"]["code"] == "CONFLICT"


def test_edited_caption_survives_reanalysis(client: TestClient, alice, caption_project) -> None:
    pid, cap = caption_project
    _patch(client, alice, pid, cap["id"], text="My wording", accepted=True)
    client.post(f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "b"}, headers=alice)
    caps = client.get(f"/api/v1/projects/{pid}/analysis", headers=alice).json()[
        "editorial_captions"
    ]
    mine = [c for c in caps if c["id"] == cap["id"]]
    assert mine and mine[0]["edited_text"] == "My wording" and mine[0]["accepted"] is True


# --- layout ------------------------------------------------------------------------------


def _manifest(video, caps, muted=False):
    return {
        "tracks": [
            {"type": "video", "items": video},
            {"type": "editorial_caption", "muted": muted, "items": caps},
        ]
    }


def test_layout_maps_source_time_across_cuts() -> None:
    video = [{"start": 0.0, "end": 2.0}, {"start": 5.0, "end": 8.0}]  # 2-5 s cut away
    caps = [
        {"start": 0.5, "end": 1.5, "text": "before the cut"},
        {"start": 1.5, "end": 6.0, "text": "spans the cut"},
        {"start": 3.0, "end": 4.0, "text": "inside the removed part"},
        {"start": 7.95, "end": 9.0, "text": "sliver at the end"},
    ]
    out = cl.layout(_manifest(video, caps), video)
    assert [(c.start, c.end, c.lines[0]) for c in out] == [
        (0.5, 1.5, "before the cut"),
        (1.5, 2.0, "spans the cut"),
        (2.0, 3.0, "spans the cut"),  # output time: 2 s of first range + (6 - 5)
    ]
    assert cl.layout(_manifest(video, caps, muted=True), video) == []


def test_wrap_limits_width_and_lines_and_strips_control_chars() -> None:
    lines = cl.wrap("one\ttwo\x00 three " + "word " * 40)
    assert len(lines) == cl.MAX_LINES
    assert all(len(line) <= cl.WRAP_CHARS for line in lines)
    assert lines[-1].endswith("\u2026")
    assert "\x00" not in "".join(lines) and "\t" not in "".join(lines)
    assert cl.wrap("   ") == ()


def test_drawtext_keeps_user_text_out_of_the_command() -> None:
    evil = "100%{pts} ' : [x] ; rm -rf / \\ $(id)"
    video = [{"start": 0.0, "end": 3.0, "source_media_id": "m"}]
    caps = cl.layout(_manifest(video, [{"start": 0.0, "end": 2.0, "text": evil}]), video)
    manifest = {"output": {"fps": 30}, "tracks": [{"type": "video", "items": video}]}
    cmd = build_command(
        manifest, {"m": SourceMedia(Path("in.mp4"), True)}, Path("out.mp4"), "preview", caps
    )
    joined = " ".join(cmd)
    for fragment in ("rm -rf", "%{pts}", "$(id)", "[x]"):
        assert fragment not in joined
    graph = cmd[cmd.index("-filter_complex") + 1]
    assert (
        "textfile=cap0_0.txt" in graph
        and "expansion=none" in graph
        and "fontfile=font.ttf" in graph
    )
    # Shown on the frame grid, half-open: 0.0-2.0 s at 30 fps is frames [0, 60).
    assert "enable='gte(n,0)*lt(n,60)'" in graph


def _metrics() -> cl.FontMetrics:
    try:
        return cl.font_metrics(str(cl.resolve_font()))
    except cl.CaptionFontError:
        pytest.fail("a caption font is required (fonts-dejavu-core on Linux)")


def test_font_metrics_measure_real_glyph_widths() -> None:
    m = _metrics()
    assert m.width("WWWW") > 2 * m.width("iiii")  # proportional, read from hmtx
    assert m.covers("é") and m.covers("—") and m.covers(" ")
    assert not m.covers("\u0928")  # Devanagari NA: not in DejaVu Sans / Arial Bold


def test_wrap_never_exceeds_the_safe_width() -> None:
    m = _metrics()
    for text in ("W" * 22, "WWWWWWWWWWW MMMMMMMMMMM " + "W" * 30, "Mw" * 60, "word " * 30):
        lines = cl.wrap(text, m.width)
        assert 0 < len(lines) <= cl.MAX_LINES, text
        for line in lines:
            assert m.width(line) <= cl.MAX_TEXT_WIDTH, line
            assert len(line) <= cl.WRAP_CHARS, line


def test_truncation_ends_on_a_word_break() -> None:
    text = "Replace the worn washer first, then tighten the valve seat gently so the drip stops"
    lines = cl.wrap(text, _metrics().width)
    assert len(lines) == cl.MAX_LINES and lines[-1].endswith(cl.ELLIPSIS)
    assert lines[-1][:-1].split(" ")[-1] in text.split(" ")  # last word is whole


def test_unicode_is_normalised_and_invisible_controls_removed() -> None:
    lines = cl.wrap("Cafe\u0301 \u202eevil\u202c zero\u200bwidth \x85x")
    assert lines == ("Café evil zero width x",)  # 22 chars: exactly one line
    assert len(lines[0]) == cl.WRAP_CHARS


def test_text_the_font_cannot_draw_is_rejected() -> None:
    video = [{"start": 0.0, "end": 3.0}]
    caps = [{"start": 0.0, "end": 2.0, "text": "नमस्ते"}]
    with pytest.raises(cl.CaptionFontError, match="can't display"):
        cl.layout(_manifest(video, caps), video, _metrics())


def test_overlapping_captions_never_share_the_screen() -> None:
    video = [{"start": 0.0, "end": 10.0}]
    caps = [
        {"start": 1.0, "end": 3.0, "text": "first"},
        {"start": 2.0, "end": 4.0, "text": "second"},
        {"start": 2.1, "end": 6.0, "text": "third"},  # leaves 0.1 s of "second": dropped
        {"start": 7.0, "end": 9.0, "text": "fourth"},
        {"start": 7.5, "end": 8.0, "text": "inner"},  # cuts "fourth" short, not resumed
    ]
    out = cl.layout(_manifest(video, caps), video)
    assert [(c.start, c.end, c.lines[0]) for c in out] == [
        (1.0, 2.0, "first"),
        (2.1, 6.0, "third"),
        (7.0, 7.5, "fourth"),
        (7.5, 8.0, "inner"),
    ]


def test_back_to_back_captions_do_not_share_a_frame() -> None:
    a, b = cl.RenderedCaption(0.3, 1.0, ("A",)), cl.RenderedCaption(1.0, 1.8, ("B",))
    assert cl.frame_range(a, 30) == (9, 30) and cl.frame_range(b, 30) == (30, 54)
    chain = cl.drawtext_chain([a, b], 30)
    assert "gte(n,9)*lt(n,30)" in chain and "gte(n,30)*lt(n,54)" in chain


def test_editor_line_breaks_are_used_only_when_safe() -> None:
    video = [{"start": 0.0, "end": 5.0}]
    m = _metrics()

    def lines_for(**item):
        cap = {"start": 0.0, "end": 2.0, "text": "Washers stop the drip", **item}
        return cl.layout(_manifest(video, [cap]), video, m)[0].lines

    # The editor's choice wins when it spells the same text and fits: preview == export.
    assert lines_for(lines=["Washers stop", "the drip"]) == ("Washers stop", "the drip")
    # Anything else falls back to the renderer's own layout.
    default = lines_for()
    for bad in (
        ["Washers stop", "the leak"],  # different words
        ["Washers", "stop", "the", "drip"],  # too many lines
        ["Washers stop the drip" + " x" * 10],  # too long
        "Washers stop the drip",  # not a list
        [],
    ):
        assert lines_for(lines=bad) == default, bad
    # An ellipsis-truncated layout of a long caption is accepted.
    long = "Replace the worn washer first then tighten the valve seat gently"
    three = ["Replace the worn", "washer first then", "tighten the valve\u2026"]
    ok = cl.client_lines(three, long, None)
    assert ok == ("Replace the worn", "washer first then", "tighten the valve\u2026")
    # A line wider than the safe width is refused even if its character count is fine.
    assert cl.client_lines(["WWWWWWWWWWWWWWWWWWWW"], "WWWWWWWWWWWWWWWWWWWW", m.width) is None


def test_caption_style_moves_and_scales_within_the_safe_zone() -> None:
    video = [{"start": 0.0, "end": 5.0}]

    def one(**item):
        cap = {"start": 0.0, "end": 2.0, "text": "Short line", **item}
        (c,) = cl.layout(_manifest(video, [cap]), video)
        return c

    default = one()
    assert default.size == cl.FONT_SIZE and default.first_y == cl.SAFE_BOTTOM_Y - cl.LINE_STEP
    middle = one(position={"x": 0.5, "y": 0.5}, scale=1.25)
    assert middle.size == 80 and abs(middle.first_y + middle.step / 2 - 960) <= 1
    top = one(position={"y": 0.0}, scale=9)  # out of range: clamped
    assert top.size == round(cl.FONT_SIZE * cl.MAX_SCALE) and top.first_y == cl.SAFE_TOP_Y
    low = one(position={"y": 1.0}, scale=0.1)
    assert low.size == round(cl.FONT_SIZE * cl.MIN_SCALE)
    assert low.first_y + low.step <= cl.SAFE_BOTTOM_Y
    assert one(position={"y": True}).top is None  # junk ignored
    chain = cl.drawtext_chain([middle])
    assert ":fontsize=80:" in chain and f":y={middle.first_y}:" in chain


def test_every_line_is_inside_the_vertical_safe_zone() -> None:
    caps = [cl.RenderedCaption(0, 1, ("a",) * n) for n in range(1, cl.MAX_LINES + 1)]
    ys = [int(y) for y in re.findall(r":y=(\d+):", cl.drawtext_chain(caps))]
    assert len(ys) == sum(range(1, cl.MAX_LINES + 1))
    assert min(ys) - cl.BOX_BORDER_W >= 1920 * 0.12  # below the top UI band
    # Box bottom = y + font size + box padding stays above the bottom 25 % band.
    assert max(ys) + cl.FONT_SIZE + cl.BOX_BORDER_W <= cl.SAFE_BOTTOM_Y <= 1920 * 0.75
    # Horizontal: widest allowed line, centred, keeps its box inside the frame with margin.
    assert (1080 - cl.MAX_TEXT_WIDTH) / 2 - cl.BOX_BORDER_W >= 64


# --- real render: caption pixels at the mapped time --------------------------------------


@pytest.fixture(scope="session")
def dark_video(tmp_path_factory: pytest.TempPathFactory) -> Path:
    out = tmp_path_factory.mktemp("dark") / "dark.mp4"
    subprocess.run(
        ["ffmpeg", "-y", "-v", "error",
         "-f", "lavfi", "-i", "color=c=0x202020:size=540x960:rate=25:duration=4",
         "-f", "lavfi", "-i", "sine=frequency=440:duration=4",
         "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", str(out)],
        check=True,
    )  # fmt: skip
    return out


def _bright_pixels(path: Path, t: float) -> int:
    """Count near-white pixels in the caption band of the frame at *t*."""
    band_top = cl.SAFE_BOTTOM_Y - cl.MAX_LINES * cl.LINE_STEP - 20
    crop = f"crop=1080:{cl.SAFE_BOTTOM_Y - band_top + 20}:0:{band_top},format=gray"
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-ss", f"{t:.2f}", "-i", str(path), "-frames:v", "1",
         "-vf", crop, "-f", "rawvideo", "-"],
        capture_output=True, check=True,
    ).stdout  # fmt: skip
    return sum(1 for b in raw if b > 200)


def test_caption_is_burned_in_at_the_mapped_time(
    client: TestClient,
    alice,
    make_project,
    upload_video,
    dark_video: Path,
    tmp_path: Path,
    session_factory,
) -> None:
    from app.db.models import TranscriptSegment

    pid = make_project(alice)
    asset = upload_video(alice, pid, dark_video)
    client.post(f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "a"}, headers=alice)
    with session_factory() as db:
        seg = db.query(TranscriptSegment.id).filter(TranscriptSegment.project_id == pid).first()[0]
    # Source 1.0-2.0 s is cut; caption at source 2.5-3.5 s must show at output 1.5-2.5 s.
    manifest = {
        "schema_version": "1.0",
        "project_id": pid,
        "version": 1,
        "output": {"width": 1080, "height": 1920, "fps": 30, "container": "mp4",
                   "video_codec": "h264", "audio_codec": "aac"},
        "tracks": [
            {"id": str(uuid.uuid4()), "type": "video", "items": [
                {"id": str(uuid.uuid4()), "source_media_id": asset["id"], "start": 0.0, "end": 1.0},
                {"id": str(uuid.uuid4()), "source_media_id": asset["id"], "start": 2.0, "end": 4.0},
            ]},
            {"id": str(uuid.uuid4()), "type": "editorial_caption", "items": [
                {"id": str(uuid.uuid4()), "start": 2.5, "end": 3.5, "text": "Washers stop the drip",
                 "source_segment_ids": [seg]},
            ]},
        ],
    }  # fmt: skip
    saved = client.put(
        f"/api/v1/projects/{pid}/edit-manifest",
        json={"expected_version": 0, "manifest_json": manifest},
        headers=alice,
    )
    assert saved.status_code == 200, saved.text
    rj = client.post(
        f"/api/v1/projects/{pid}/renders",
        json={"manifest_version": saved.json()["version"], "preset": "preview"},
        headers=alice,
    ).json()
    job = client.get(f"/api/v1/renders/{rj['id']}", headers=alice).json()
    assert job["status"] == "completed", job
    url = client.post(f"/api/v1/exports/{rj['id']}/download-url", headers=alice).json()["url"]
    out = tmp_path / "captioned.mp4"
    out.write_bytes(client.get(url).content)

    assert _bright_pixels(out, 0.5) == 0  # before the caption
    assert _bright_pixels(out, 2.0) > 500  # caption visible at output 1.5-2.5 s
    assert _bright_pixels(out, 2.8) == 0  # after it
