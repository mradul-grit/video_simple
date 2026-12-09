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
- **Subtitles.** drawtext draws the chunks with a rectangular box. Highlight modes and pop/bounce
  are drawn word by word in steps; 3D depth as stacked shifted copies; the gradient as two colours
  split across the glyph height. Typewriter reveal, emoji, speaker names, bilingual lines, the
  rounded bubble and kinetic's same-colour highlight are not drawn. `subtitle_look.not_rendered`
  lists what is missing, and
  `target_style` is the preset being imitated. Following Requirement 23.8, any style with the
  same measured features counts as correct.
- **Music level and colour look.** The music bed level relative to speech (`level_db`) is left
  `null` until it has been calibrated against one analyzer run. The `colour_look` values are the
  ffmpeg `eq`/`colorbalance` settings, not LookMeter's own formulas, so record the first device
  measurement before using them as a gate.

## Device accuracy run (task 14.4)

One command, with the Z Flip 4 (R3CW30GYB4E) connected by USB and unlocked:

```powershell
scripts\run-style-accuracy.ps1                       # all 45 fixtures
scripts\run-style-accuracy.ps1 -Only punch_in,headline
```

It builds `mobile\integration_test\style_accuracy_test.dart` in profile mode (signed with the release
key), pushes the fixtures and `known.json` files to the app's own folder on the phone
(`/sdcard/Android/data/dev.storyforge.storyforge_mobile/files/b1/`), runs the real `StyleAnalyzer`
on each one, and pulls `style_results/<name>.json` to `D:\storyforge\style_accuracy\results\`. A
fixture that fails to analyse gets an error result and the rest still run. It then runs
`scripts\compare_style_accuracy.py`. The phone folder is used instead of `files/b1` with `run-as`,
because `run-as` needs a debuggable build and this one is a release-signed update.

**Report:** `D:\storyforge\style_accuracy\report.md` (read this) and `report.json`. Each field is
`pass`, `fail`, `n/a` (not drawn, or depends on a stand-in face that was not found), or `recorded`
(uncalibrated: music level, colour look, and values without a Requirement 23 tolerance). The report
has a per-dimension summary (transitions included), every failing field, all analysis times with the
slowest, and notes where a tolerance looks wrong for synthetic footage. Tolerances are the
Requirement 23 values and are not loosened. To compare again without the phone:

```powershell
backend\.venv\Scripts\python.exe scripts\compare_style_accuracy.py
backend\.venv\Scripts\python.exe -m pytest scripts\test_compare_style_accuracy.py -q   # tests of the comparison
```

### Safety checks (the owner's app and data)

The script never runs `adb uninstall` or `pm clear`. Before it changes anything on the phone it
prints the battery level (warns under 20%), records the installed app's version and first-install
time (`dumpsys package`), and **refuses to go on** (nothing changed) unless all of these hold:

1. The app is installed on R3CW30GYB4E.
2. The signing certificate (`apksigner verify --print-certs`, SHA-256) of the freshly built test APK
   equals that of the installed app (its APK is copied off the phone and read) and of
   `D:\storyforge\StoryForge-1.0-test.apk`. `mobile/android/app/build.gradle.kts` signs profile
   builds with the release key when `android/key.properties` exists.
3. The test build's version code is not below the installed one and not above the restore APK's
   (the build uses the restore APK's version code), so no step is a downgrade.

Flutter answers any failed install by uninstalling the app, so the script installs the test build
itself first with `adb install -r` (which fails safely), and starts `flutter drive` with
`--keep-app-running` so it does not uninstall at the end. Afterwards, also after an error or Ctrl+C,
it installs `D:\storyforge\StoryForge-1.0-test.apk` with `adb install -r`, starts the app, checks
`pidof`, and checks that the first-install time and uid are unchanged (an uninstall resets them).
If the restore fails it prints the one command to run by hand. Keep the phone unlocked: a locked
phone can stop the app from starting at the end.
