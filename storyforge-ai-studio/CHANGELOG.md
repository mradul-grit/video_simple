# Changelog

One line per build-queue task (see docs/BUILD_PROMPTS.md).

- A1 2026-11-27: DB backup `storyforge_a1_20261127_225647.dump`; pending work committed in 5 groups; branch `feat/on-device-v2`.
- A2 2026-11-27: Flutter 3.29.2 -> 3.50.1; Gradle 9.5.0, AGP 9.3.1, Kotlin 2.4.20, Java 17; compile/target SDK 36; file_picker 13, go_router 18, flutter_secure_storage 11. Debug APK installs and starts on the Z Flip 4 (no crash; UI not seen, phone locked).
- A3 2026-11-27: docs/ARCHITECTURE_V2.md; architecture and product steering switched to on-device rendering and per-category toggles.
- B1 2026-11-28: media_engine plugin (Pigeon, Media3 1.11.1): probe, persistable URI permission, audio extraction (48 kHz mono AAC 96 kbps), thumbnails; iOS stub; debug TransformerPoc removed. Phone: 8.6-min clip -> audio in 66.9 s (6.59 MB).
- B2 2026-11-28: Drift local store (projects, clips, analysis_results, suggestions, edit_docs); multi-clip import without copying (lifetime URI grant), recording-time order, drag reorder, thumbnails; home reads Drift; DriftDraftStore replaces SharedPreferences drafts. Phone: 3 clips imported, reorder survives DB reopen, cascade delete. Old server projects no longer listed.
- B3 2026-11-28: render plan (manifest v2): EDIT_MANIFEST.v2.schema.json + lib/features/editor/render_plan.dart (segments across clips, cuts by switches/status, output-time mapping, face-centred 9:16 crop, auto-zoom, voice/music/light/overlays). 3 unit tests pass; sample plans validate against the schema. Old EditDecisions untouched until B10.
- B4 2026-11-28: on-device preview (CompositionPlayer -> Flutter SurfaceProducer texture) and export (Transformer, H.264 High 12 Mbps + AAC 192 kbps, foreground service) from render plan v2; 15 ms edge fades; audio-only voice sequence with gaps for silent clips. Phone: 3 clips/5 segments/28.014 s plan -> preview plays and seeks, export 28.01 s in 7.3 s, 0 frames dropped vs source (source is VFR), picture fills 9:16. Output stored landscape with -90 rotation flag (displays 1080x1920). New Preview screen at /p/:id/preview.
- B5 2026-11-28: save to gallery (MediaStore Movies/StoryForge), system share sheet, Instagram Share to Reels (needs SF_META_APP_ID; 3-60 s), local Exports table (schema v2 migration) and Exports tab playing local files; preview screen records each export with a thumbnail. Phone check not verified.
