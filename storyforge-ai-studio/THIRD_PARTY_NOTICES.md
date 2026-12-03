# Third-party notices
This file must be updated before any public release. List every runtime and build dependency, license, copyright notice, version, source URL, modifications and redistribution obligations. Include model licenses, fonts, visual-asset licenses, FFmpeg build configuration and any bundled binary notices. Do not assume “open source” means unrestricted commercial redistribution.

## Bundled fonts

### DejaVu Sans Bold (`mobile/assets/fonts/DejaVuSans-Bold.ttf`)
- Purpose: caption preview, so the editor draws captions with the same font the renderer burns into exports.
- Source: DejaVu fonts, https://dejavu-fonts.github.io/ (file taken unmodified from Debian `fonts-dejavu-core`;
  SHA-256 `a4c5bc453ca281d90ea079e596da7ae0dfeb5777497c29ec254e76d97ff6f890`, identical to the worker image's copy).
- Copyright (c) 2003 by Bitstream, Inc. All Rights Reserved. Bitstream Vera is a trademark of Bitstream, Inc.
  DejaVu changes are in the public domain.
- License: Bitstream Vera Fonts license (permissive; redistribution allowed; the font may not be sold by itself;
  modified versions must be renamed). Full text: https://dejavu-fonts.github.io/License.html

### Subtitle style fonts (`mobile/packages/media_engine/fonts/`)
Used by the subtitle styles (preview and export draw from the same files). Unmodified; licence
texts are next to the fonts. Free, open alternatives to the commercial fonts some creator styles
are known for; no commercial font is bundled.
- Montserrat Black, `Montserrat-Black.ttf`, SHA-256 `ea67b37f8776eebea135cd1fe9adeaf6f9427683e8dc11ab8398b6be5f102c60`.
  Copyright 2024 The Montserrat.Git Project Authors (https://github.com/JulietaUla/Montserrat).
  SIL Open Font License 1.1 (`Montserrat-OFL.txt`).
- Luckiest Guy, `LuckiestGuy-Regular.ttf`, SHA-256 `cfbdd68a039f92df51cf3721506af6242e64594c6325fe0bedbeff3fe385d980`.
  From https://github.com/google/fonts (apache/luckiestguy). Apache License 2.0 (`LuckiestGuy-LICENSE.txt`).
- Bebas Neue, `BebasNeue-Regular.ttf`, SHA-256 `08e4623805102d819f58601e46e345648846075e363b2ceb23313c2d1c83ec73`.
  Copyright 2010 by Dharma Type. From https://github.com/google/fonts (ofl/bebasneue).
  SIL Open Font License 1.1 (`BebasNeue-OFL.txt`).
- Courier Prime Bold, `CourierPrime-Bold.ttf`, SHA-256 `ff1f38786c849d1c41fa8e447960abdb2bd75fdfb0cfcdeb524fad65a5af3638`.
  Copyright 2015 The Courier Prime Project Authors (https://github.com/quoteunquoteapps/CourierPrime).
  SIL Open Font License 1.1 (`CourierPrime-OFL.txt`).
- OFL fonts may be bundled and redistributed with software, not sold by themselves; reserved font names
  must not be used for modified versions. Apache 2.0 requires keeping the licence and notices.
## Not yet listed
Runtime dependencies (Python, Dart/Flutter, Android), FFmpeg build configuration, Whisper and Ollama model licenses
and visual-asset licenses still need entries before release.
