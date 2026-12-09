"""Synthetic_Reference fixtures for Requirement 23 (measurement accuracy).

Builds short H.264/AAC videos with ffmpeg whose style values are known in advance, plus a
`known.json` beside each `ref.mp4` giving the values `mobile/integration_test/style_accuracy_test.dart`
(task 14.4) should measure, within the Requirement 23 tolerances.

Usage (from the repo root or anywhere):
    "backend\\.venv\\Scripts\\python.exe" scripts\\make_style_fixtures.py [--out D:\\storyforge\\style_fixtures] [--only NAME]

Requires ffmpeg (gyan.dev full build; drawtext/libfreetype, xfade) on PATH. No network, no
randomness: timings, colours and sizes are constants and the only noise source has a fixed seed,
so the same ffmpeg build reproduces the same `ref.mp4`. `--list` prints the fixture names.

Design notes (see .kiro/specs/reference-style-edit/{requirements,design}.md Requirement 23 and
`mobile/packages/media_engine/android/.../ReferenceAnalyzer.kt` and its measurers):

- A "speaker" shot is simulated with a plain coloured background plus a drawn face: a flesh-toned
  oval with two eyes and a mouth, roughly centred, big enough for ML Kit's face detector. This is
  a best-effort stand-in: ML Kit's face detector is trained on photographic faces and is not
  guaranteed to fire reliably on an ffmpeg-drawn cartoon. The script accepts
  `--face-source PATH` to use a real owned clip (one face, centred, in frame) as the speaker
  plate instead. Face detection matters most for `punch_in` and `framing_fit`, and also for
  every fixture where pictures or the colour look are measured over Speaker_Shots. Without
  `--face-source` every speaker fixture uses the drawn face and `known.json` carries
  `"face_stand_in": true`, so the accuracy test can treat face-dependent fields as best-effort.
- Speech is stood in with synthetic tone bursts (not real speech), long enough and loud enough
  to pass `AudioStyleMeter`'s speech-likeness test (runs of above-threshold loudness separated by
  silence), with pauses of a known length for the Kept_Pause/Pace dimension.
- Subtitles are drawn with `drawtext` using the bundled subtitle fonts
  (`mobile/packages/media_engine/fonts`) or Windows' Nirmala UI for Devanagari, sized and
  positioned like each `SubtitleLook` preset: font, text colour, uppercase, words per chunk,
  outline, rectangular box. Styles with a highlight or a pop/bounce word effect are drawn word
  by word, one step per word: the spoken word in the highlight colour, a growing karaoke fill,
  a fixed keyword, the active word 1.3x taller (pop) or lifted by 0.6 of the font size (bounce).
  3D depth is stacked copies shifted by 2% of the font size, as SubtitleLook.kt draws it; the
  gradient is two colours split across the glyph height. Typewriter reveal, emoji, speaker
  names, bilingual lines, the rounded bubble and a highlight in the text's own colour (kinetic)
  are NOT drawn. `known.json` lists only the drawn features and names the missing ones in
  `subtitle_look.not_rendered`.
- Transitions use `xfade` between colour-coded shots: fade (cross-dissolve), fadeblack,
  fadewhite, slideleft (slide/push), a zoom-through (zoom, a custom xfade), a 0.2 s fadewhite (flash) and circleopen
  (an "other" kind). Each transition is centred on its Shot_Boundary.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

FFMPEG = shutil.which("ffmpeg") or "ffmpeg"
FFPROBE = shutil.which("ffprobe") or "ffprobe"

REPO_ROOT = Path(__file__).resolve().parents[2]
FONTS_DIR = REPO_ROOT / "storyforge-ai-studio" / "mobile" / "packages" / "media_engine" / "fonts"
DEFAULT_OUT = Path("D:/storyforge/style_fixtures")

# Bundled fonts (see subtitle_look.dart SubtitleFont). System font covers Devanagari via Windows.
FONT_MONTSERRAT = FONTS_DIR / "Montserrat-Black.ttf"
FONT_LUCKIEST = FONTS_DIR / "LuckiestGuy-Regular.ttf"
FONT_BEBAS = FONTS_DIR / "BebasNeue-Regular.ttf"
FONT_COURIER = FONTS_DIR / "CourierPrime-Bold.ttf"
FONT_SYSTEM_LATIN = Path(r"C:\Windows\Fonts\arialbd.ttf")
FONT_SYSTEM_DEVANAGARI = Path(r"C:\Windows\Fonts\Nirmala.ttc")

VERTICAL = (1080, 1920)
LANDSCAPE = (1920, 1080)

FPS = 30

# Length of a flash transition (a quick pass through white), under TransitionDetector's 0.25 s.
FLASH_S = 0.2


def esc(path: Path) -> str:
    """Escapes a filesystem path for use inside an ffmpeg filtergraph fontfile= value."""
    s = str(path).replace("\\", "/")
    return s.replace(":", "\\:")


def drawtext_escape(text: str) -> str:
    """Escapes literal text for drawtext's text= option."""
    return text.replace("\\", "\\\\").replace(":", "\\:").replace("'", "\u2019").replace("%", "\\%")


# ---------------------------------------------------------------------------
# Low-level ffmpeg helpers
# ---------------------------------------------------------------------------


def run_ffmpeg(args: list[str], *, cwd: Path | None = None) -> None:
    cmd = [FFMPEG, "-y", "-hide_banner", "-loglevel", "error", "-nostdin"] + args
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(
            "ffmpeg failed:\n  " + " ".join(cmd) + "\n--- stderr ---\n" + proc.stderr[-4000:]
        )


def face_plate_filter(w: int, h: int, out_label: str, skin: str = "0xC68863", bg: str = "0x2B2F36") -> str:
    """A flat background with a crude drawn face (head block, two eyes, a mouth), roughly
    centred and sized like a sit-down talking-head shot, ending at `[out_label]`. Best-effort
    ML Kit stand-in; see module docstring. `drawbox` has no ellipse, so the head is a soft block;
    it gives deterministic, high-contrast eye/mouth features but is not guaranteed to be found
    by ML Kit's photographic face detector (`known.json` for these fixtures sets
    `"face_stand_in": true`). Coordinates are fractions of (w, h) baked in as literal pixels.
    """
    cx, cy = w // 2, int(h * 0.42)
    head_w, head_h = int(w * 0.30), int(h * 0.34)
    eye_dx, eye_dy = int(head_w * 0.22), int(head_h * 0.12)
    eye_r = max(4, int(head_w * 0.045))
    mouth_w, mouth_h = int(head_w * 0.32), int(head_h * 0.10)
    chain = f"color=c={bg}:s={w}x{h}:r={FPS}[bg]"
    chain += (
        f";[bg]drawbox=x={cx - head_w // 2}:y={cy - head_h // 2}:w={head_w}:h={head_h}:"
        f"color={skin}:t=fill[head]"
    )
    chain += (
        f";[head]drawbox=x={cx - eye_dx - eye_r}:y={cy - eye_dy - eye_r}:w={eye_r * 2}:h={eye_r * 2}:"
        f"color=0x1A1A1A:t=fill[eyeL]"
    )
    chain += (
        f";[eyeL]drawbox=x={cx + eye_dx - eye_r}:y={cy - eye_dy - eye_r}:w={eye_r * 2}:h={eye_r * 2}:"
        f"color=0x1A1A1A:t=fill[eyeR]"
    )
    chain += (
        f";[eyeR]drawbox=x={cx - mouth_w // 2}:y={cy + int(head_h * 0.26)}:w={mouth_w}:h={mouth_h}:"
        f"color=0x7A3B3B:t=fill[{out_label}]"
    )
    return chain


# ---------------------------------------------------------------------------
# Fixture spec
# ---------------------------------------------------------------------------


@dataclass
class Fixture:
    name: str
    build: Callable[[Path, "Fixture"], None]
    known: dict
    note: str = ""


FIXTURES: list[Fixture] = []


def fixture(name: str, known: dict, note: str = ""):
    def deco(fn: Callable[[Path, Fixture], None]):
        FIXTURES.append(Fixture(name, fn, known, note))
        return fn

    return deco


# ---------------------------------------------------------------------------
# Shared building blocks
# ---------------------------------------------------------------------------


def tone_track(
    *,
    total_s: float,
    speech_spans: list[tuple[float, float]],
    freq: int = 220,
    music: bool = False,
    music_db: float = -22.0,
    duck: bool = False,
) -> str:
    """Builds an audio filter chain producing a stereo AAC-ready track: tone bursts during
    [speech_spans] (speech stand-in), silence elsewhere, optionally a steady or ducked music bed.
    Returns a filter_complex fragment ending in [aout]. Segments are concatenated in strict time
    order (speech spans must be sorted and non-overlapping).
    """
    segs: list[str] = []
    labels: list[str] = []
    cur = 0.0
    idx = 0
    for (s0, s1) in speech_spans:
        if s0 > cur + 1e-6:
            lbl = f"sil{idx}"
            segs.append(f"aevalsrc=0:d={s0 - cur:.3f}:s=48000[{lbl}]")
            labels.append(lbl)
            idx += 1
        lbl = f"tone{idx}"
        segs.append(f"sine=f={freq}:d={s1 - s0:.3f}:r=48000,volume=0.6[{lbl}]")
        labels.append(lbl)
        idx += 1
        cur = s1
    if cur < total_s - 1e-6:
        lbl = f"sil{idx}"
        segs.append(f"aevalsrc=0:d={total_s - cur:.3f}:s=48000[{lbl}]")
        labels.append(lbl)
        idx += 1
    concat_in = "".join(f"[{l}]" for l in labels)
    chain = ";".join(segs) + f";{concat_in}concat=n={len(labels)}:v=0:a=1[speechm]"
    chain += ";[speechm]pan=stereo|c0=c0|c1=c0[speech0]"
    if not music:
        return chain + ";[speech0]anull[aout]"
    # The music bed needs real energy above ~4kHz (AudioStyleMeter's high-pass band) so the
    # ducking test -- comparing that band's loudness in the gaps against under speech -- has
    # something to measure. A single low tone alone would never show a measurable duck.
    bed = (
        f"sine=f=110:d={total_s:.3f}:r=48000,volume={10 ** (music_db / 20):.5f}[bedlo];"
        f"anoisesrc=d={total_s:.3f}:c=pink:r=48000:seed=1923,volume={10 ** ((music_db + 6) / 20):.5f}[bedhi];"
        f"[bedlo][bedhi]amix=inputs=2:duration=first:weights=1 1[bed0m]"
    )
    chain += ";" + bed + ";[bed0m]pan=stereo|c0=c0|c1=c0[bed0]"
    if duck:
        # A filtergraph label can feed only one filter, so split the speech signal: one copy
        # keys the ducking, the other copy is what actually plays.
        chain += ";[speech0]asplit=2[speechKey][speechPlay]"
        chain += ";[bed0][speechKey]sidechaincompress=threshold=0.02:ratio=8:attack=40:release=300[bedduck]"
        chain += ";[speechPlay][bedduck]amix=inputs=2:duration=first:weights=1 1[aout]"
    else:
        chain += ";[speech0][bed0]amix=inputs=2:duration=first:weights=1 1[aout]"
    return chain


def speech_spans_for_pace(total_s: float, keep_s: float, speak_s: float = 1.6) -> list[tuple[float, float]]:
    """Alternating speech/pause spans: [speak_s] of tone, then [keep_s] of pause, repeated to
    fill [total_s]. keep_s matches a Pace's keepS (Requirement 23.5 / Pace enum in edit_settings.dart).
    """
    spans = []
    t = 0.0
    while t < total_s - 0.5:
        s1 = min(total_s, t + speak_s)
        spans.append((t, s1))
        t = s1 + keep_s
    return spans


def finalize(
    video_filter: str,
    audio_chain: str,
    out: Path,
    *,
    duration_s: float,
    size: tuple[int, int],
    extra_input_args: list[str] | None = None,
) -> None:
    """[extra_input_args] are `-i`-style arguments (as a flat arg list, e.g.
    `["-i", str(path)]`) for filters that read a real file (e.g. `--face-source`); those inputs
    are then referenced in [video_filter] as `[0:v]`, `[1:v]`, etc.
    """
    out.parent.mkdir(parents=True, exist_ok=True)
    args: list[str] = list(extra_input_args or [])
    fc = f"{video_filter};{audio_chain}"
    # Word-by-word subtitles make long graphs; Windows caps a command line at 32k characters,
    # so the graph is read from a file (`-/filter_complex`, ffmpeg 7+).
    graph = out.parent / (out.stem + ".filter.txt")
    graph.write_text(fc, encoding="utf-8")
    args += [
        "-/filter_complex", str(graph),
        "-map", "[vout]",
        "-map", "[aout]",
        "-t", f"{duration_s:.3f}",
        "-r", str(FPS),
        "-pix_fmt", "yuv420p",
        "-c:v", "libx264", "-profile:v", "high", "-level", "4.0", "-crf", "20",
        "-c:a", "aac", "-b:a", "128k", "-ar", "48000", "-ac", "2",
        "-movflags", "+faststart",
        str(out),
    ]
    try:
        run_ffmpeg(args)
    finally:
        graph.unlink(missing_ok=True)


def write_known(dirpath: Path, data: dict) -> None:
    dirpath.mkdir(parents=True, exist_ok=True)
    (dirpath / "known.json").write_text(json.dumps(data, indent=2, sort_keys=False), encoding="utf-8")

# ---------------------------------------------------------------------------
# Subtitle drawing
# ---------------------------------------------------------------------------

# One SubtitleStyle -> known measurable Subtitle_Features, matching presetLook() in
# subtitle_look.dart. Colours are 0xAARRGGBB; here we only need RRGGBB for drawtext plus the
# opaque ARGB for known.json (consumers compare channel-by-channel within 30 of 255 tolerance).
SUBTITLE_PRESETS: dict[str, dict] = {
    "boldWhite": dict(text="FFFFFF", highlight=None, box="none", outline=False, uppercase=False,
                       highlight_mode="none", words=3, font="system"),
    "highlight": dict(text="FFFFFF", highlight="FFD43B", box="none", outline=False, uppercase=False,
                       highlight_mode="spoken", words=3, font="system"),
    "boxed": dict(text="FFFFFF", highlight=None, box="block", outline=False, uppercase=False,
                  highlight_mode="none", words=3, font="system"),
    "minimal": dict(text="FFFFFF", highlight=None, box="none", outline=False, uppercase=False,
                    highlight_mode="none", words=3, font="system"),
    "hormozi": dict(text="FFFFFF", highlight="2BE34A", box="none", outline=True, uppercase=True,
                     highlight_mode="spoken", words=3, font="montserratBlack"),
    "minimalClean": dict(text="FFFFFF", highlight=None, box="block", outline=False, uppercase=False,
                          highlight_mode="none", words=3, font="system"),
    "karaoke": dict(text="FFFFFF", highlight="FFD43B", box="none", outline=True, uppercase=False,
                     highlight_mode="karaoke", words=3, font="system"),
    "mrBeast": dict(text="FFFFFF", highlight="FFE600", box="none", outline=True, uppercase=True,
                     highlight_mode="spoken", words=2, font="luckiestGuy"),
    "cinematic": dict(text="F3EEE3", highlight=None, box="none", outline=False, uppercase=True,
                       highlight_mode="none", words=3, font="bebasNeue"),
    "kinetic": dict(text="FFFFFF", highlight="FFFFFF", box="none", outline=True, uppercase=True,
                     highlight_mode="spoken", words=1, font="montserratBlack"),
    "keywordHighlight": dict(text="FFFFFF", highlight="FFD43B", box="none", outline=False, uppercase=False,
                              highlight_mode="keywords", words=3, font="system"),
    "bubbleBox": dict(text="141414", highlight="E8590C", box="bubble", outline=False, uppercase=False,
                       highlight_mode="spoken", words=3, font="system"),
    "typewriter": dict(text="FFFFFF", highlight=None, box="block", outline=False, uppercase=False,
                        highlight_mode="none", words=3, font="courierPrime"),
    "speakerBased": dict(text="FFFFFF", highlight=None, box="none", outline=False, uppercase=False,
                          highlight_mode="none", words=3, font="system", speaker=True),
    "bounce": dict(text="FFFFFF", highlight="4DD4FF", box="none", outline=True, uppercase=True,
                    highlight_mode="spoken", words=3, font="luckiestGuy"),
    "emoji": dict(text="FFFFFF", highlight=None, box="none", outline=False, uppercase=False,
                   highlight_mode="none", words=3, font="system", emoji=True),
    "gradient": dict(text="FFE259", highlight=None, box="none", outline=True, uppercase=True,
                      highlight_mode="none", words=3, font="montserratBlack", gradient=True),
    "threeD": dict(text="FFF4D6", highlight="FFC21A", box="none", outline=False, uppercase=True,
                    highlight_mode="spoken", words=3, font="luckiestGuy", depth=True),
    "bilingual": dict(text="FFFFFF", highlight=None, box="none", outline=False, uppercase=False,
                       highlight_mode="none", words=3, font="system", bilingual=True),
}

FONT_FOR_CLASS = {
    "system": FONT_SYSTEM_LATIN,
    "montserratBlack": FONT_MONTSERRAT,
    "luckiestGuy": FONT_LUCKIEST,
    "bebasNeue": FONT_BEBAS,
    "courierPrime": FONT_COURIER,
}

LATIN_WORDS = ["This", "video", "shows", "the", "style", "test", "fixture", "words", "on", "screen", "now"]
DEVANAGARI_WORDS = ["यह", "वीडियो", "शैली", "परीक्षण", "शब्द", "दिखाता", "है", "अभी", "स्क्रीन", "पर"]


def chunk(words: list[str], size: int) -> list[str]:
    return [" ".join(words[i:i + size]) for i in range(0, len(words), size)]


SUBTITLE_EFFECTS = {"hormozi": "pop", "mrBeast": "pop", "kinetic": "bounce", "bounce": "bounce",
                    "typewriter": "typewriter"}

_WIDTHS: dict[tuple[str, int, str], int] = {}


def text_width(font_file: Path, size: int, text: str) -> int:
    """Ink width in px of [text] as drawtext draws it, measured once with ffmpeg's bbox filter from the pen position
    (no Pillow needed). Used to place single words of a line."""
    key = (str(font_file), size, text)
    if key in _WIDTHS:
        return _WIDTHS[key]
    vf = (
        f"drawtext=fontfile='{esc(font_file)}':text='{drawtext_escape(text)}':fontcolor=white:"
        f"fontsize={size}:x=100:y=100,bbox=min_val=100"
    )
    proc = subprocess.run(
        [FFMPEG, "-hide_banner", "-nostdin", "-f", "lavfi", "-i", "color=black:s=3000x400:d=1:r=5",
         "-vf", vf, "-frames:v", "3", "-f", "null", "-"],
        capture_output=True, text=True, check=False,
    )
    found = re.findall(r"x1:(\d+) x2:(\d+)", proc.stderr)
    if not found:
        raise RuntimeError("could not measure text width:\n" + proc.stderr[-1500:])
    _WIDTHS[key] = int(found[-1][1]) - 100 + 1
    return _WIDTHS[key]


def subtitle_drawtext_chain(
    *,
    preset_key: str,
    total_s: float,
    in_label: str,
    out_label: str,
    frame_h: int,
    devanagari: bool = False,
    uppercase_override: bool | None = None,
    words_override: int | None = None,
) -> tuple[str, dict]:
    """One `drawtext` per subtitle chunk, each shown for a fixed window, in the lower third of
    the frame (`SUBTITLE_MIN_CY` in TextAnalysis.kt: centre at or below 0.5 of the frame height,
    changing at least every 2s per `SUBTITLE_MAX_S`). Returns a filter chain fragment.
    """
    p = SUBTITLE_PRESETS[preset_key]
    words_per_chunk = words_override if words_override is not None else p["words"]
    uppercase = p["uppercase"] if uppercase_override is None else uppercase_override
    words = DEVANAGARI_WORDS if devanagari else LATIN_WORDS
    chunks = chunk(words, words_per_chunk)
    window_s = 1.2
    # Repeat the chunk list to fill the duration, changing every window_s (< SUBTITLE_MAX_S=2.0).
    n_windows = max(1, int(total_s / window_s))
    font_file = FONT_FOR_CLASS[p["font"]] if not devanagari else FONT_SYSTEM_DEVANAGARI
    font_size = max(28, int(frame_h * 0.045))
    text_colour = p["text"]
    # Box colours follow presetLook(): white bubble, soft bar for minimalClean, dark otherwise.
    box_rgb, box_alpha = {"bubbleBox": ("FFFFFF", 1.0), "minimalClean": ("000000", 0.40)}.get(
        preset_key, ("000000", 0.75))
    centre_y_frac = 0.80  # lower frame, cy >= 0.5
    y_expr = f"(h*{centre_y_frac:.3f})-(text_h/2)"
    hl_mode = p["highlight_mode"]
    fx = SUBTITLE_EFFECTS.get(preset_key)
    fx_drawn = fx in ("pop", "bounce")
    hl_colour = p["highlight"]
    # A highlight in the text's own colour cannot be told apart (kinetic): nothing to measure.
    hl_drawn = hl_mode != "none" and hl_colour is not None and hl_colour != text_colour
    # 3D depth as SubtitleLook.kt draws it: `depth` copies in the depth colour, each shifted
    # down-right by 2% of the font size (mrBeast 3 layers, threeD 6).
    depth_layers, depth_rgb = {"mrBeast": (3, "1A1A1A"), "threeD": (6, "7A2E0E")}.get(preset_key, (0, ""))
    depth_step = max(1, round(0.02 * font_size))
    gradient = p.get("gradient")
    border_opt = ":borderw=4:bordercolor=0x000000" if p["outline"] else ""
    box_opt = ""
    if p["box"] != "none":
        box_opt = f":box=1:boxcolor=0x{box_rgb}@{box_alpha:.2f}:boxborderw=14"
    pop_size = int(font_size * 1.3)  # POP_RATIO in TextAnalysis.kt is 1.2
    space_w = max(int(font_size * 0.25),
                  text_width(font_file, font_size, "I I") - 2 * text_width(font_file, font_size, "I"))
    bounce_px = int(font_size * 0.6)
    chain = f"[{in_label}]null[sub0]"
    last = "sub0"
    n_lbl = 0

    def nxt() -> str:
        nonlocal n_lbl
        n_lbl += 1
        return f"s{n_lbl}"

    def dt(src: str, text: str, size: int, colour: str, x: str, y: str, extra: str, en: str) -> tuple[str, str]:
        dst = nxt()
        return (
            f";[{src}]drawtext=fontfile='{esc(font_file)}':text='{drawtext_escape(text)}':"
            f"fontcolor=0x{colour}:fontsize={size}:x={x}:y={y}{extra}:enable='{en}'[{dst}]",
            dst,
        )

    for i in range(n_windows):
        c = chunks[i % len(chunks)]
        shown = c.upper() if (uppercase and not devanagari) else c
        ws = shown.split(" ")
        n = len(ws)
        t0 = i * window_s
        t1 = min(total_s, t0 + window_s)
        per_word = hl_drawn or fx_drawn
        steps = max(n, 3) if (per_word and hl_mode != "keywords") else 1
        for s in range(steps):
            a = t0 + s * (t1 - t0) / steps
            b = t0 + (s + 1) * (t1 - t0) / steps
            # Half-open windows: a frame on a boundary shows exactly one step.
            en = f"between(t,{a:.3f},{b - 0.001:.3f})"
            if not per_word:
                if gradient:
                    sp, top = nxt(), nxt()
                    band = int(font_size * 0.62)
                    chain += f";[{last}]split[{sp}a][{sp}b]"
                    seg, bot = dt(f"{sp}a", shown, font_size, "FF6A3D", "(w-text_w)/2", y_expr, border_opt, en)
                    chain += seg
                    seg, topd = dt(f"{sp}b", shown, font_size, text_colour, "(w-text_w)/2", y_expr, border_opt, en)
                    chain += seg
                    chain += f";[{topd}]crop=iw:{band}:0:ih*{centre_y_frac}-{band}[{top}]"
                    nl = nxt()
                    chain += f";[{bot}][{top}]overlay=0:H*{centre_y_frac}-{band}:enable='{en}'[{nl}]"
                    last = nl
                    continue
                for d in range(depth_layers, 0, -1):
                    o = d * depth_step
                    seg, last = dt(last, shown, font_size, depth_rgb, f"(w-text_w)/2+{o}", f"{y_expr}+{o}", "", en)
                    chain += seg
                seg, last = dt(last, shown, font_size, text_colour, "(w-text_w)/2", y_expr, box_opt + border_opt, en)
                chain += seg
                continue
            active = s % n
            # Lay the words out left to right at their drawn size, so a popped word pushes its
            # neighbours aside instead of overlapping them.
            sizes = [pop_size if (fx == "pop" and k == active and (n > 1 or s == 1)) else font_size
                     for k in range(n)]
            xs, cur = [], 0
            for k, word in enumerate(ws):
                xs.append(cur)
                cur += text_width(font_file, sizes[k], word) + space_w
            total_w = cur - space_w
            if box_opt:
                # The box behind the whole line, drawn with invisible text; the words go on top.
                seg, last = dt(last, shown, font_size, f"{text_colour}@0.0", "(w-text_w)/2", y_expr, box_opt, en)
                chain += seg
            for k, word in enumerate(ws):
                colour = text_colour
                if hl_mode == "spoken" and k == active and (n > 1 or s == 1):
                    colour = hl_colour
                elif hl_mode == "karaoke" and k <= min(s, n - 1):
                    colour = hl_colour
                elif hl_mode == "keywords" and k == min(1, n - 1):
                    colour = hl_colour
                size = font_size
                dy = ""
                is_fx = fx_drawn and k == active and (n > 1 or s == 1)
                if is_fx and fx == "pop":
                    size = pop_size
                if is_fx and fx == "bounce":
                    dy = f"-{bounce_px}"
                x = f"(w-{total_w})/2+{xs[k]}"
                # Font metrics, not the word's own ink, so words share one baseline.
                # y_align=baseline: y is the baseline, so all words of a line share it.
                word_y = f"(h*{centre_y_frac:.3f})+{round(size * 0.36)}"
                for d in range(depth_layers, 0, -1):
                    o = d * depth_step
                    seg, last = dt(last, word, size, depth_rgb, f"{x}+{o}", f"{word_y}{dy}+{o}", ":y_align=baseline", en)
                    chain += seg
                seg, last = dt(last, word, size, colour, x, f"{word_y}{dy}", border_opt + ":y_align=baseline", en)
                chain += seg
    chain += f";[{last}]null[{out_label}]"
    # drawtext draws a flat colour with a rectangular box, so these are not drawn: the rounded
    # bubble, typewriter reveal, emoji, speaker names, second language line. The rest is drawn
    # word by word (highlight, pop, bounce), as stacked copies (depth) or as two clipped
    # layers (gradient). They are listed in `not_rendered`.
    not_rendered = []
    if hl_mode != "none" and not hl_drawn:
        # kinetic: the spoken word is drawn in the text's own colour, so it cannot be seen.
        not_rendered.append(f"highlight_mode={hl_mode}")
    if p["box"] == "bubble":
        not_rendered.append("box=bubble (drawn as a rectangular block)")
    for flag in ("emoji", "speaker", "bilingual"):
        if p.get(flag):
            not_rendered.append(flag)
    if fx and not fx_drawn:
        not_rendered.append(f"effect={fx}")
    # In the app the outline is drawn 0.16 x font size wide (0.08 outwards) and the depth copies
    # reach layers x 0.02 x font size (mrBeast 0.06), so the depth sits under the outline and
    # cannot be seen. The fixture keeps has_depth true (the style has it) but it is not measurable.
    if depth_layers > 0 and p["outline"] and depth_layers * 0.02 <= 0.08:
        not_rendered.append("depth=hidden under the outline, as in the app")
    return chain, {
        "preset": preset_key,
        "words_per_chunk": words_per_chunk,
        "uppercase": None if devanagari else bool(uppercase),
        "box": "none" if p["box"] == "none" else "block",
        "box_color_argb": None if p["box"] == "none" else f"{round(box_alpha * 255):02X}{box_rgb}",
        "has_outline": bool(p["outline"]),
        "highlight_mode": hl_mode if hl_drawn else "none",
        "effect": fx if fx_drawn else "none",
        "has_gradient": bool(gradient),
        "has_depth": depth_layers > 0,
        "centre_x": 0.5,
        "centre_y": centre_y_frac,
        "font_size_frac": round(font_size / frame_h, 4),
        "text_color_argb": f"FF{text_colour}",
        "script": "devanagari" if devanagari else "latin",
        "font_class": "system" if devanagari else p["font"],
        "not_rendered": not_rendered,
    }

def headline_drawtext(total_s_on_screen: float, frame_w: int, frame_h: int, in_label: str, out_label: str) -> str:
    """A static headline in the upper frame, starting at t=0, shown for [total_s_on_screen]
    (Requirement 23.10 / `HEADLINE_WINDOW_S`=3s start, `STATIC_MIN_S`=1.5s minimum).
    """
    font_size = max(36, int(frame_h * 0.06))
    y_expr = "(h*0.18)-(text_h/2)"
    return (
        f"[{in_label}]drawtext=fontfile='{esc(FONT_MONTSERRAT)}':text='{drawtext_escape('BREAKING STYLE TEST')}':"
        f"fontcolor=0xFFFFFF:fontsize={font_size}:x=(w-text_w)/2:y={y_expr}:"
        f"box=1:boxcolor=0x000000@0.5:boxborderw=10:"
        f"enable='between(t,0,{total_s_on_screen:.3f})'[{out_label}]"
    )


# ---------------------------------------------------------------------------
# Colour grade
# ---------------------------------------------------------------------------


def colour_grade_filter(in_label: str, out_label: str, *, brightness: float, contrast: float,
                         saturation: float, warmth: float) -> str:
    """`eq` for brightness/contrast/saturation plus `colorbalance` for warmth (push red up and
    blue down for warm, the opposite for cool). `eq`'s brightness is additive (-1..1 here mapped
    from the 0..1 Look_Measure's offset from a 0.5 baseline); contrast and saturation are ratios.
    """
    b = brightness - 0.5
    rb = warmth * 0.3
    bb = -warmth * 0.3
    return (
        f"[{in_label}]eq=brightness={b:.3f}:contrast={contrast:.3f}:saturation={saturation:.3f},"
        f"colorbalance=rs={rb:.3f}:rm={rb:.3f}:rh={rb:.3f}:bs={bb:.3f}:bm={bb:.3f}:bh={bb:.3f}[{out_label}]"
    )


# ---------------------------------------------------------------------------
# Shots and transitions
# ---------------------------------------------------------------------------

SHOT_COLOURS = ["0x3A5B8C", "0x8C5B3A", "0x3A8C5B", "0x8C3A5B", "0x5B3A8C", "0x8C8C3A"]


def coloured_shot(idx: int, w: int, h: int, d: float, out_label: str) -> str:
    colour = SHOT_COLOURS[idx % len(SHOT_COLOURS)]
    return f"color=c={colour}:s={w}x{h}:d={d:.3f}:r={FPS}[{out_label}]"


def textured_shot(idx: int, w: int, h: int, d: float, out_label: str) -> str:
    """A shot with structure: the shot colour plus nested boxes and an off-centre block that
    differ per shot. A flat colour cannot show a zoom or a slide (scaling or moving a flat
    picture changes nothing), so transitions that move the picture need this to be measurable."""
    colour = SHOT_COLOURS[idx % len(SHOT_COLOURS)]
    light = "white@0.85" if idx % 2 == 0 else "black@0.75"
    dark = "black@0.75" if idx % 2 == 0 else "white@0.85"
    k = idx % 3
    boxes = [
        f"drawbox=x=iw*0.08:y=ih*0.08:w=iw*0.84:h=ih*0.84:color={light}:t=iw*0.03",
        f"drawbox=x=iw*0.22:y=ih*0.22:w=iw*0.56:h=ih*0.56:color={dark}:t=iw*0.03",
        f"drawbox=x=iw*0.36:y=ih*0.36:w=iw*0.28:h=ih*0.28:color={light}:t=fill",
        f"drawbox=x=iw*{0.10 + 0.08 * k:.2f}:y=ih*{0.12 + 0.10 * k:.2f}:w=iw*0.14:h=ih*0.10:color={dark}:t=fill",
    ]
    return f"color=c={colour}:s={w}x{h}:d={d:.3f}:r={FPS}," + ",".join(boxes) + f"[{out_label}]"


def hard_cut_sequence(shot_lengths: list[float], w: int, h: int, out_label: str) -> str:
    labels = []
    chain_parts = []
    for i, d in enumerate(shot_lengths):
        lbl = f"shot{i}"
        chain_parts.append(coloured_shot(i, w, h, d, lbl))
        labels.append(lbl)
    concat_in = "".join(f"[{l}]" for l in labels)
    chain_parts.append(f"{concat_in}concat=n={len(labels)}:v=1:a=0[{out_label}]")
    return ";".join(chain_parts)


def transition_sequence(
    shot_lengths: list[float],
    kinds: list[str],
    w: int,
    h: int,
    out_label: str,
    transition_s: float = 0.6,
) -> str:
    """Chains `len(shot_lengths)` coloured shots with an `xfade` transition of [kinds[i]] between
    shot i and i+1 (len(kinds) == len(shot_lengths)-1). `shot_lengths[i]` is each shot's own
    length (not counting the overlap xfade consumes from the following clip -- each input clip
    is produced `transition_s` longer than its nominal length where it has a transition on
    either side, so the final concatenated duration matches `shot_lengths` exactly).
    `kinds` values: `cross_dissolve`, `fade_black`, `fade_white`, `slide_push`, `zoom`, `flash`,
    `other` (an xfade kind StoryForge does not classify as one of the five, e.g. `circleopen`), or
    `hard_cut`.
    """
    n = len(shot_lengths)
    assert len(kinds) == n - 1
    # Per-boundary duration: a flash is a short burst (TransitionDetector FLASH_MAX_S = 0.25 s).
    dur = [0.0 if k == "hard_cut" else (FLASH_S if k == "flash" else transition_s) for k in kinds]
    # Boundary i sits at sum(shot_lengths[:i+1]); its transition is centred there, taking half
    # its overlap from each neighbouring shot. So input clip i lasts
    # L_i + dur[i-1]/2 + dur[i]/2, the overlaps cancel the padding, and the output is exactly
    # sum(shot_lengths) long with every boundary where the shot lengths say.
    parts = []
    labels = []
    for i in range(n):
        d = shot_lengths[i] + (dur[i - 1] / 2 if i > 0 else 0.0) + (dur[i] / 2 if i < n - 1 else 0.0)
        lbl = f"shot{i}"
        parts.append(textured_shot(i, w, h, d, lbl))
        labels.append(lbl)
    cur = labels[0]
    boundary = 0.0
    for i in range(n - 1):
        kind = kinds[i]
        nxt = labels[i + 1]
        out_lbl = f"join{i}"
        boundary += shot_lengths[i]
        if kind == "hard_cut":
            parts.append(f"[{cur}][{nxt}]concat=n=2:v=1:a=0[{out_lbl}]")
            cur = out_lbl
            continue
        # "zoom" is a zoom-through: the outgoing picture scales up about the centre to 1.5x, then
        # the incoming picture settles down from 1.5x to 1x. (xfade's own `zoomin` mixes in
        # white and blur, which is not the kind of change a zoom transition is.)
        extra = ""
        if kind == "zoom":
            # xfade's P runs from 1 to 0, so q = 1 - P is the progress. a<n>/b<n>(x, y) read
            # plane n of the outgoing/incoming picture.
            q = "(1-P)"
            sa = f"(1+{q})"
            sb = f"(2-{q})"
            def pick(src: str, sc: str) -> str:
                xy = f"W/2+(X-W/2)/{sc},H/2+(Y-H/2)/{sc}"
                return f"if(eq(PLANE,0),{src}0({xy}),if(eq(PLANE,1),{src}1({xy}),{src}2({xy})))"
            zexpr = f"if(lt({q},0.5),{pick('a', sa)},{pick('b', sb)})"
            extra = f":expr='{zexpr}'"
        xfade_kind = {
            "cross_dissolve": "fade",
            "fade_black": "fadeblack",
            "fade_white": "fadewhite",
            "slide_push": "slideleft",
            "zoom": "zoomin",
            "flash": "fadewhite",
            "other": "circleopen",
        }[kind]
        offset_s = boundary - dur[i] / 2
        parts.append(
            f"[{cur}][{nxt}]xfade=transition={'custom' if kind == 'zoom' else xfade_kind}:"
            f"duration={dur[i]:.3f}:offset={offset_s:.3f}{extra}[{out_lbl}]"
        )
        cur = out_lbl
    parts.append(f"[{cur}]null[{out_label}]")
    return ";".join(parts)


# ---------------------------------------------------------------------------
# Fixture builders
# ---------------------------------------------------------------------------
#
# Each builder writes `<out_dir>/<name>/ref.mp4` and `<out_dir>/<name>/known.json`. `known.json`
# holds the Style_Dimension values the accuracy test should find, using the same field names and
# units as `StyleProfile` (mobile/lib/features/style/style_profile.dart), plus a top-level
# `requirements` list of the Requirement 23 clauses the fixture targets, and `shape`/`duration_s`.

OUT_DIR: Path = DEFAULT_OUT
FACE_SOURCE: Path | None = None


def face_video_filter(w: int, h: int, total_s: float, out_label: str, src: str = "0:v") -> tuple[str, list[str], bool]:
    """A single speaker shot of [total_s] seconds, [w]x[h]. Uses `--face-source` (scaled/cropped
    to size, read from filter label [src]) when given, else the drawn face stand-in. Returns
    (filter_fragment, extra_input_args, used_real_face).
    """
    if FACE_SOURCE is not None:
        extra = ["-stream_loop", "-1", "-i", str(FACE_SOURCE)]
        vf = (
            f"[{src}]scale={w}:{h}:force_original_aspect_ratio=increase,"
            f"crop={w}:{h},trim=duration={total_s:.3f},setsar=1,fps={FPS}[{out_label}]"
        )
        return vf, extra, True
    return face_plate_filter(w, h, out_label), [], False


def punch_in_face_filter(w: int, h: int, shot_s: float, strength: float, out_label: str) -> tuple[str, list[str], bool]:
    """Two speaker shots back to back: the same framing, then punched in by [strength] (the
    larger/smaller face-height ratio FaceMeter should measure). With the drawn face stand-in, the
    "punch-in" is simulated with `scale`+`crop` zoomed on the face centre.
    """
    if FACE_SOURCE is not None:
        extra = ["-stream_loop", "-1", "-i", str(FACE_SOURCE)]
        wide = (
            f"[0:v]split=2[srcA][srcB];"
            f"[srcA]scale={w}:{h}:force_original_aspect_ratio=increase,crop={w}:{h},"
            f"trim=duration={shot_s:.3f},setsar=1,fps={FPS}[wide]"
        )
        zw, zh = int(w / strength), int(h / strength)
        close = (
            f"[srcB]scale={w}:{h}:force_original_aspect_ratio=increase,crop={w}:{h},"
            f"crop={zw}:{zh}:(in_w-{zw})/2:(in_h-{zh})/2,scale={w}:{h},"
            f"trim=duration={shot_s:.3f},setsar=1,fps={FPS}[close]"
        )
        chain = f"{wide};{close};[wide][close]concat=n=2:v=1:a=0[{out_label}]"
        return chain, extra, True
    wide = face_plate_filter(w, h, "wide")
    zw, zh = int(w / strength), int(h / strength)
    close = face_plate_filter(w, h, "closeRaw")
    close += f";[closeRaw]crop={zw}:{zh}:(in_w-{zw})/2:(in_h-{zh})/2,scale={w}:{h},trim=duration={shot_s:.3f},setsar=1[close]"
    wide += f";[wide]trim=duration={shot_s:.3f},setsar=1[wideT]"
    chain = f"{wide};{close};[wideT][close]concat=n=2:v=1:a=0[{out_label}]"
    return chain, [], False


def build_simple(
    out_dir: Path,
    video_filter: str,
    extra_input_args: list[str],
    audio_chain: str,
    duration_s: float,
    size: tuple[int, int],
    known: dict,
) -> None:
    finalize(video_filter, audio_chain, out_dir / "ref.mp4", duration_s=duration_s, size=size,
             extra_input_args=extra_input_args)
    write_known(out_dir, known)


def shape_class_for(size: tuple[int, int]) -> str:
    w, h = size
    ratio = w / h
    if 0.50 <= ratio <= 0.60:
        return "vertical"
    if 1.60 <= ratio <= 1.90:
        return "landscape"
    return "other"


# ---- 1-2. Pacing: shots and average shot length, kept pauses / Pace --------------------------


def fx_pacing_natural(out_dir: Path):
    """4 hard-cut shots of 3 s each (avg 3.0 s) with speech paced for `Pace.natural` (keepS 0.35)."""
    size = VERTICAL
    total = 12.0
    vf = hard_cut_sequence([3.0, 3.0, 3.0, 3.0], *size, "vout")
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "pacing": {"avg_shot_length_s": 3.0, "median_kept_pause_s": 0.35, "pace": "natural"},
        "requirements": ["23.4", "23.5", "23.14"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


def fx_pacing_tight(out_dir: Path):
    """6 hard-cut shots of 2 s each (avg 2.0 s) with speech paced for `Pace.tight` (keepS 0.20)."""
    size = VERTICAL
    total = 12.0
    vf = hard_cut_sequence([2.0] * 6, *size, "vout")
    spans = speech_spans_for_pace(total, keep_s=0.20)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "pacing": {"avg_shot_length_s": 2.0, "median_kept_pause_s": 0.20, "pace": "tight"},
        "requirements": ["23.4", "23.5", "23.14"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


# ---- 3. Punch-ins and framing ------------------------------------------------------------------


def fx_punch_in(out_dir: Path):
    """A wide speaker shot then a punched-in speaker shot (face height ratio ~1.4, Requirement
    23.6/23.7). One Shot_Boundary, so transitions are Not_Measured (fewer than 4 boundaries,
    `ShotDetector.MIN_BOUNDARIES`); that is expected and is not this fixture's concern.
    """
    size = VERTICAL
    shot_s = 4.0
    total = shot_s * 2
    strength = 1.4
    vf, extra, real_face = punch_in_face_filter(*size, shot_s, strength, "vout")
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "zoom_framing": {"punch_in_rate": 1.0, "punch_in_strength": strength, "framing_class": "fill",
                          "face_x": 0.5, "face_y": 0.42},
        "face_stand_in": not real_face,
        "requirements": ["23.6", "23.7"],
    }
    build_simple(out_dir, vf, extra, af, total, size, known)


def fx_framing_fit(out_dir: Path):
    """A speaker shot letterboxed (pillarboxed) inside the frame -- `fit` framing
    (`ShotDetector.isFit`: bars on two opposite edges)."""
    size = VERTICAL
    total = 6.0
    w, h = size
    inner_w = int(w * 0.70)
    if FACE_SOURCE is not None:
        extra = ["-stream_loop", "-1", "-i", str(FACE_SOURCE)]
        vf = (
            f"color=c=0x101010:s={w}x{h}:d={total:.3f}:r={FPS}[barbg];"
            f"[0:v]scale={inner_w}:{h}:force_original_aspect_ratio=increase,crop={inner_w}:{h},"
            f"trim=duration={total:.3f},setsar=1,fps={FPS}[fg];"
            f"[barbg][fg]overlay=x=(W-w)/2:y=0:shortest=1[vout]"
        )
        real_face = True
    else:
        extra = []
        face = face_plate_filter(inner_w, h, "fg")
        vf = (
            f"color=c=0x101010:s={w}x{h}:d={total:.3f}:r={FPS}[barbg];{face};"
            f"[fg]trim=duration={total:.3f},setsar=1[fgT];"
            f"[barbg][fgT]overlay=x=(W-w)/2:y=0:shortest=1[vout]"
        )
        real_face = False
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "zoom_framing": {"framing_class": "fit"},
        "face_stand_in": not real_face,
        "requirements": ["23.7"],
    }
    build_simple(out_dir, vf, extra, af, total, size, known)


# ---- 4-5. Subtitles (19 styles x Latin, + Devanagari, + bilingual) -----------------------------


def fx_subtitle(out_dir: Path, preset_key: str, *, devanagari: bool = False):
    size = VERTICAL
    total = 8.0
    face, extra, _ = face_video_filter(*size, total, "base")
    sub_chain, info = subtitle_drawtext_chain(
        preset_key=preset_key, total_s=total, in_label="base", out_label="vout",
        frame_h=size[1], devanagari=devanagari,
    )
    vf = f"{face};{sub_chain}"
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "subtitle_look": {
            "has_subtitles": True,
            # The preset the fixture imitates. Only the features below are drawn, so the analyzer
            # may fairly choose any style with the same measurable features (Requirement 23.8).
            "target_style": preset_key,
            "words_per_chunk": info["words_per_chunk"],
            "uppercase": info["uppercase"],
            "script": info["script"],
            "box": info["box"],
            "box_color_argb": info["box_color_argb"],
            "has_outline": info["has_outline"],
            "highlight_mode": info["highlight_mode"],
            "effect": info["effect"],
            "has_gradient": info["has_gradient"],
            "has_depth": info["has_depth"],
            "centre_x": info["centre_x"],
            "centre_y": info["centre_y"],
            "font_size_frac": info["font_size_frac"],
            "text_color_argb": info["text_color_argb"],
            "font_class": info["font_class"],
            "not_rendered": info["not_rendered"],
        },
        "face_stand_in": FACE_SOURCE is None,
        "requirements": ["23.3", "23.8", "23.9"],
    }
    build_simple(out_dir, vf, extra, af, total, size, known)


# ---- 6. Headline --------------------------------------------------------------------------------


def fx_headline(out_dir: Path):
    """A static headline shown for 2.5 s starting at t=0 (Requirement 23.10: present, duration
    within +/-0.5s), over a plain speaker shot (no subtitles so headline/subtitle do not collide).
    """
    size = VERTICAL
    total = 8.0
    headline_s = 2.5
    face, extra, real_face = face_video_filter(*size, total, "base")
    head = headline_drawtext(headline_s, *size, "base", "vout")
    vf = f"{face};{head}"
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "headline": {"has_headline": True, "duration_s": headline_s, "has_key_point_text": False},
        "face_stand_in": not real_face,
        "requirements": ["23.10"],
    }
    build_simple(out_dir, vf, extra, af, total, size, known)


# ---- 7. Pictures: full-screen and card, at a known rate -----------------------------------------


def fx_pictures_full(out_dir: Path):
    """3 full-screen "picture" shots (flat colour, no face) of 2 s each, each preceded by an
    18 s speaker shot, over 60 s total => 3 pictures/min (Requirement 23.11).
    """
    size = VERTICAL
    total = 60.0
    n_pics_target = 3
    pic_s = 2.0
    face_s = (total - n_pics_target * pic_s) / n_pics_target  # 18.0s
    lengths = []
    kind_is_pic = []
    for _ in range(n_pics_target):
        lengths.append(face_s)
        kind_is_pic.append(False)
        lengths.append(pic_s)
        kind_is_pic.append(True)
    # Trim or pad the last shot so the total lands exactly on `total`.
    over = sum(lengths) - total
    lengths[-1] -= over
    parts = []
    labels = []
    real_face = FACE_SOURCE is not None
    n_speaker = sum(1 for k in kind_is_pic if not k)
    if real_face:
        parts.append("[0:v]split=" + str(n_speaker) + "".join(f"[fsrc{j}]" for j in range(n_speaker)))
    speaker_idx = 0
    for i, (d, is_pic) in enumerate(zip(lengths, kind_is_pic)):
        lbl = f"shot{i}"
        if is_pic:
            parts.append(f"color=c=0xB08D57:s={size[0]}x{size[1]}:d={d:.3f}:r={FPS}[{lbl}]")
        else:
            # The drawn face uses fixed internal labels, so give each copy its own prefix.
            f, _, _ = face_video_filter(*size, d, lbl, src=f"fsrc{speaker_idx}")
            if not real_face:
                f = f.replace("[bg]", f"[bg{i}]").replace("[head]", f"[head{i}]").replace(
                    "[eyeL]", f"[eyeL{i}]").replace("[eyeR]", f"[eyeR{i}]")
                f += f";[{lbl}]trim=duration={d:.3f},setpts=PTS-STARTPTS[{lbl}t]"
                lbl = f"{lbl}t"
            speaker_idx += 1
            parts.append(f)
        labels.append(lbl)
    vf = ";".join(parts) + ";" + "".join(f"[{l}]" for l in labels) + f"concat=n={len(labels)}:v=1:a=0[vout]"
    extra_args = ["-stream_loop", "-1", "-i", str(FACE_SOURCE)] if FACE_SOURCE is not None else []
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    n_pics = sum(1 for k in kind_is_pic if k)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "pictures": {"rate_per_min": n_pics / (total / 60.0), "median_on_screen_s": pic_s, "layout": "full"},
        "face_stand_in": not real_face,
        "requirements": ["23.11"],
    }
    build_simple(out_dir, vf, extra_args, af, total, size, known)


def fx_pictures_card(out_dir: Path):
    """A small rectangular "card" picture overlaid on a speaker shot for 2 s, twice in 30 s
    (4 pictures/min), card layout (Requirement 23.11).
    """
    size = VERTICAL
    w, h = size
    total = 30.0
    face, extra, real_face = face_video_filter(*size, total, "base")
    card_w, card_h = int(w * 0.5), int(h * 0.3)
    card_x, card_y = (w - card_w) // 2, int(h * 0.15)
    card = f"color=c=0xB08D57:s={card_w}x{card_h}:d=2.0:r={FPS}[card]"
    vf = (
        f"{face};{card};"
        f"[base][card]overlay=x={card_x}:y={card_y}:enable='between(t,6,8)+between(t,20,22)':shortest=0[vout]"
    )
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "pictures": {"rate_per_min": 2 / (total / 60.0), "median_on_screen_s": 2.0, "layout": "card"},
        "face_stand_in": not real_face,
        "requirements": ["23.11"],
    }
    build_simple(out_dir, vf, extra, af, total, size, known)


# ---- 8. Music: ducked and steady, at known levels ------------------------------------------------


def fx_music_steady(out_dir: Path):
    size = VERTICAL
    total = 20.0
    vf = coloured_shot(0, *size, total, "vout")
    spans = speech_spans_for_pace(total, keep_s=0.35)
    music_db = -18.0
    af = tone_track(total_s=total, speech_spans=spans, music=True, music_db=music_db, duck=False)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "music": {"has_music": True, "level_db": None, "duck_class": "steady", "duck_depth_db": 0.0},
        "music_note": "Bed set at %.0f dB (absolute); level_db relative to speech is not calibrated yet (null). Run analyzeReference once and record it." % music_db,
        "requirements": ["23.12"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


def fx_music_ducked(out_dir: Path):
    size = VERTICAL
    total = 20.0
    vf = coloured_shot(0, *size, total, "vout")
    spans = speech_spans_for_pace(total, keep_s=0.35)
    music_db = -14.0
    af = tone_track(total_s=total, speech_spans=spans, music=True, music_db=music_db, duck=True)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "music": {"has_music": True, "level_db": None, "duck_class": "ducked"},
        "music_note": "Bed set at %.0f dB (absolute); level_db relative to speech is not calibrated yet (null). Run analyzeReference once and record it." % music_db,
        "requirements": ["23.12"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


# ---- 9. Colour grade: known brightness, contrast, saturation, warmth -----------------------------


def fx_colour_grade(out_dir: Path):
    size = VERTICAL
    total = 8.0
    face, extra, real_face = face_video_filter(*size, total, "base")
    brightness, contrast, saturation, warmth = 0.62, 1.15, 1.2, 0.18
    grade = colour_grade_filter("base", "vout", brightness=brightness, contrast=contrast,
                                 saturation=saturation, warmth=warmth)
    vf = f"{face};{grade}"
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "colour_look": {"brightness": brightness, "contrast": contrast, "saturation": saturation, "warmth": warmth},
        "face_stand_in": not real_face,
        "requirements": ["23.13"],
        "note": "eq/colorbalance parameters are not numerically identical to LookMeter's exact "
                "brightness/contrast/saturation/warmth formulas; known.json gives the intended "
                "direction and rough magnitude. Re-check against a first analyzer run and adjust "
                "if outside tolerance.",
    }
    build_simple(out_dir, vf, extra, af, total, size, known)


# ---- 10. Shapes: vertical 9:16 and landscape 16:9 ------------------------------------------------


def fx_shape(out_dir: Path, size: tuple[int, int], name: str):
    total = 6.0
    face, extra, real_face = face_video_filter(*size, total, "vout")
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "format": {"shape_class": shape_class_for(size), "duration_s": total},
        "face_stand_in": not real_face,
        "requirements": ["23.14"],
    }
    build_simple(out_dir, face, extra, af, total, size, known)


# ---- 11. Transitions: one per kind, a mix, hard cuts only -----------------------------------------


def fx_transition_single(out_dir: Path, kind: str):
    size = VERTICAL
    shot_s = 2.0
    n_shots = 5
    total = shot_s * n_shots
    kinds = [kind] * (n_shots - 1)
    transition_s = 0.5
    vf = transition_sequence([shot_s] * n_shots, kinds, *size, "vout", transition_s=transition_s)
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    rates = {k: 0.0 for k in ["cross_dissolve", "fade_colour", "zoom", "slide_push", "flash"]}
    rate_key = "fade_colour" if kind in ("fade_black", "fade_white") else kind
    rates[rate_key] = 1.0
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "shot_boundaries_s": [shot_s * i for i in range(1, n_shots)],
        "transitions": {
            "rates": rates, "hard_cut_rate": 0.0,
            "median_duration_s": {rate_key: FLASH_S if kind == "flash" else transition_s},
        },
        "requirements": ["23.2", "23.15", "23.16"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


def fx_transition_mix(out_dir: Path):
    size = VERTICAL
    shot_s = 2.0
    n_shots = 7
    total = shot_s * n_shots
    kinds = ["cross_dissolve", "fade_black", "fade_white", "slide_push", "zoom", "flash"]
    transition_s = 0.5
    vf = transition_sequence([shot_s] * n_shots, kinds, *size, "vout", transition_s=transition_s)
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    share = 1.0 / len(kinds)
    rates = {"cross_dissolve": share, "fade_colour": share * 2, "zoom": share, "slide_push": share,
             "flash": share}
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "shot_boundaries_s": [shot_s * i for i in range(1, n_shots)],
        "boundary_kinds": kinds,
        "transitions": {
            "rates": rates, "hard_cut_rate": 0.0,
            "median_duration_s": {**{k: transition_s for k in ["cross_dissolve", "fade_colour", "zoom", "slide_push"]},
                                  "flash": FLASH_S},
        },
        "requirements": ["23.2", "23.15", "23.16"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


def fx_hard_cuts_only(out_dir: Path):
    size = VERTICAL
    shot_s = 2.0
    n_shots = 6
    total = shot_s * n_shots
    vf = hard_cut_sequence([shot_s] * n_shots, *size, "vout")
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "transitions": {
            "rates": {k: 0.0 for k in ["cross_dissolve", "fade_colour", "zoom", "slide_push", "flash"]},
            "hard_cut_rate": 1.0, "median_duration_s": {},
        },
        "requirements": ["23.2", "23.15"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


# ---- 12. Not-matched variants: other transition, animated text, camera move, sound effect --------


def fx_not_matched_other_transition(out_dir: Path):
    """A `circleopen` (iris) xfade transition, a kind StoryForge does not classify as one of the five
    (Requirement 23.17 / `TransitionDetector.KIND_OTHER`)."""
    size = VERTICAL
    shot_s = 2.0
    n_shots = 5
    total = shot_s * n_shots
    kinds = ["other"] * (n_shots - 1)
    vf = transition_sequence([shot_s] * n_shots, kinds, *size, "vout", transition_s=0.5)
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "not_matched": ["transition"],
        "requirements": ["23.17"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


def fx_not_matched_animated_text(out_dir: Path):
    """Static-style headline text that slides across the frame and grows (Requirement 23.17 /
    `TextAnalysis.isAnimated`: moves more than `MOVE_LIMIT` or scales more than `SCALE_LIMIT`)."""
    size = VERTICAL
    w, h = size
    total = 8.0
    face, extra, real_face = face_video_filter(*size, total, "base")
    font_size_expr = "48+40*min(t/6,1)"
    x_expr = "(w*0.05)+(w*0.7)*min(t/6,1)"
    vf = (
        f"{face};[base]drawtext=fontfile='{esc(FONT_MONTSERRAT)}':text='{drawtext_escape('MOVING TEXT')}':"
        f"fontcolor=0xFFFFFF:fontsize='{font_size_expr}':x='{x_expr}':y=(h*0.15):"
        f"enable='between(t,0,6)'[vout]"
    )
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "not_matched": ["animated_text"],
        "face_stand_in": not real_face,
        "requirements": ["23.17"],
    }
    build_simple(out_dir, vf, extra, af, total, size, known)


def fx_not_matched_camera_move(out_dir: Path):
    """A single shot that pans steadily for several seconds (Requirement 23.17 /
    `ShotDetector.hasCameraMove`: a whole-picture slide for at least `MOVE_RUN` consecutive
    sample pairs)."""
    size = VERTICAL
    w, h = size
    total = 6.0
    # The pan has to cross something: a flat colour looks the same however it moves. A textured
    # picture twice the frame width, panned one frame width in 5 s (about 1.3 thumbnail cells
    # per 0.2 s sample, inside the detector's +-3 cell search).
    big_w = w * 2
    vf = (
        textured_shot(0, big_w, h, total, "big") + ";"
        f"[big]crop={w}:{h}:x='(in_w-{w})*min(t/5,1)':y=0[vout]"
    )
    spans = speech_spans_for_pace(total, keep_s=0.35)
    af = tone_track(total_s=total, speech_spans=spans)
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "not_matched": ["camera_move"],
        "requirements": ["23.17"],
    }
    build_simple(out_dir, vf, [], af, total, size, known)


def fx_not_matched_sound_effect(out_dir: Path):
    """Hard cuts (>= 4 boundaries) each with a short loud hit at the cut (Requirement 23.17 /
    `AudioStyleMeter.hasSoundEffects`: a loud, brief peak around several Shot_Boundaries)."""
    size = VERTICAL
    shot_s = 2.0
    n_shots = 6
    total = shot_s * n_shots
    vf = hard_cut_sequence([shot_s] * n_shots, *size, "vout")
    boundaries = [shot_s * i for i in range(1, n_shots)]
    # Speech fills most of the timeline; short loud "hit" bursts are layered at each boundary.
    spans = speech_spans_for_pace(total, keep_s=0.2)
    base = tone_track(total_s=total, speech_spans=spans)
    hits = []
    hit_labels = []
    for i, b in enumerate(boundaries):
        lbl = f"hit{i}"
        hits.append(
            f"sine=f=1200:d=0.12:r=48000,volume=3.0,adelay={int(b * 1000)}|{int(b * 1000)},apad=whole_dur={total:.3f}[{lbl}m]"
        )
        hit_labels.append(lbl)
    # Re-wire base chain to expose [aout] under a new name, then mix in the hits.
    base_renamed = base.replace("[aout]", "[speechMixed]")
    chain = base_renamed
    for h_ in hits:
        chain += ";" + h_
    for lbl in hit_labels:
        chain += f";[{lbl}m]pan=stereo|c0=c0|c1=c0[{lbl}]"
    mix_inputs = "[speechMixed]" + "".join(f"[{l}]" for l in hit_labels)
    chain += f";{mix_inputs}amix=inputs={1 + len(hit_labels)}:duration=first:weights={'1 ' * (1 + len(hit_labels))}[aout]"
    known = {
        "shape": shape_class_for(size), "duration_s": total,
        "not_matched": ["sound_effect"],
        "requirements": ["23.17"],
    }
    build_simple(out_dir, vf, [], chain, total, size, known)


# ---------------------------------------------------------------------------
# Registry: (fixture directory name) -> builder
# ---------------------------------------------------------------------------

BUILDERS: dict[str, Callable[[Path], None]] = {
    "pacing_natural": fx_pacing_natural,
    "pacing_tight": fx_pacing_tight,
    "punch_in": fx_punch_in,
    "framing_fit": fx_framing_fit,
    "headline": fx_headline,
    "pictures_full": fx_pictures_full,
    "pictures_card": fx_pictures_card,
    "music_steady": fx_music_steady,
    "music_ducked": fx_music_ducked,
    "colour_grade": fx_colour_grade,
    "shape_vertical": lambda d: fx_shape(d, VERTICAL, "vertical"),
    "shape_landscape": lambda d: fx_shape(d, LANDSCAPE, "landscape"),
    "transition_cross_dissolve": lambda d: fx_transition_single(d, "cross_dissolve"),
    "transition_fade_black": lambda d: fx_transition_single(d, "fade_black"),
    "transition_fade_white": lambda d: fx_transition_single(d, "fade_white"),
    "transition_slide_push": lambda d: fx_transition_single(d, "slide_push"),
    "transition_zoom": lambda d: fx_transition_single(d, "zoom"),
    "transition_flash": lambda d: fx_transition_single(d, "flash"),
    "transition_mix": fx_transition_mix,
    "hard_cuts_only": fx_hard_cuts_only,
    "not_matched_other_transition": fx_not_matched_other_transition,
    "not_matched_animated_text": fx_not_matched_animated_text,
    "not_matched_camera_move": fx_not_matched_camera_move,
    "not_matched_sound_effect": fx_not_matched_sound_effect,
}

for _preset in SUBTITLE_PRESETS:
    BUILDERS[f"subtitle_{_preset}_latin"] = (lambda d, p=_preset: fx_subtitle(d, p, devanagari=False))
BUILDERS["subtitle_highlight_devanagari"] = (lambda d: fx_subtitle(d, "highlight", devanagari=True))
BUILDERS["subtitle_bilingual_devanagari"] = (lambda d: fx_subtitle(d, "bilingual", devanagari=True))


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main(argv: list[str] | None = None) -> int:
    global OUT_DIR, FACE_SOURCE
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="Output root directory.")
    parser.add_argument("--only", action="append", default=None,
                         help="Build only this fixture name (repeatable). Default: all.")
    parser.add_argument("--list", action="store_true", help="List fixture names and exit.")
    parser.add_argument("--face-source", type=Path, default=None,
                         help="A real, owned clip with one centred face, used as the speaker "
                              "plate for face-dependent fixtures instead of the drawn stand-in.")
    args = parser.parse_args(argv)

    if args.list:
        for name in sorted(BUILDERS):
            print(name)
        return 0

    OUT_DIR = args.out
    FACE_SOURCE = args.face_source
    if FACE_SOURCE is not None and not FACE_SOURCE.exists():
        print(f"--face-source {FACE_SOURCE} does not exist", file=sys.stderr)
        return 2

    if shutil.which("ffmpeg") is None and not Path(FFMPEG).exists():
        print("ffmpeg not found on PATH", file=sys.stderr)
        return 2

    wanted = args.only or sorted(BUILDERS)
    unknown = [n for n in wanted if n not in BUILDERS]
    if unknown:
        print(f"Unknown fixture name(s): {', '.join(unknown)}", file=sys.stderr)
        return 2

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    failures = []
    for name in wanted:
        out_dir = OUT_DIR / name
        print(f"building {name} ...", flush=True)
        try:
            BUILDERS[name](out_dir)
        except Exception as e:  # noqa: BLE001 - report and continue with the rest
            failures.append(name)
            print(f"  FAILED: {e}", file=sys.stderr)
    print(f"\n{len(wanted) - len(failures)}/{len(wanted)} fixtures built into {OUT_DIR}")
    if failures:
        print(f"Failed: {', '.join(failures)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
