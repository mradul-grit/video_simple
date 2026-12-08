# Style fixtures (Synthetic_References)

`make_style_fixtures.py` builds short videos with known style values for the device accuracy
test (task 14.4, Requirement 23). It uses ffmpeg only, needs no network, and uses no randomness:
the only noise source has a fixed seed.

```powershell
scripts\make-style-fixtures.ps1                 # all fixtures
scripts\make-style-fixtures.ps1 -Only transition_mix
scripts\make-style-fixtures.ps1 -FaceSource D:\own\talking_head.mp4
backend\.venv\Scripts\python.exe scripts\make_style_fixtures.py --list
```

Output: `D:\storyforge\style_fixtures\<name>\ref.mp4` (H.264 High, yuv420p, 30 fps, AAC 48 kHz
stereo, 6 to 60 s) and `known.json` beside it. The videos stay out of git. Only the scripts are
committed.

## known.json

Field names follow `StyleProfile` (`mobile/lib/features/style/style_profile.dart`), grouped by
dimension (`pacing`, `zoom_framing`, `subtitle_look`, `headline`, `pictures`, `music`,
`colour_look`, `format`, `transitions`, `not_matched`). Each file also has `shape`, `duration_s`
and `requirements` (the Requirement 23 clauses it targets). The accuracy test compares only the
fields that are present, using the Requirement 23 tolerances.

## What is synthetic and what to treat as best-effort

- **Face.** The speaker is a drawn face: a skin-coloured block with eyes and a mouth. ML Kit may
  not detect it, and face detection drives punch-ins, the face centre, picture-vs-speaker shots
  and which shots the colour look is measured on. Those fixtures carry `"face_stand_in": true`.
  For real face numbers, pass one of your own clips with `-FaceSource` (one face, centred).
  Do not use other people's videos.
- **Speech.** Speech is 220 Hz tone bursts with silent pauses of a known length. It exercises the
  Kept_Pause and Pace logic, not real speech.
- **Subtitles.** drawtext draws each chunk in one flat colour inside a rectangular box. Highlight
  modes, pop/bounce/typewriter, gradient, 3D depth, emoji, speaker names, bilingual lines and the
  rounded bubble are not drawn. `subtitle_look.not_rendered` lists what is missing, and
  `target_style` is the preset being imitated. Following Requirement 23.8, any style with the
  same measured features counts as correct.
- **Music level and colour look.** The music bed level relative to speech (`level_db`) is left
  `null` until it has been calibrated against one analyzer run. The `colour_look` values are the
  ffmpeg `eq`/`colorbalance` settings, not LookMeter's own formulas, so record the first device
  measurement before using them as a gate.
