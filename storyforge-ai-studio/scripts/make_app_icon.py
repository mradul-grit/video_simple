"""Draws the app icon (orange tile, black triangle with a flame cut out) and writes every Android
launcher size. Vector-drawn at 4x and scaled down, so edges stay sharp at every size.

    python scripts/make_app_icon.py [preview.png]

Writes mobile/android/app/src/main/res/mipmap-*/ic_launcher.png (older Android),
mipmap-*/ic_launcher_foreground.png + mipmap-anydpi-v26/ic_launcher.xml (adaptive icons, Android 8+,
including the themed monochrome layer), and mobile/assets/branding/logo.png (in-app).
"""

from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw

ORANGE = (244, 122, 46, 255)
INK = (28, 28, 28, 255)
SS = 4  # supersampling

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "mobile" / "android" / "app" / "src" / "main" / "res"

# The symbol, traced from the reference picture (1024 px canvas): triangle and flame outline.
TRIANGLE = [(512, 348), (279, 692), (745, 692)]
# Flame: cubic Bezier segments (start, c1, c2, end), from the left foot round to the right foot.
FLAME = [
    ((433, 692), (404, 664), (406, 624), (440, 590)),
    ((440, 590), (482, 548), (514, 506), (508, 453)),
    ((508, 453), (544, 492), (566, 548), (546, 599)),
    ((546, 599), (566, 600), (581, 588), (586, 572)),
    ((586, 572), (618, 610), (628, 662), (595, 692)),
]
CENTER = (512, 560)  # balances the apex and the base corners inside the round mask
EXTENT = 268  # distance from CENTER to a base corner


def _bezier(p0, p1, p2, p3, n=40):
    out = []
    for i in range(n + 1):
        t = i / n
        a, b, c, d = (1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t**2, t**3
        out.append((a * p0[0] + b * p1[0] + c * p2[0] + d * p3[0], a * p0[1] + b * p1[1] + c * p2[1] + d * p3[1]))
    return out


def _flame_points():
    pts = []
    for seg in FLAME:
        pts.extend(_bezier(*seg)[:-1] if pts else _bezier(*seg))
    # Close below the base, so no hairline of the triangle is left under the flame.
    return [*pts, (595, 712), (433, 712)]


def draw_symbol(size: int, radius: float, center=(0.5, 0.5), ink=INK, hole=(0, 0, 0, 0)) -> Image.Image:
    """The symbol alone on a transparent canvas; [radius] = base-corner distance (fraction of size)."""
    big = size * SS
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    s = radius * big / EXTENT
    cx, cy = center[0] * big, center[1] * big

    def tr(p):
        return (cx + (p[0] - CENTER[0]) * s, cy + (p[1] - CENTER[1]) * s)

    d.polygon([tr(p) for p in TRIANGLE], fill=ink)
    d.polygon([tr(p) for p in _flame_points()], fill=hole)
    return img.resize((size, size), Image.LANCZOS)


def tile(size: int, corner: float, radius: float) -> Image.Image:
    """Orange rounded tile with the symbol (older launchers, in-app logo)."""
    big = size * SS
    base = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    ImageDraw.Draw(base).rounded_rectangle((0, 0, big - 1, big - 1), radius=corner * big, fill=ORANGE)
    base = base.resize((size, size), Image.LANCZOS)
    # The flame is cut through to the orange tile, as in the original.
    sym = draw_symbol(size, radius, hole=(0, 0, 0, 0))
    base.alpha_composite(sym)
    return base


def main() -> None:
    legacy = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for name, px in legacy.items():
        out = RES / f"mipmap-{name}"
        out.mkdir(parents=True, exist_ok=True)
        tile(px, corner=0.2, radius=0.36).save(out / "ic_launcher.png")
        # Adaptive foreground: 108 dp canvas, 66 dp safe circle (radius 0.305 of the canvas).
        fg = round(px * 108 / 48)
        draw_symbol(fg, radius=0.30).save(out / "ic_launcher_foreground.png")

    (RES / "values").mkdir(exist_ok=True)
    (RES / "values" / "ic_launcher_background.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        f'    <color name="ic_launcher_background">#{ORANGE[0]:02X}{ORANGE[1]:02X}{ORANGE[2]:02X}</color>\n'
        "</resources>\n",
        encoding="utf-8",
    )
    any_dpi = RES / "mipmap-anydpi-v26"
    any_dpi.mkdir(exist_ok=True)
    (any_dpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        "</adaptive-icon>\n",
        encoding="utf-8",
    )

    brand = ROOT / "mobile" / "assets" / "branding"
    brand.mkdir(parents=True, exist_ok=True)
    tile(512, corner=0.22, radius=0.36).save(brand / "logo.png")

    if len(sys.argv) > 1:
        preview = Image.new("RGBA", (1024, 1024), (255, 255, 255, 255))
        preview.alpha_composite(tile(1024, corner=0.2, radius=0.36))
        preview.convert("RGB").save(sys.argv[1])


if __name__ == "__main__":
    main()
