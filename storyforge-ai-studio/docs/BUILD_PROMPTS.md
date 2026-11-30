# Build queue

Run in order. Each task: build, one check, one commit, one line in `CHANGELOG.md`.
Rules: `.kiro/steering/build-mode.md`. Architecture: `docs/ARCHITECTURE_V2.md`.

## Status

| ID | Task | Status | Blocked on |
|---|---|---|---|
| A1 | Save pending work, new branch | done | |
| A2 | Repair Flutter toolchain, target API 36 | done | |
| A3 | Architecture v2 doc + steering update | done | |
| B1 | Native media engine plugin (probe, audio, thumbnails) | done | |
| B2 | Drift store + multi-clip import | done (real picker UX: owner to try) | |
| B3 | Render plan (manifest v2) in Dart | done | |
| B4 | On-device preview and export | done | |
| B5 | Save to gallery and share | done (phone not verified) | |
| B6 | Audio-only analysis API | done | |
| B7 | Cloud speech-to-text providers + bake-off script | todo | API keys |
| B8 | Voice clarity + pause detection | todo | |
| B9 | Project LLM pass | done; needs a Gemini key to be useful | Gemini API key |
| B10 | Toggles UI + pace slider | done (light/music render in B13/B14) | |
| B11 | Subtitles and captions | done | |
| B12 | Image suggestions | todo | Pexels/Pixabay keys |
| B13 | Light, auto-zoom, reframing | light + zoom + reframe done; face detection next | |
| B14 | Music | mixing done; catalogue needs tracks | Licensed tracks |
| B15 | Real sign-in (Supabase) | todo | Supabase project |
| B16 | Deploy backend | todo | Cloud account |
| B17 | Quotas and costs | todo | |
| B18 | Release build | todo | Keystore, store listing |

## Prompts

### A1. Save the pending work
Dump the Postgres database to `D:\storyforge\backups`. Commit the pending work in groups:
(1) en-IN language fix + `test_whisper_language.py`, (2) server address setting and connection
diagnostics, (3) signed-link renewal, (4) `dev-lan.ps1` + Compose loopback binds + README,
(5) docs. Push the branch. Create `feat/on-device-v2` for all further work.

### A2. Fix the toolchain
Repair the damaged Flutter install by upgrading to current stable. Upgrade `pubspec.yaml`
dependencies to compatible versions, set compileSdk and targetSdk to 36, fix analyzer errors.
Check: `flutter analyze` clean, debug APK builds and opens on the Z Flip 4.

### A3. Switch the project to the new direction
Write `docs/ARCHITECTURE_V2.md` (video stays on the phone; audio-only cloud AI; Media3
CompositionPlayer + Transformer from one render plan; FastAPI + Celery AI pipeline; Supabase).
Update `.kiro/steering/architecture.md` (on-device engine is the renderer; FFmpeg is reference
only) and `.kiro/steering/product.md` (approval per category toggle plus per-item switches).

### B1. Native engine plugin
Flutter plugin `mobile/packages/media_engine`, Pigeon API, Android on Media3 1.11.
`probe(uri)`, `extractAudio(uri, outPath)` (48 kHz mono AAC 96 kbps, progress),
`thumbnails(uri, count, maxSize)`. content:// URIs with persistable permission. iOS stub.
Move the TransformerPoc logic in; drop the debug-only Gradle deps.
Check: probe + extractAudio on a real clip on the phone.

### B2. Local project store and multi-clip import
Drift tables: projects, clips, analysis_results, suggestions, edit_doc. Multi-select photo
picker without copying, probe, order by createdAt, drag to reorder, thumbnails. Replace
PrefsDraftStore. Home list reads Drift. Check: import 3 clips, reorder, kill app, order kept.

### B3. Render plan (manifest v2)
Schema v2: multiple sources, output size fields, fractional positions, tracks for segments,
subtitles, captions, images, voice, music, light. `EditDecisions.resolve` outputs the plan.
Check: one unit test, 3 clips with 2 cuts give the right segments and duration.

### B4. Preview and export on the phone
Media3 Composition from the plan: video sequence (clipping, fill crop, fps), audio sequence
(15 ms edge fades). CompositionPlayer into a Flutter texture; setPlan/play/pause/seek/position.
Transformer export (H.264 High ~12 Mbps, AAC 192 kbps) in a foreground service, progress,
cancel. Replace the editor's video_player. Check: preview + export 3 joined clips on the phone.

### B5. Save and share
Save to MediaStore `Movies/StoryForge`; Share sheet; Share to Reels intent (Facebook App ID
from build config; hidden without Instagram). Local exports list. Check: export, gallery, share.

### B6. Audio-only analysis API
`/api/v1/analysis-jobs`: create (signed audio upload URL), start, status/result + signed cleaned
audio URL. Queues: speech, audio, llm, assets. Delete audio after the job + daily 7-day purge.
Deprecate video upload/render/manifest routes. App: extract, upload, start, poll, store in Drift.
Check: one clip end to end on the phone with mock providers.

### B7. Cloud speech-to-text
Providers: Deepgram Nova-3 Multilingual, Sarvam saaras, Gemini 3.5 Transcribe, behind the
transcription interface. `scripts/stt_bakeoff.py` prints WER/CER and timing per provider.
Check: bake-off on 5 clips.

### B8. Voice clarity and pause detection
DeepFilterNet3 (delay compensated) + loudnorm to -14 LUFS / -1.5 dBTP; "clean" and "studio"
outputs. Pause detection on clean audio with word gaps, edges snapped to the energy minimum
within 80 ms. App: Off/Clean/Studio switch, press-and-hold for original.
Check: listen before/after on one noisy clip.

### B9. Project LLM pass
Gemini 3.5 Flash-Lite, JSON schema, once per project over the joined transcript: retakes,
fillers (incl. Hindi), off-topic, hook, captions, image moments, music mood. Grounding
validator; save as suggestions. Check: run on one real 3-minute recording.

### B10. Toggles UI and pace slider
Preview on top; chips Cuts, Subtitles, Captions, Images, Music, Light, Voice; bottom sheets
with category switch + per-item switches. Pace slider 0.35/0.2/0.1 s. Defaults as in the
architecture doc. Undo/redo; preview updates within 0.5 s. Check: toggle each chip on the phone.

### B11. Subtitles and captions
1-3 word chunks with current-word highlight, 4 presets, safe zones, Latin + Devanagari OFL font,
Devanagari/Roman option. Captions at top, editable. Media3 TextOverlay with Dart line breaks.
Check: export one Hinglish clip.

### B12. Image suggestions
`/api/v1/images/search` proxy for Pexels + Pixabay, cached 24 h; replace Openverse. 3 candidates
per moment, Full screen / Card layouts, own-photo option. BitmapOverlay with slow zoom and fade.
Check: add two images and export.

### B13. Light, auto-zoom, reframing
ML Kit face sampling at 2 fps on import. Auto / Ring light / Soft light presets + strength in one
GlEffect shader. Alternate 1.0/1.12 zoom per segment. Face-centred 9:16 crop for landscape.
Check: dim clip with light off vs on.

### B14. Music
`music_tracks` table + `GET /api/v1/music`; owner supplies 10-15 licensed tracks. Music sheet,
looping sequence, 2 s fade out, -18 dB ducking under speech via a time-aware AudioProcessor.
Check: export with music.

### B15. Real sign-in
Supabase Auth with Google; backend verifies JWT via JWKS (iss, aud, exp, sub). Dev login only
in development. In-app account deletion + web deletion page. Check: Google sign-in on the phone.

### B16. Deploy the backend
Slim non-root images, Supabase Postgres + Storage (S3 adapter), managed Redis, Cloud Run
asia-south1 scripts, Sentry, PostHog events. No resources created by the agent.
Check: health endpoint from the phone on mobile data.

### B17. Quotas and costs
Usage ledger, monthly free minutes, per-user concurrency, daily spend cap with Sentry alert,
optional Play Integrity. Check: 1-minute quota blocks the second clip.

### B18. Release build
Release keystore outside git, name, icon, 1.0.0, R8, HTTPS-only production API, privacy policy,
Data safety answers, remove deprecated routes and signed video code, run all suites once,
build the AAB. Check: release build full run on the phone.
