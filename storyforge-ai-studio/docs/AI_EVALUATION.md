# AI evaluation protocol

## Build a consented evaluation corpus
- Collect short clips from consenting test speakers; allow deletion and do not repurpose data.
- Include Hindi, Indian English and Hinglish/code-switching, regional accents, quiet/loud speakers, mild background noise, names, technical words and natural disfluencies.
- Create human-corrected reference transcripts and timestamps for a subset.
- Include examples where silence is meaningful (dramatic pause, emphasis, breath, joke timing) and where filler removal is beneficial.
- Label visual beats and suitable/unsuitable image candidates.

## Metrics
- Word error rate / character error rate per language slice; do not report one aggregate only.
- Timestamp boundary error.
- Cut precision/recall and percentage of harmful cuts.
- Editorial caption factual support and readability; percentage with valid transcript citations.
- Visual relevance acceptance/rejection, licensing metadata completeness and timestamp placement error.
- Render artifact rate, A/V sync offset and export success.

## Style accuracy fixtures
Synthetic_References with known style values (Requirement 23) are built by
`scripts/make-style-fixtures.ps1` into `D:\storyforge\style_fixtures`, with a `known.json` per
video. See `scripts/README_style_fixtures.md` for the fixture list and its limits (drawn face,
tone "speech", drawtext subtitles).

## Style accuracy on the device (reference-style-edit, Requirement 23)

Run: 2026-12-09, Galaxy Z Flip 4 (R3CW30GYB4E), `scripts/run-style-accuracy.ps1`, all 45 fixtures.
The test `mobile/integration_test/style_accuracy_test.dart` runs the real `StyleAnalyzer` on the
phone; `scripts/compare_style_accuracy.py` compares the results with `known.json`. Full report:
`D:\storyforge\style_accuracy\report.md` (and `report.json`).

Result: **Requirement 23 not met.** 45 of 45 fixtures analysed without error. Judged fields: 367
pass, 60 fail (86.0%); 31 n/a, 36 recorded only. Analysis time per reference: median 38 s, mean
43 s, slowest 213 s (`pictures_full`).

| Dimension | pass | fail | n/a | recorded |
|---|---|---|---|---|
| pacing | 3 | 1 | 0 | 2 |
| zoom and framing | 0 | 0 | 6 | 0 |
| subtitle look | 222 | 39 | 21 | 21 |
| headline | 3 | 0 | 0 | 0 |
| pictures | 0 | 0 | 4 | 2 |
| music | 2 | 2 | 0 | 3 |
| colour look | 0 | 0 | 0 | 4 |
| format (shape, duration) | 90 | 0 | 0 | 0 |
| transitions | 44 | 17 | 0 | 0 |
| Not matched items | 3 | 1 | 0 | 4 |

Main failures:

- Subtitle text height: measured 0.031 (Latin) or 0.053 against a drawn font size of 0.0448 of the
  frame height, outside ±15% on every subtitle fixture. **Fixed in code, not re-run on the phone.**
  `StyleProfile.textHeightFrac` is the line box (font size x 1.15, as `kStandardSubtitleHeightFrac`
  in `style_applier.dart` assumes). The analyzer now converts the measured glyph-box height with
  `lineBoxHeightFrac` (Latin glyph box about 0.69 of the font size, Devanagari about 1.18), and the
  comparison script checks against `font_size_frac` x 1.15. The two glyph ratios come from this run.
- Chosen subtitle style: wrong features for bounce, bubbleBox, gradient, hormozi, karaoke, kinetic,
  minimalClean, mrBeast and the two Devanagari fixtures (highlight, bilingual). Boxes on
  bubbleBox and minimalClean were not detected. **Box detection changed, not re-run on the
  phone:** the luma edge step dropped from 14 to 8 (faint 40% boxes), and a box the recogniser's
  rectangle already fills (light box, dark glyphs) is now found from edges at the rectangle border,
  with the glyph colour measured inside it.
  **Remaining style picks (bounce, gradient, hormozi, karaoke, kinetic, mrBeast, two Devanagari):
  fixed in the fixtures and one analyzer check, not re-run on the phone.** The per-fixture
  results show the analyzer measured what the fixtures drew: every word in one flat colour, no
  effect, no gradient, no depth. With only uppercase and outline to go on, the matcher's first
  tie (Cinematic, or Bold white without uppercase) won. The fixtures did not draw the features
  that set these styles apart. `make_style_fixtures.py` now draws them:
  - highlight (spoken word, growing karaoke fill, fixed keyword) and pop (1.3x taller word) or
    bounce (word lifted by 0.6 of the font size), word by word in steps inside each 1.2 s chunk,
    on one baseline, with a popped word pushing its neighbours aside;
  - 3D depth as stacked copies shifted by 2% of the font size, as `SubtitleLook.kt` draws it
    (threeD 6 layers, mrBeast 3 near-black layers behind the black outline);
  - the gradient as a top colour over a bottom colour across the glyph height.
  `known.json` now holds `highlight_mode`, `effect`, `has_gradient` and `has_depth` as drawn.
  Still not drawn and listed in `not_rendered`: typewriter reveal, the rounded bubble, emoji,
  speaker names, the second language line, and kinetic's highlight (it is the text's own
  colour). Kinetic and Bounce then have the same measurable features, so either counts.
  The filter graph is read from a file (`-/filter_complex`), because word-by-word graphs pass
  Windows' 32k command-line limit.
  Devanagari: both fixtures measured an outline that is not drawn (and Bilingual Devanagari a
  keyword highlight). The thin strokes' anti-aliased edges, a mix of the white fill and the
  wall, formed a second colour cluster exposed on all sides, which `GlyphPixels` took for an
  outline. A cluster whose colour lies between the fill and the background
  (`BLEND_SLACK` 1.15 of the fill-to-background distance) can no longer be the outline.
  The keyword highlight on Bilingual Devanagari is not explained by the PC-side checks and may
  remain after the phone run.
  Tests: `scripts/test_make_style_fixtures.py` (drawn features per preset),
  `GlyphPixelsTest.antiAliasedEdgesAreNotAnOutline`, and a `subtitle_matcher_test.dart` case
  that the drawn feature sets pick their target style.
- Transitions: hard cuts are never misread (0 of 5), but single-kind fixtures read most boundaries
  as hard cuts or another kind (rates 0.25 against 1.0); zoom is never detected; dissolve
  durations come out near 0.2 s against 0.5 s. `transition_mix`: 3 of 6 boundaries correct (needs 90%).
  **Fixed in the analyzer and the fixtures, not re-run on the phone.** Causes and fixes:
  - Analyzer: the dense re-sample around a boundary reached only 0.15 s past the two 0.2 s
    samples that bracket it, so a 0.5 s transition stuck out of the window and its end frames
    were mid-transition. `TransitionDetector.DENSE_MARGIN_S` is now 0.35 s (23 frames a window,
    budget 600 frames). A dissolve's length now comes from the slope of the blend amount over
    time (the in-between test missed its first and last stretch). A flash that jumps straight to
    white is tested before the one-jump cut test. The zoom fit samples bilinearly at 1.05-1.95x
    and accepts a fit up to 30 grey levels when it is 40% better than either plain picture; the
    slide fit also accepts a fit 65% better than either plain picture (edges can sit mid-cell).
  - Fixtures: shots were flat colours, which look identical when scaled or moved, so zoom and
    slide could not be seen at all. Transition shots now carry nested boxes (`textured_shot`).
    xfade's `zoomin` mixes in white and blur, so the zoom fixture is now a zoom-through (old
    picture grows to 1.5x, new one settles from 1.5x) with xfade `custom`. With texture,
    `pixelize` reads as a dissolve at 32 px, so the "other" kind is now `circleopen` (iris).
  - Checked on the PC with the ffmpeg-built `transition_mix` frames (32 px grey, 25 fps) run
    through `TransitionDetector.classify` at three window offsets: 6 of 6 kinds right, durations
    0.48-0.52 s (flash 0.20 s); hard cuts still read as cuts; `circleopen` reads as other.
- Music ducked/steady class: no value measured. Pace on `pacing_tight`: no value measured.
  **Fixed in the analyzer, not re-run on the phone.** Both came from `AudioStyleMeter` finding no
  speech. The music fixtures put the bed only about 8 dB under the tone, and the speech line
  (12 dB under the loud end) counted the bed as speech, leaving one long speech run. On
  `pacing_tight` the 0.2 s pauses are 7% of the windows, so the quiet end (10th percentile) sat
  at the edge of the pause level. The quiet end is now the 3rd percentile, and the speech line
  is halfway between loud and quiet when they are less than 24 dB apart. Decoded fixture audio
  on the PC now reads: `pacing_tight` pause 0.20 s; `music_steady` steady; `music_ducked`
  ducked (4.4 dB); `pacing_natural` unchanged at 0.35 s.
- Camera move was not listed as Not matched on `not_matched_camera_move`. **Fixture bug, fixed,
  not re-run on the phone.** The fixture panned a flat colour, so nothing moved in the picture.
  It now pans a textured picture twice the frame width by one frame width in 5 s (about 1.3
  thumbnail cells per 0.2 s sample); `ShotDetector.hasCameraMove` finds it on the PC-decoded
  frames. Known limit: pans slower than about one thumbnail cell (1/32 of the width) per 0.2 s
  are not detected.
- Zoom, framing and pictures are n/a: ML Kit does not find the drawn stand-in face. **Still n/a;
  the owner must provide a face clip.** No royalty-free or synthetic photorealistic face video
  exists on this PC (searched `D:\storyforge` and the repo, 2026-12-09). The phone recordings under
  `D:\storyforge\enh_bench` show real people with no recorded consent or licence for test use,
  so they were not used, and no images of people were downloaded. To close these rows, the owner
  provides one clip and rebuilds the fixtures:
  - one person, face fully in frame and roughly centred, looking at the camera, steady light,
    no other faces; at least 1080x1920 (or larger, it is scaled and cropped); at least 32 s long
    (`pictures_card` is 30 s);
  - recorded by the owner with the person's consent, or a stock clip whose licence allows test
    use; keep it out of the repo;
  - build: `scripts\make-style-fixtures.ps1 -FaceSource <path>`, then
    `scripts\run-style-accuracy.ps1`. The face fixtures then carry `face_stand_in: false`, and a
    missing face counts as a fail instead of n/a.
- Colour look and music level are recorded only (known.json holds ffmpeg settings and an
  uncalibrated level, not measures).

Apply-and-export check (at least 5 references on 2 clip sets, export, re-measure): **not run**. The
test for it is not written yet: it needs two consented real speaker clip sets on the PC and a test
that drives the editor's own plan building (`EditorController`), not a hand-built plan.

## Release gate
Do not market a language or automatic feature as reliable until it passes an agreed human evaluation threshold. Publish limitations and provide easy correction controls.

## Line priorities load test (reference-style-edit, Requirement 21)

Status: **load test not run** (2026-12-09).

No staging server and no real Gemini key were available. The harness `scripts/run-line-priorities-load-test.py` is ready, and it refuses to run against the production host. No numbers are recorded here because none were measured.

To run it, the owner provides:

1. A staging instance of production size (one 2 GB instance with the API and both Celery workers), reachable over HTTPS and ssh, with the compose files on the host.
2. A real `GEMINI_API_KEY` set in the staging environment.

Then run, from `storyforge-ai-studio`:

```
python scripts/run-line-priorities-load-test.py --base-url https://<staging-host> --ssh "ssh <user>@<staging-host>" --compose-dir <path> --server-size "1 x 2 GB (API + Celery workers)"
```

Pass criteria: at least 95% of requests within 60 s, every request within 120 s or flagged retryable, no lost request, memory at most 1.6 GB, health check within 1 s. Paste the harness markdown block here.
