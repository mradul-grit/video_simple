# StoryForge AI Studio: master feature-completeness document and roadmap

**This is the single authoritative plan.** It absorbs the feature matrix (§12) and the roadmap (§9–§11) of
`PROJECT_AUDIT_AND_ROADMAP.md`, which stays as the dated evidence log (benchmarks, test runs). Update this file at the
end of every milestone.

Last updated: 2026-11-26 · Branch `fix/stabilization-m1` · HEAD `402d816` · 23 uncommitted files, including this one (see §6).

## 0. How to read this

**States** (never higher than the evidence): `NI` not implemented · `PI` partly implemented · `IM` implemented ·
`TE` an automated test asserts it · `E2E` verified end to end on a running stack or device.
**Phone** column (Samsung Z Flip 4, SM-F721N, Android 14, arm64, installed APK from 2026-11-25): `PASS` / `FAIL` /
`NV` not verified on the phone / `-` not applicable. Demo, mock and placeholder output never counts above `PI`.
**Priority:** `P0` blocks a usable product · `P1` needed for the promise · `P2` expected by users · `P3` later.

**Limitation of this audit.** Sections 1–7 of your mission statement were not in the message that started Stage 1.
The inventory comes from the repository's own requirements (`PRODUCT_BRIEF.md`, `QUALITY_BAR.md`,
`SECURITY_PRIVACY.md`, `COST_AND_SERVICE_MATRIX.md`, `START_WITH_KIRO.md`, `.kiro/specs/00-06`, `docs/`), plus your earlier
milestone directives as I have them (A first usable APK; B multi-clip, split/trim/reorder/merge, 9:16 / 16:9 / 1:1,
gallery save/share; C AI editing, B-roll, voice enhancement/ducking; D polish). If your original vision has features
that are not in §3, tell me and they go in as new rows.

## 1. Evidence base

| Evidence | Where | Date | What it supports |
|---|---|---|---|
| Phone session on the Z Flip 4 over USB (`adb reverse`), APK `fb1aa06d…` (2026-11-25 build) | `D:\storyforge\apk\device-usb\phone_verify\` | 2026-11-26 | Rows marked with a Phone result |
| Server records for the phone's four projects ("1st", "2nd", "3rd", "Hi") | Postgres | 2026-11-26 | Upload, transcript, job and story results |
| Export of "2nd" (217.2 s) inspected with ffprobe, a frame and an MP4 atom check | `D:\storyforge\bench\e2e_device\phone_2nd\` | 2026-11-26 | Export validity |
| Emulator E2E, real AI, 25-minute run | `C:\Temp\e2e_run\rerun25\` | 2026-11-25 | Whole flow incl. captions and export on the emulator |
| Backend tests 152/152 (full run) + 41 language cases (focused run) | CI-equivalent run on the staged tree | 2026-11-25/26 | `TE` rows |
| Flutter tests 117/117, analyzer clean | working tree | 2026-11-26 | `TE` rows |
| Whisper and Ollama benchmarks | audit doc §12 | 2026-11-19 | AI quality and speed |
| Media3 vs FFmpeg comparison | audit doc §12 | 2026-11-21 | FFmpeg stays the exporter |

**Not yet verified on the phone at all:** the real file picker (uploads came from the phone, but I did not watch them),
Wi-Fi/LAN connection, export playback inside the app, caption overlay, Wi-Fi drop and reconnect, deliberate
backgrounding, low-end devices.

## 2. Where the product stands

**Works end to end on real data** (server verified; phone verified where stated):
sign-in and session persistence (phone), project creation, upload with consent, real Whisper transcription (English),
pause detection (phone: 42 cuts on a 3.7-minute clip), cut accept/reject, handle adjustment, undo/redo, autosave and
draft recovery after a process kill (phone), real story analysis on short clips, editable burned-in captions (emulator),
FFmpeg export to 1080x1920 H.264/AAC with fast-start MP4 (phone export validated), in-app preview that plays in real time (phone).

**Broken or unproven, in order of damage:**
1. Preview and export links expire after 5 minutes and the player gets stuck (`FAIL` on the phone). Fix is written and unit-tested, not built.
2. Story analysis on a 3.7-minute clip timed out after 25 minutes (`FAIL`). Longer videos cannot be analysed with the local model at the current design.
3. Hindi and auto-detected speech produced unusable transcripts for two phone clips (`FAIL`).
4. There is no way to get an export out of the app: no gallery save, no share.
5. Landscape sources are letterboxed in a 9:16 frame (the phone export is a thin band of video between black bars); no reframing or crop.
6. The product promise (story-aware visual suggestions) has a backend stub and no UI or renderer.
7. Everything runs on one laptop with a development-only login. Nothing is ready for another user.

## 3. Feature inventory

Source codes: B brief · Q quality bar · S security · C cost matrix · SP spec number · M your milestone letter.

### A. Capture and projects
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| A1 | Import one video from the device | B3 · SP01 | E2E | PASS* | P0 | *Phone uploads exist on the server (450.9 MB, 1920x1080); I did not watch the picker. | S2.4 |
| A2 | In-app recording | B1 | NI | - | P2 | The app says it is not available. | M3.8 |
| A3 | Several clips per project | B MVP path · M-B | NI | - | P1 | Schema and renderer accept several ranges; the app handles one clip. | M3.3 |
| A4 | Upload consent, progress, cancel | S · SP01 | E2E | NV | P0 | Consent dialog and cancel token exist. | S2.4 |
| A5 | Resumable upload, poor-network handling | Q | NI | NV | P2 | Whole-file PUT; no resume. | M3.10 |
| A6 | Projects: create, open, delete, language, preset | B2 | E2E | PASS | P0 | Reel / Short / Story and language selectable. | - |
| A7 | Editing intensity setting | B2 | NI | - | P3 | Not in the app. | M3.7 |
| A8 | Project thumbnails | Q (UX) | NI | FAIL | P2 | Phone shows a generic play icon on every project. | M3.9 |

### B. Speech and story intelligence
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| B1 | Real transcription with word timestamps | SP02 | E2E | PASS (English) | P0 | "2nd": 49 segments, confidence 0.884, 209.7 s for 3:39 audio. | - |
| B2 | Language setting (`auto`, `en-IN`, `hi`, `hi-en`) | SP02 | TE | PASS | P0 | `en-IN` bug fixed in the working tree, live-checked; uncommitted. | S2.0 |
| B3 | Hindi, Hinglish and auto-detect quality | Q · B | PI | **FAIL** | P0 | "Hi": "ॐ ॐ ॐ…"; "3rd": garbled Devanagari. No evaluation set exists. | S2.3 |
| B4 | Pause detection | SP02 | E2E | PASS | P0 | 42 cuts for 3.6 min; harmful-cut rate unmeasured. | M3.7 |
| B5 | Filler-word detection | SP02 | TE | NV | P1 | Recall on real disfluent speech never measured. | S2.3 |
| B6 | Story beats, hook, structure | B5 | PI | **FAIL (long)** | P0 | Good on 5 s clip; timeout on 3.7 min. | S2.2 |
| B7 | Removal suggestions from story | SP02 | PI | NV | P2 | Prompt v2 recall 0.5/1.0/0.5 on 3 test transcripts. | S2.2 |
| B8 | Editorial captions, grounded in transcript | B7 · SP02 | PI | PASS (1st) | P0 | 1 caption on "1st"; none on "2nd" (job failed). | S2.2 |
| B9 | Verbatim transcript captions (second text layer) | B7 | NI | - | P1 | Only the editorial track burns in; the transcript is view-only. | M3.2 |
| B10 | Transcript correction by the user | START 16 | NI | - | P1 | Transcript text is read-only. Needed for Hinglish. | M3.2 |
| B11 | Replaceable AI providers, provenance, no fake results | START 10 | TE | PASS | P0 | Failures are explicit; `AI_*` codes. | - |
| B12 | Cloud AI provider with consent | S · C | NI | - | P0 (Stage 4) | Needed for public use. | P4.5 |
| B13 | Speaker identification | matrix | NI | - | P3 | Not in the MVP. | later |

### C. Editing engine
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| C1 | Review cuts: accept / reject | B6 · SP04 | E2E | PASS | P0 | Keep/Cut; counts update. | - |
| C2 | Adjust cut handles | SP04 | E2E | PASS | P0 | Drag on timeline, nudge ±0.1 s. | - |
| C3 | Undo / redo | Q · SP04 | E2E | PASS | P0 | Verified both directions. | - |
| C4 | Autosave and draft recovery | Q | E2E | PASS | P0 | Edits survived a force-stop; server held both decisions. | - |
| C5 | Preview that skips accepted cuts | B11 | TE | NV | P0 | Not observed on the phone. | S2.4 |
| C6 | **Signed-link renewal for preview** | S · Q | TE | **FAIL (installed)** | P0 | After 5 min, 403 and a stuck spinner at 70–79 % CPU. Fix in the tree. | S2.1 |
| C7 | Split, merge, reorder, delete clips | M-B | NI | - | P1 | | M3.3 |
| C8 | Crop, reframe, rotate, aspect conversion | M-B | NI | **FAIL** | P1 | Landscape clips are letterboxed into a thin band. | M3.4 |
| C9 | Frame-accurate seek, timeline zoom | Q | NI | - | P2 | 0.1 s resolution. | M3.3 |
| C10 | Versioned edit manifest, validation | Q · SP04 | TE | - | P0 | Schema pins 1080x1920. | M3.4 |
| C11 | Colour controls (exposure, contrast, saturation) | B10 | PI | - | P2 | Renderer filter exists; no UI. | M3.7 |
| C12 | Contextual zoom and camera movement | B | NI | - | P2 | | M3.7 |
| C13 | Stabilisation | matrix | NI | - | P3 | | later |

### D. Visual storytelling (the signature feature)
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| D1 | Visual beats and Openverse search with licences | SP03 | PI | - | P1 | Endpoint and worker exist; never run live; depends on B6. | M3.5a |
| D2 | Suggestion UI: preview, reject, replace, select | SP03 | NI | - | P1 | No screen. | M3.5a |
| D3 | Placement: PIP and full cutaway, position, scale, timing | SP03 | NI | - | P1 | No renderer and no UI. | M3.5b |
| D4 | Motion presets: fade, slide, zoom | SP03 | NI | - | P2 | | M3.5b |
| D5 | Licence and attribution carried to the export | S | NI | - | P1 | Fields exist in the database. | M3.5c |
| D6 | Manual asset upload fallback | SP03 | NI | - | P2 | | M3.5a |
| D7 | Image generation (opt-in, local or paid) | B8 | NI | - | P3 | Disabled by design. | later |

### E. Captions
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| E1 | Edit wording, show/hide, size, top/middle/bottom | SP04 | TE | NV | P0 | Burn-in proven on the emulator; the phone has no caption on "2nd". | S2.4 |
| E2 | Font, colour, background, alignment, word highlight | SP04 | NI | - | P2 | One font, one style. | M3.2 |
| E3 | Devanagari and other scripts | Q | NI | **FAIL** | P1 | Layout rejects glyphs the font lacks (`DejaVu Sans Bold`). | M3.2 |
| E4 | Preview matches export | Q | TE | NV | P0 | Golden test, 24 cases. | S2.4 |

### F. Audio
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| F1 | Noise reduction, EQ, loudness, limiter presets | B10 | TE | NV | P1 | Phone export audio loudness was not measured. | S2.4 |
| F2 | Music, ducking, fades | M-C | NI | - | P2 | No licensed music source chosen. | M3.6 |
| F3 | Compare original and enhanced | Q | NI | - | P2 | | M3.6 |

### G. Export
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| G1 | FFmpeg export, 1080x1920 H.264/AAC, fast-start | SP05 | E2E | PASS | P0 | ffprobe: High profile, 30 fps, 48 kHz stereo; duration within 1 frame of the edit. | - |
| G2 | 16:9, 1:1 and platform presets | M-B | NI | - | P1 | | M3.4 |
| G3 | Render progress, cancel, retry in the app | SP05 | PI | NV | P1 | Progress works; no retry button for a failed render. | M3.1 |
| G4 | Play the export inside the app | SP05 | E2E (emulator) | **NV** | P0 | The phone locked before I reached it. | S2.4 |
| G5 | **Save to gallery and share** | M-B · B12 | NI | **FAIL** | P0 | The Exports screen says "not built yet". | M3.1 |

### H. Product, UX and devices
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| H1 | Dark, premium design system | START | IM | PASS | - | | - |
| H2 | Server address setting and clear connection errors | - | TE | NV | P0 | In the tree; not in any APK. | S2.1 |
| H3 | Empty, loading, error, offline, low-storage states | Q | PI | NV | P1 | Empty-panel overflow fixed (`9d20a30`). | M3.9 |
| H4 | Accessibility, text scaling, contrast | Q | NI | NV | P2 | | M3.9 |
| H5 | Localisation-ready strings, Hindi UI | Q | NI | - | P3 | | later |
| H6 | Low-end devices, battery, memory | Q | NI | NV | P1 | One high-end phone only. PSS 334–557 MB during preview. | M3.9 |
| H7 | Foldable layouts (inner and cover displays) | - | NI | NV | P2 | Tested on the inner display only. | M3.9 |
| H8 | Onboarding and first-run guidance | Q | NI | - | P2 | | M3.9 |

### I. Platform (local stack)
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| I1 | Async jobs with stage, progress, cancel, retry | SP02 | E2E | PASS | P0 | | - |
| I2 | Separate queues for render, validation and AI | audit | PI | - | P1 | One queue; a render blocks everything. | M3.10 |
| I3 | Long videos (10–15 min) | Q | NI | **FAIL** | P0 | Story analysis is the limit: measured 6–9 min per minute of speech. | S2.2 |
| I4 | Per-user quotas and concurrency | S · C | PI | - | P1 | Rate limits exist. `max_concurrent_jobs_per_user` is never read. | M3.10 |
| I5 | Retention purge job | S | NI | - | P1 | The setting exists (7 days); nothing deletes expired media. | M3.10 |
| I6 | Delete project and media with all objects | S | TE | - | P0 | | - |
| I7 | CI (backend lint, types, tests; Flutter format, analyze, tests) | Q | IM | - | P0 | Workflow exists; I did not check its latest remote run. | - |
| I8 | Monitoring, usage tracking, cost counters | C | NI | - | P1 | | P4.6 |

### J. Security, cloud and release (Stage 4)
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| J1 | Real accounts (one provider) | SP06 | NI | - | P0 | Development login only. | P4.1 |
| J2 | JWT with issuer, audience, expiry, subject | S | PI | - | P0 | Own HS256 tokens; no issuer or audience. | P4.1 |
| J3 | Multi-user isolation | S | TE | - | P0 | Two-user tests exist. | P4.1 |
| J4 | Private object storage (S3/R2) with signed URLs | SP06 | NI | - | P0 | Local filesystem only. | P4.2 |
| J5 | Queue on SQS or managed Redis | SP06 | NI | - | P1 | | P4.3 |
| J6 | Secret and dependency scanning | S | NI | - | P0 | Only an ad-hoc pattern check so far. | P4.6 |
| J7 | TLS, CORS allowlist, least-privilege database user | S | NI | - | P0 | | P4.4 |
| J8 | Slim non-root image | audit | NI | - | P1 | | P4.4 |
| J9 | Release signing, icon, version, store listing | RELEASE | NI | - | P0 | Debug-signed. | P4.7 |
| J10 | Backups, restore test, budget alerts | S · C | NI | - | P0 | | P4.4 |
| J11 | Terms, privacy, brand and trademark checks | RELEASE | NI | - | P0 | Needs a qualified reviewer. | P4.7 |
| J12 | iOS | RELEASE | NI | - | P3 | Needs macOS and Xcode. | later |

### K. Evaluation
| ID | Feature | Source | State | Phone | Pri | Gap / evidence | Milestone |
|---|---|---|---|---|---|---|---|
| K1 | Consented evaluation corpus (Hindi, Indian English, Hinglish) | Q · docs | NI | - | P0 | | S2.3 |
| K2 | Golden media tests | Q | PI | - | P1 | Synthetic clips and one real-speech clip. | M3.* |
| K3 | Real-device matrix (low, mid, high) | Q | PI | - | P1 | One high-end device. | M3.9 |

## 4. Defect register (from the phone session)

| ID | Defect | Evidence | Severity | Status |
|---|---|---|---|---|
| D-01 | Expired signed link leaves the player stuck, 70–79 % CPU, controls say "playing" | After 08:34:31 UTC replay got 403; screenshots 14, 15 | High | Fix in tree, unit-tested, not on the phone |
| D-02 | Story analysis timed out at 25 min on 49 segments | Worker log, `AI_TIMEOUT` after 1,502 s | High | Open |
| D-03 | Hindi and auto-detected clips transcribe as garbage | "Hi" and "3rd" segments | High | Open; cause unknown |
| D-04 | APK built for `127.0.0.1:8000`; works only over USB | APK strings; README | High | Fix in tree (server address setting, LAN script) |
| D-05 | `en-IN` rejected by Whisper | Three failed jobs for "2nd" | High | Fixed in tree, live-checked, phone PASS |
| D-06 | Landscape video exported as a thin band in a 9:16 frame | Export frame at 60 s | Medium | Open (C8) |
| D-07 | 42 pause cuts on one clip is a heavy review burden | Phone Cuts tab | Medium | Open (B4) |
| D-08 | A story job that fails because Ollama is down is not retried automatically | "1st", "3rd", "Hi" jobs | Medium | Open; Retry button exists |
| D-09 | No project thumbnails | Phone home screen | Low | Open (A8) |
| D-10 | Settings `max_concurrent_jobs_per_user`, `dev_auth_enabled` unused | grep | Low | Open |
| D-11 | The laptop is a single point of failure: Docker Desktop stops, Ollama must be started by hand | Several sessions | Medium (dev only) | Resolved by Stage 4 |

## 5. Preserve (do not rewrite without evidence)

- **FFmpeg export pipeline**: measured against Media3; Media3 had frame loss, an A/V offset and a rotation matrix (audit doc §12).
- **Edit manifest and its schema**, `EditDecisions` as the one model for preview and export, and the caption layout port with its golden test.
- **Separate story job** with explicit `ProviderError` codes, provenance on every analysis, no demo fallback.
- **Autosave, undo/redo and draft model**, **privacy and deletion paths**, rate limiting, error envelope, retry endpoint.
- **Test suites** (backend, Flutter, device E2E) and the CI workflow. Local-first Compose stack and its volumes.
- **All existing user data**: projects "1st", "2nd", "3rd", "Hi" and their transcripts, cuts and exports.

## 6. Uncommitted work (needs your approval to commit)

| Group | Files | State |
|---|---|---|
| `en-IN` language fix | `ai/transcription.py`, `ai/base.py`, `db/models.py`, `tests/test_whisper_language.py` | Tested, live-checked, phone PASS |
| Server address and connection diagnostics | `core/server_address.dart`, `server_address_dialog.dart`, `api_client.dart`, `providers.dart`, `main.dart`, `sign_in_screen.dart`, `settings_screen.dart`, `widgets.dart`, `tests` | Unit-tested, analyzer clean; not on the phone |
| Signed-link renewal | `shared/signed_video.dart`, `preview.dart`, `exports_screen.dart`, `tests` | Unit-tested; not on the phone |
| LAN setup | `scripts/dev-lan.ps1`, `docker-compose.yml` (loopback binds), `README.md` | Compose validated; the LAN path is untested from the phone |
| Docs | `PROJECT_AUDIT_AND_ROADMAP.md` (open issues), this file | |

## 7. Roadmap

Each milestone ends with tests, a phone check where it applies, a PASS/FAIL/NV result and an update to this file.

### Stage 2: reliable foundation

| ID | Outcome | Affected | Depends on | Phone check | Needs from you |
|---|---|---|---|---|---|
| **S2.0** | Pending work committed in meaningful pieces; database dumped before further changes | git, `D:\storyforge\backups` | - | - | Commit and push approval |
| **S2.1** | Preview and export survive link expiry; the app reaches the laptop over Wi-Fi | `signed_video.dart`, `preview.dart`, `exports_screen.dart`, server address UI, `dev-lan.ps1` | S2.0 | 6+ minute preview with a seek after expiry; export playback; Wi-Fi connection; Wi-Fi drop and reconnect | Approve an APK build (Docker stops for a few minutes) |
| **S2.2** | Long videos analyse reliably: progress per window, finished windows saved, no all-or-nothing timeout | `ai/story.py`, `workers/tasks.py`, `config.py`, mobile Story tab | S2.1 | "2nd" (3.7 min) completes or degrades with partial results | Choice between the options below |
| **S2.3** | Hindi and mixed-language quality measured; a defensible default per language | `ai/transcription.py`, `config.py`, `docs/AI_EVALUATION.md`, evaluation scripts | - | "Hi" and "3rd" re-run | Reference transcripts or consented clips |
| **S2.4** | Full import-to-export checklist on the phone, recorded | none (test only) | S2.1–S2.3 | Every row marked NV above | You pick a file in the real picker |
| **S2.5** | Existing projects and edits proven safe across upgrades | migrations, backups | S2.0 | Reopen all four projects after each step | - |

**S2.2 options (measure first, choose second).** The 3.7-minute clip sends all 49 segments in one model call; the model
generates about 2–3 tokens per second on this CPU, so the output length sets the run time.
(a) Time windows of 60–90 s of speech, each saved as it finishes, with a per-window timeout and progress; retry resumes at
the failed window. (b) A smaller output schema (fewer fields per beat) so each call generates less. (c) A named
"Local Draft" mode with a duration cap plus a normal mode for cloud models later. (d) A different local model, which needs a
download and your approval, and a benchmark before any decision. I recommend (a) and (b) together, measured on this clip first.

**S2.3 hypothesis to test, not conclude.** The Whisper prompt is an English filler sentence (`FILLER_PROMPT`). It may bias
or hallucinate on Hindi, and voice-activity filtering may mis-handle chanting or music. Test, on the same two clips:
current settings; no prompt; language forced to `hi`; `large-v3-turbo` (already on disk, no download). Report WER/CER against
your references per language, never one aggregate.

### Stage 3: complete the product, in dependency order

| ID | Outcome | Features | Depends on | Size |
|---|---|---|---|---|
| M3.1 | Exports leave the app: save to gallery, share sheet, retry failed render | G3, G4, G5 | S2.4 | S–M |
| M3.2 | Caption system: verbatim track, styles, Devanagari font, transcript correction | B9, B10, E2, E3 | S2.3 | L |
| M3.3 | Multi-clip editing: split, trim, reorder, merge, multi-source preview and export | A3, C7, C9 | S2.4 | XL |
| M3.4 | Aspect ratios and reframing: 9:16, 16:9, 1:1; fill or crop for landscape sources | C8, C10, G2 | M3.3 | L |
| M3.5a | Visual suggestions: live Openverse search, UI, select, reject, manual upload | D1, D2, D6 | S2.2 | L |
| M3.5b | Overlay rendering: PIP, cutaway, motion presets | D3, D4 | M3.5a, M3.4 | XL |
| M3.5c | Licence and attribution through to a credits file | D5 | M3.5a | M |
| M3.6 | Audio: music with ducking, fades, original vs enhanced | F2, F3 | M3.1 | L |
| M3.7 | Colour controls, contextual zoom, cut review bulk tools | B4, C11, C12, A7 | M3.4 | M–L |
| M3.8 | In-app recording and multi-clip capture | A2 | M3.3 | M |
| M3.9 | Polish: thumbnails, onboarding, accessibility, foldable layouts, low-end device pass | A8, H3–H8, K3 | all of the above | L |
| M3.10 | Local hardening: separate queues, quotas, retention job, resumable upload | A5, I2, I4, I5 | - | M |

Mapping to your lettered milestones: **A** = S2.1–S2.4 + M3.1 · **B** = M3.3, M3.4, M3.1 · **C** = M3.5, M3.6, B6–B8 · **D** = M3.9.

### Stage 4: production readiness (no cloud resource is created without your approval)

| ID | Outcome | Features | Depends on |
|---|---|---|---|
| P4.1 | One identity provider; JWT validation; two-user isolation tests; dev login removed outside development | J1–J3 | M3.10 |
| P4.2 | Private S3 or R2 storage with renewable signed URLs; migration of local media | J4 | P4.1 |
| P4.3 | Managed queue and workers; GPU or API option for Whisper and the language model so the public app does not depend on this laptop | J5, B12 | P4.2 |
| P4.4 | Infrastructure as code, TLS, CORS allowlist, least-privilege database user, backups with a restore test, budget alerts, slim non-root image | J7, J8, J10 | P4.3 |
| P4.5 | Real AI over the public internet, with cost per exported minute measured | B12 | P4.3 |
| P4.6 | Monitoring, usage counters, secret and dependency scans | I8, J6 | P4.4 |
| P4.7 | Release signing, store listing, legal review, brand check | J9, J11 | P4.6 |
| P4.8 | Install and use on a second Android device over a different internet connection; security, performance, compatibility sign-off | all | P4.7 |

## 8. Decisions and approvals needed

| # | Decision | Blocks |
|---|---|---|
| 1 | Approve committing the pending work (§6) | S2.0 |
| 2 | Approve an APK rebuild; the backend is down for a few minutes during the build | S2.1 |
| 3 | Pick a story-analysis strategy (S2.2 options) | S2.2 |
| 4 | Provide reference transcripts or consented Hindi, Hinglish and English clips | S2.3, K1 |
| 5 | Any model or font download (a larger language model, a Devanagari font after a licence check) | S2.2(d), M3.2 |
| 6 | Identity provider (Supabase Auth or Cognito) and storage (S3 or R2) | Stage 4 |
| 7 | AWS credit balance, expiry and eligible services; a monthly budget | P4.4 |
| 8 | Product name, domain and trademark review | P4.7 |

## 9. Change log

| Date | Change |
|---|---|
| 2026-11-26 | Created from the repository audit and the Z Flip 4 session. Absorbs audit doc §9–§12 for planning. |
