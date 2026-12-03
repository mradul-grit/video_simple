"""Declares the subtitle fonts in the media_engine package (idempotent)."""
from pathlib import Path

p = Path(__file__).resolve().parents[1] / "mobile/packages/media_engine/pubspec.yaml"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
anchor = "  # To add assets to your plugin package, add an assets section, like this:\n"
block = """  # Subtitle fonts, shared by the app (as package fonts) and the native exporter (which loads
  # the same files from the Flutter assets), so preview and export use one copy. Licences:
  # fonts/*-OFL.txt (SIL Open Font License 1.1) and fonts/LuckiestGuy-LICENSE.txt (Apache 2.0).
  fonts:
    - family: SfMontserratBlack
      fonts:
        - asset: fonts/Montserrat-Black.ttf
    - family: SfLuckiestGuy
      fonts:
        - asset: fonts/LuckiestGuy-Regular.ttf
    - family: SfBebasNeue
      fonts:
        - asset: fonts/BebasNeue-Regular.ttf
    - family: SfCourierPrime
      fonts:
        - asset: fonts/CourierPrime-Bold.ttf

"""
if "family: SfMontserratBlack" not in s:
    if anchor not in s:
        raise SystemExit("anchor missing")
    s = s.replace(anchor, block + anchor, 1)
    p.write_text(s, encoding="utf-8")
print("ok")
