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
Run: 2026-12-09 (second run, after the analyzer and fixture fixes d0bb5c0, 26fffec, c80cc83), Galaxy Z Flip 4
(R3CW30GYB4E), `scripts/run-style-accuracy.ps1`, all 45 rebuilt fixtures.
The test `mobile/integration_test/style_accuracy_test.dart` runs the real `StyleAnalyzer` on the
phone; `scripts/compare_style_accuracy.py` compares the results with `known.json`. Full report:
`D:\storyforge\style_accuracy\report.md` (and `report.json`).
Result: **Requirement 23 not met yet.** 45 of 45 fixtures analysed without error. Judged fields: 461
pass, 20 fail (95.8%), up from 367 pass, 60 fail (86.0%) in the first run. 17 n/a (was 31), 36
recorded only. Analysis time per reference: median 32 s, mean 45 s, slowest 251 s (`pictures_full`;
was median 38 s, mean 43 s, slowest 213 s). The 20 failures are all in subtitle look.
| Dimension | pass | fail | n/a | recorded | first run (pass/fail) |
|---|---|---|---|---|---|
| pacing | 4 | 0 | 0 | 2 | 3/1 |
| zoom and framing | 0 | 0 | 6 | 0 | 0/0 |
| subtitle look | 295 | 20 | 7 | 21 | 222/39 |
| headline | 3 | 0 | 0 | 0 | 3/0 |
| pictures | 0 | 0 | 4 | 2 | 0/0 |
| music | 4 | 0 | 0 | 3 | 2/2 |
| colour look | 0 | 0 | 0 | 4 | 0/0 |
| format (shape, duration) | 90 | 0 | 0 | 0 | 90/0 |
| transitions | 61 | 0 | 0 | 0 | 44/17 |
| Not matched items | 4 | 0 | 0 | 4 | 3/1 |
Fixed and confirmed on the phone: transitions (`transition_mix` 6 of 6 boundaries, dissolve
duration 0.49 s, hard cuts never misread), pacing (`pacing_tight`), music ducked/steady class, the
camera move in Not matched, and the Devanagari outline. Subtitle text height now passes on every
fixture except the three below.
Still failing (20 fields, 9 fixtures):
- Text height (3 fixtures, 31% to 82% over the known 0.0515): `subtitle_bounce_latin` 0.0677,
  `subtitle_hormozi_latin` 0.0729, `subtitle_mrBeast_latin` 0.0729, `subtitle_bubbleBox_latin`
  0.0938. The measured height includes drawn effects (pop/bounce lift, outline, depth) or the
  box, so the analyzer measures more than the glyph line.
- Chosen style (5 fixtures): `bubbleBox` read as boldWhite (box not detected: box `none`, no box
  colour, text colour FEFEFE instead of 141414, highlight `none`); `mrBeast` read as hormozi (depth
  not detected); `threeD` read as cinematic; `bilingual_devanagari` read as keywordHighlight
  (keyword highlight measured where none is drawn, as the previous run predicted).
  `bounce_latin` measured highlight `keywords` instead of `spoken` and 1 word per chunk instead of 3.
- Text colour (3 fixtures): hormozi measured 28E449 against white, karaoke FED537 against white,
  mrBeast FEE700 against white. The highlight colour is read as the base text colour.
- Box colour: `minimalClean` measured 181C21 against the drawn 66000000 (a semi-transparent black
  box blended with the picture; the report notes say such rows are expected to fail on RGB).
Latest status (testing stopped by the owner to try the feature in the APK): the last full run was
474 of 481 judged fields passing. Later analyzer fixes, checked on subsets of fixtures only, fixed
5 of the remaining 7 failures. The `mrBeast` depth is still open (the depth fixture is now marked
hidden under the outline, as in the app, so it is not judged). **A final full run has not been done**,
so Requirement 23 is not confirmed. The numbers below are from the earlier second run.
Not changed in that run: no analyzer fixes were made. These numbers are a measurement only.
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
