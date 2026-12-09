"""Tests for the subtitle part of make_style_fixtures.py (needs ffmpeg on PATH for text widths).
    backend\\.venv\\Scripts\\python.exe -m pytest scripts\\test_make_style_fixtures.py -q
Run from storyforge-ai-studio. Not collected by the CI backend run (testpaths = tests).
"""
from __future__ import annotations

import shutil
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parent))
import make_style_fixtures as m

pytestmark = pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="ffmpeg not on PATH")


def info(preset: str, devanagari: bool = False) -> tuple[str, dict]:
    return m.subtitle_drawtext_chain(
        preset_key=preset, total_s=8.0, in_label="base", out_label="vout", frame_h=1920,
        devanagari=devanagari,
    )


@pytest.mark.parametrize(
    ("preset", "highlight", "effect", "gradient", "depth"),
    [
        ("hormozi", "spoken", "pop", False, False),
        ("mrBeast", "spoken", "pop", False, True),
        ("bounce", "spoken", "bounce", False, False),
        ("kinetic", "none", "bounce", False, False),
        ("gradient", "none", "none", True, False),
        ("karaoke", "karaoke", "none", False, False),
        ("threeD", "spoken", "none", False, True),
        ("typewriter", "none", "none", False, False),
    ],
)
def test_distinguishing_features_are_drawn_and_known(preset, highlight, effect, gradient, depth):
    _, k = info(preset)
    assert (k["highlight_mode"], k["effect"], k["has_gradient"], k["has_depth"]) == (
        highlight, effect, gradient, depth)
    # Nothing that is drawn is also listed as not drawn.
    names = {e.partition("=")[0] for e in k["not_rendered"] if "drawn as" not in e}
    assert not names & {f for f, v in (("highlight_mode", highlight != "none"),
                                       ("effect", effect != "none")) if v}


def test_undrawn_features_are_listed():
    assert "highlight_mode=spoken" in info("kinetic")[1]["not_rendered"]
    assert "effect=typewriter" in info("typewriter")[1]["not_rendered"]


def test_mrbeast_depth_is_listed_as_hidden_under_the_outline_but_threed_is_not():
    assert "depth=hidden under the outline, as in the app" in info("mrBeast")[1]["not_rendered"]
    assert not any(e.startswith("depth") for e in info("threeD")[1]["not_rendered"])


def test_spoken_highlight_colours_one_word_per_step():
    chain, k = info("highlight", devanagari=True)
    assert k["highlight_mode"] == "spoken" and k["uppercase"] is None
    # First 1.2 s window: three steps of three words, one of them in the highlight colour.
    first = [s for s in chain.split(";") if "between(t,0.000," in s]
    assert len(first) == 3
    assert sum("fontcolor=0xFFD43B" in s for s in first) == 1


def test_pop_word_is_drawn_taller():
    chain, _ = info("hormozi")
    first = [s for s in chain.split(";") if "between(t,0.000," in s]
    sizes = [int(s.split("fontsize=")[1].split(":")[0]) for s in first]
    assert max(sizes) / min(sizes) >= 1.2  # POP_RATIO in TextAnalysis.kt
