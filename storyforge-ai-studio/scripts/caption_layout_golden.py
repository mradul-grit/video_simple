"""Write mobile/test/fixtures/caption_layout_golden.json from the renderer's own caption layout.

    backend/.venv/Scripts/python.exe scripts/caption_layout_golden.py

Uses backend/app/services/captions.py with the font bundled in the app (identical bytes to the
worker's DejaVu Sans Bold), so the Dart port (mobile/lib/features/editor/caption_layout.dart)
can be checked line by line, pixel width by pixel width, against the export renderer.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))
from app.services import captions as cl  # noqa: E402

FONT = ROOT / "mobile" / "assets" / "fonts" / "DejaVuSans-Bold.ttf"
APP_LIMIT = cl.MAX_TEXT_WIDTH - 4  # the app wraps slightly tighter so the renderer always accepts

SAMPLES = [
    "Washers stop the drip",
    "Replace the worn washer first, then tighten the valve seat gently so the drip stops",
    "WWWWWWWWWWW MMMMMMMMMMM WWWWWWWWWWWWWWWWWWWWWW",
    "Café — naïve “quotes” 100% {pts} \\ : ' é ñ ü",
    "Start early, keep costs low, and let time do the work",
    "iiiiiiiiiiiiiiiiiiiiii llllllllllllllllllll",
    "A",
    "Listening beats building. Talk to users before you write code.",
]
SCALES = [0.8, 1.0, 1.25]
POSITIONS = [None, 0.22, 0.5]


def main() -> int:
    metrics = cl.font_metrics(str(FONT))
    out = []
    for text in SAMPLES:
        for scale in SCALES:
            size, _ = cl.style({"scale": scale}, 1)
            old = cl.MAX_TEXT_WIDTH
            cl.MAX_TEXT_WIDTH = APP_LIMIT
            try:
                lines = cl.wrap(text, lambda t, s=size: metrics.width(t, s))
            finally:
                cl.MAX_TEXT_WIDTH = old
            geometry = []
            for y in POSITIONS:
                item = {"scale": scale, **({"position": {"x": 0.5, "y": y}} if y is not None else {})}
                s, top = cl.style(item, len(lines))
                rc = cl.RenderedCaption(0, 1, lines, s, top)
                geometry.append({"y": y, "size": rc.size, "step": rc.step, "first_y": rc.first_y})
            out.append(
                {
                    "text": text,
                    "scale": scale,
                    "lines": list(lines),
                    "widths": [round(metrics.width(x, size), 2) for x in lines],
                    "geometry": geometry,
                }
            )
    dest = ROOT / "mobile" / "test" / "fixtures" / "caption_layout_golden.json"
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps({"app_limit": APP_LIMIT, "samples": out}, ensure_ascii=False, indent=1),
                    encoding="utf-8")  # fmt: skip
    print(f"{len(out)} samples -> {dest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
