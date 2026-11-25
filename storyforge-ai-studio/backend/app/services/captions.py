"""Editorial captions burned into the export.

Captions are stored in *source* time (the manifest is source-relative). The renderer
plays a sequence of source ranges, so each caption is mapped onto the output timeline:
a caption spanning a cut becomes two pieces; one inside a removed range disappears.
Overlapping captions never stack: a later caption ends the earlier one.

Line breaks are measured in pixels with the font's own advance widths (read from its
cmap/hmtx tables), so no line can run past the frame edge whatever the glyph widths.
Text the font cannot display is rejected instead of rendering as empty boxes.

SECURITY: caption text never enters the FFmpeg filtergraph. Each line is written to its
own file and read by drawtext with `expansion=none`, so `%{...}`, quotes, colons and
backslashes in user text are inert. Filenames are fixed and relative (FFmpeg runs with
the render temp dir as its working directory).
"""

from __future__ import annotations

import functools
import re
import shutil
import struct
import unicodedata
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass, replace
from functools import lru_cache
from pathlib import Path
from typing import Any

from app.config import settings

# Layout for the 1080x1920 canvas. Reels/Shorts overlays cover roughly the bottom 25% and
# top 12%, so the caption block's bottom edge sits 480 px above the frame bottom.
FONT_SIZE = 64
LINE_STEP = 104  # font size + box padding, so boxes of consecutive lines do not overlap
SAFE_BOTTOM_Y = 1920 - 480
WRAP_CHARS = 22  # readability cap per line; the pixel width below is the hard limit
BORDER_W = 3
BOX_BORDER_W = 18
MAX_TEXT_WIDTH = 880  # px incl. outline; box edge stays >= 82 px from each frame side
MAX_LINES = 3
MIN_PIECE_SECONDS = 0.2  # shorter fragments (left by a cut) flash rather than read
MAX_CAPTION_CHARS = 120
ELLIPSIS = "\u2026"

FONT_CANDIDATES = (
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",  # worker image (fonts-dejavu-core)
    "C:/Windows/Fonts/arialbd.ttf",  # local development on Windows
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",  # local development on macOS
)

# C0/C1 controls and invisible bidi/format characters that would draw as boxes or reorder text.
_CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]")

Measure = Callable[[str], float]


class CaptionFontError(RuntimeError):
    pass


@dataclass(frozen=True)
class RenderedCaption:
    start: float  # output time
    end: float
    lines: tuple[str, ...]
    size: int = FONT_SIZE
    top: int | None = None  # y of the first line; None = bottom-anchored at SAFE_BOTTOM_Y

    @property
    def step(self) -> int:
        return round(self.size * LINE_STEP / FONT_SIZE)

    @property
    def first_y(self) -> int:
        return self.top if self.top is not None else SAFE_BOTTOM_Y - len(self.lines) * self.step


# Caption style from manifest items (schema fields `scale` and `position.y`), clamped so the
# caption block always stays inside the safe zone.
MIN_SCALE, MAX_SCALE = 0.75, 1.35
SAFE_TOP_Y = round(1920 * 0.12) + BOX_BORDER_W


def style(item: Mapping[str, Any], n_lines: int) -> tuple[int, int | None]:
    """(font size, top y or None for the default bottom anchor) for a caption item."""
    scale = item.get("scale")
    size = FONT_SIZE
    if isinstance(scale, (int, float)) and not isinstance(scale, bool):
        size = round(FONT_SIZE * min(MAX_SCALE, max(MIN_SCALE, float(scale))))
    pos = item.get("position")
    y = pos.get("y") if isinstance(pos, Mapping) else None
    if not isinstance(y, (int, float)) or isinstance(y, bool):
        return size, None
    step = round(size * LINE_STEP / FONT_SIZE)
    block = n_lines * step
    top = round(float(y) * 1920 - block / 2)  # y = vertical centre of the caption block
    return size, min(SAFE_BOTTOM_Y - block, max(SAFE_TOP_Y, top))


# --- font metrics (stdlib only) ---------------------------------------------------------


class FontMetrics:
    """Advance widths and character coverage of a TrueType/OpenType font."""

    def __init__(self, data: bytes) -> None:
        try:
            base = struct.unpack_from(">I", data, 12)[0] if data[:4] == b"ttcf" else 0
            (num_tables,) = struct.unpack_from(">H", data, base + 4)
            tables: dict[bytes, int] = {}
            for i in range(num_tables):
                tag, _sum, offset, _len = struct.unpack_from(">4sIII", data, base + 12 + 16 * i)
                tables[tag] = offset
            (self.units_per_em,) = struct.unpack_from(">H", data, tables[b"head"] + 18)
            (n_metrics,) = struct.unpack_from(">H", data, tables[b"hhea"] + 34)
            hmtx = tables[b"hmtx"]
            self._advances = [
                struct.unpack_from(">H", data, hmtx + 4 * i)[0] for i in range(n_metrics)
            ]
            self._glyphs = _read_cmap(data, tables[b"cmap"])
        except (KeyError, struct.error, IndexError) as exc:
            raise CaptionFontError("The caption font file could not be read.") from exc
        if not self._glyphs or not self._advances or not self.units_per_em:
            raise CaptionFontError("The caption font file could not be read.")

    def covers(self, ch: str) -> bool:
        return ch.isspace() or self._glyphs.get(ord(ch), 0) != 0

    def width(self, text: str, size: int = FONT_SIZE) -> float:
        """Pixel width of *text* plus the outline on both sides (kerning ignored: wider)."""
        last = len(self._advances) - 1
        units = sum(self._advances[min(self._glyphs.get(ord(c), 0), last)] for c in text)
        return units * size / self.units_per_em + 2 * BORDER_W


def _read_cmap(data: bytes, cmap: int) -> dict[int, int]:
    (count,) = struct.unpack_from(">H", data, cmap + 2)
    subtables: dict[int, int] = {}
    for i in range(count):
        platform, encoding, offset = struct.unpack_from(">HHI", data, cmap + 4 + 8 * i)
        (fmt,) = struct.unpack_from(">H", data, cmap + offset)
        unicode_table = platform == 0 or (platform == 3 and encoding in (1, 10))
        if unicode_table and fmt in (4, 12):
            subtables.setdefault(fmt, cmap + offset)
    if 12 in subtables:  # full Unicode range
        pos = subtables[12]
        (n_groups,) = struct.unpack_from(">I", data, pos + 12)
        glyphs: dict[int, int] = {}
        for g in range(n_groups):
            start, end, first = struct.unpack_from(">III", data, pos + 16 + 12 * g)
            for cp in range(start, end + 1):
                glyphs[cp] = first + cp - start
        return glyphs
    if 4 in subtables:  # Basic Multilingual Plane
        pos = subtables[4]
        (seg_x2,) = struct.unpack_from(">H", data, pos + 6)
        seg = seg_x2 // 2
        ends = struct.unpack_from(f">{seg}H", data, pos + 14)
        starts = struct.unpack_from(f">{seg}H", data, pos + 16 + seg_x2)
        deltas = struct.unpack_from(f">{seg}h", data, pos + 16 + 2 * seg_x2)
        range_pos = pos + 16 + 3 * seg_x2
        ranges = struct.unpack_from(f">{seg}H", data, range_pos)
        glyphs = {}
        for s in range(seg):
            if starts[s] == 0xFFFF:
                continue
            for cp in range(starts[s], ends[s] + 1):
                if ranges[s] == 0:
                    gid = (cp + deltas[s]) & 0xFFFF
                else:
                    addr = range_pos + 2 * s + ranges[s] + 2 * (cp - starts[s])
                    (gid,) = struct.unpack_from(">H", data, addr)
                    gid = (gid + deltas[s]) & 0xFFFF if gid else 0
                glyphs[cp] = gid
        return glyphs
    return {}


@lru_cache(maxsize=4)
def font_metrics(path: str) -> FontMetrics:
    return FontMetrics(Path(path).read_bytes())


# --- text layout -------------------------------------------------------------------------


def clean(text: str) -> str:
    """NFC-normalise (e + U+0301 -> é), drop control/format characters, collapse whitespace."""
    return " ".join(_CONTROL.sub(" ", unicodedata.normalize("NFC", text)).split())


def wrap(text: str, measure: Measure | None = None) -> tuple[str, ...]:
    """Greedy word wrap: each line <= WRAP_CHARS and <= MAX_TEXT_WIDTH px (when *measure* is
    given). At most MAX_LINES; overflow ends the last line with an ellipsis at a word break."""

    def fits(line: str) -> bool:
        return len(line) <= WRAP_CHARS and (measure is None or measure(line) <= MAX_TEXT_WIDTH)

    words: list[str] = []
    for word in clean(text).split(" "):
        while word and not fits(word):  # a single word too wide for a line: hard-break it
            cut = 1
            while cut < len(word) and fits(word[: cut + 1]):
                cut += 1
            words.append(word[:cut])
            word = word[cut:]
        if word:
            words.append(word)

    lines: list[str] = []
    for word in words:
        if lines and fits(f"{lines[-1]} {word}"):
            lines[-1] = f"{lines[-1]} {word}"
        else:
            lines.append(word)
    if len(lines) > MAX_LINES:
        last = lines[MAX_LINES - 1].split(" ")
        while len(last) > 1 and not fits(" ".join(last) + ELLIPSIS):
            last.pop()
        tail = " ".join(last)
        while tail and not fits(tail + ELLIPSIS):
            tail = tail[:-1]
        lines = lines[: MAX_LINES - 1] + [tail.rstrip() + ELLIPSIS]
    return tuple(lines)


def client_lines(raw: Any, text: str, measure: Measure | None) -> tuple[str, ...] | None:
    """Line breaks chosen by the editor, if they are safe to burn in; otherwise None.

    Valid means 1..MAX_LINES non-empty lines that spell out exactly *text* (or a prefix of it
    ending in an ellipsis), each within WRAP_CHARS and, with *measure*, MAX_TEXT_WIDTH pixels.
    """
    if not isinstance(raw, list) or not 0 < len(raw) <= MAX_LINES:
        return None
    lines = tuple(clean(str(x)) for x in raw)
    if not all(lines) or any(len(x) > WRAP_CHARS for x in lines):
        return None
    joined = " ".join(lines)
    if joined != text:
        truncated = joined.endswith(ELLIPSIS) and text.startswith(joined[:-1].rstrip())
        if not truncated:
            return None
    if measure is not None and any(measure(x) > MAX_TEXT_WIDTH for x in lines):
        return None
    return lines


def caption_items(manifest: Mapping[str, Any]) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    for track in manifest.get("tracks", []):
        if track.get("type") == "editorial_caption" and not track.get("muted", False):
            items.extend(track.get("items", []))
    return items


def layout(
    manifest: Mapping[str, Any],
    video: Sequence[Mapping[str, Any]],
    metrics: FontMetrics | None = None,
) -> list[RenderedCaption]:
    """Map source-time captions onto the output timeline of *video* (ordered source ranges).

    With *metrics* (the font that will draw them) lines are wrapped in pixels and text the
    font cannot display raises CaptionFontError.
    """
    pieces: list[RenderedCaption] = []
    for cap in caption_items(manifest):
        text = clean(str(cap.get("text") or ""))
        if metrics is not None:
            missing = sorted({c for c in text if not metrics.covers(c)})
            if missing:
                raise CaptionFontError(
                    "A caption uses characters the caption font can't display: "
                    + " ".join(missing[:8])
                )
        size, _ = style(cap, 1)
        measure: Measure | None = None
        if metrics is not None:
            measure = functools.partial(metrics.width, size=size)
        # The editor lays captions out once and sends the lines, so preview and export break
        # lines identically. They are used only if they pass this renderer's own checks.
        lines = client_lines(cap.get("lines"), text, measure) or wrap(text, measure)
        if not lines:
            continue
        size, top = style(cap, len(lines))
        cs, ce = float(cap["start"]), float(cap["end"])
        offset = 0.0
        for item in video:
            s, e = float(item["start"]), float(item["end"])
            a, b = max(cs, s), min(ce, e)
            if b - a >= MIN_PIECE_SECONDS:
                pieces.append(
                    RenderedCaption(
                        round(offset + a - s, 3), round(offset + b - s, 3), lines, size, top
                    )
                )
            offset += e - s
    pieces.sort(key=lambda c: (c.start, c.end))
    # One caption on screen at a time: a caption that starts ends the previous one.
    out: list[RenderedCaption] = []
    for i, c in enumerate(pieces):
        end = min([c.end] + [n.start for n in pieces[i + 1 :] if n.start > c.start])
        if end - c.start >= MIN_PIECE_SECONDS:
            out.append(replace(c, end=end))
    return out


# --- FFmpeg ------------------------------------------------------------------------------


def line_files(captions: Sequence[RenderedCaption]) -> list[tuple[str, str]]:
    """(relative filename, line text) for every caption line, in drawtext order."""
    return [
        (f"cap{i}_{j}.txt", line) for i, c in enumerate(captions) for j, line in enumerate(c.lines)
    ]


def frame_range(c: RenderedCaption, fps: float) -> tuple[int, int]:
    """Half-open output frame interval [first, end) in which *c* is shown."""
    return round(c.start * fps), round(c.end * fps)


def drawtext_chain(
    captions: Sequence[RenderedCaption], fps: float = 30.0, font: str = "font.ttf"
) -> str:
    """Comma-joined drawtext filters (empty when there are no captions).

    Visibility uses the frame number on a half-open interval, so back-to-back captions
    never share a frame and timing does not depend on floating-point timestamps.
    """
    parts = []
    for i, c in enumerate(captions):
        first, end = frame_range(c, fps)
        if end <= first:
            continue
        for j in range(len(c.lines)):
            y = c.first_y + j * c.step
            parts.append(
                f"drawtext=fontfile={font}:textfile=cap{i}_{j}.txt:expansion=none"
                f":fontsize={c.size}:fontcolor=white:borderw={BORDER_W}:bordercolor=black@0.8"
                f":box=1:boxcolor=black@0.45:boxborderw={BOX_BORDER_W}"
                # y_align=font: y is the font's ascender line, not each line's tallest glyph, so
                # lines keep even spacing ("server" is not raised) and match the app preview.
                f":x=(w-text_w)/2:y={y}:y_align=font:enable='gte(n,{first})*lt(n,{end})'"
            )
    return ",".join(parts)


def resolve_font() -> Path:
    configured = settings.caption_font_path
    for candidate in ([configured] if configured else []) + list(FONT_CANDIDATES):
        path = Path(candidate)
        if path.is_file():
            return path
    raise CaptionFontError("No caption font is installed on the render worker.")


def write_inputs(workdir: Path, captions: Sequence[RenderedCaption], font: Path) -> None:
    """Write line files and copy *font* into *workdir* (FFmpeg's working directory)."""
    if not captions:
        return
    shutil.copyfile(font, workdir / "font.ttf")
    for name, line in line_files(captions):
        (workdir / name).write_text(line, encoding="utf-8")
