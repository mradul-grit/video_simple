# StoryForge architecture v2

Replaces the server-rendering design in `ARCHITECTURE.md` (kept for history). Build queue:
`docs/BUILD_PROMPTS.md`.

## Product flow
Import 2-3 clips -> auto-join in recording order -> about a minute of AI processing -> editor opens
with the suggested edit already playing -> user flips toggles -> Export -> save to gallery / share.

## Rules
1. **Video stays on the phone.** Only audio (48 kHz mono AAC, ~96 kbps, about 2.6 MB for 3:39) goes
   to the cloud. No video storage, no face recordings on servers.
2. **Decisions in Dart, pixels in native code.** `EditorDoc` + suggestions + category switches ->
   `EditDecisions.resolve` -> render plan (manifest v2). Android: the same plan drives Media3
   `CompositionPlayer` (preview) and `Transformer` (export), so preview matches export. iOS later
   maps the same plan to AVFoundation.
3. **The server only runs the AI pipeline.** It keeps jobs, results (a few days) and usage. The phone
   owns the edit.

## Components

```text
PHONE                                              CLOUD
Flutter UI, EditDoc, undo/redo, toggles            FastAPI: sign-in check, quotas, jobs
Local DB (Drift): projects, AI results             Worker, per clip:
Native media engine (Media3; AVFoundation later)     speech-to-text with word timestamps
  probe clips, extract audio ---- audio ---------->  voice cleanup (DeepFilterNet)
  face + brightness sampling                         pause detection on the cleaned audio
  real-time preview  <--+                          Worker, per project (all clips at once):
  hardware export    <--+-- same render plan         LLM: retakes, fillers, captions, hook,
Save to gallery, Share to Reels <-- JSON + clean --  image moments and search terms, music mood
                                    audio            image search (Pexels/Pixabay, cached)
                                                   Postgres: users, jobs, usage
                                                   Storage: uploaded audio, auto-deleted
```

| Layer | Choice |
|---|---|
| App UI | Flutter, Riverpod, GoRouter |
| Local data | Drift (SQLite); SharedPreferences for small settings only |
| Dart to native | Pigeon (`mobile/packages/media_engine`) |
| Android media | Media3 1.11 Transformer, CompositionPlayer, TextOverlay/BitmapOverlay, custom GlEffect; ML Kit face detection |
| iOS media (later) | AVFoundation, Core Image, Vision |
| Backend | FastAPI + Celery; queues `speech`, `audio`, `llm`, `assets` |
| Sign-in | Supabase Auth (Google; Apple when iOS ships) |
| Database, files | Supabase Postgres + private Storage bucket (Mumbai) |
| Hosting | Docker images on Google Cloud Run (asia-south1) + managed Redis |
| Speech-to-text | Sarvam / Deepgram Nova-3 Multilingual / Gemini 3.5 Transcribe, chosen by bake-off; faster-whisper for offline dev |
| LLM | Gemini 3.5 Flash-Lite, JSON schema output; Ollama for offline dev |
| Voice clarity | DeepFilterNet3 + FFmpeg loudnorm (-14 LUFS) |
| Images | Pexels + Pixabay via server proxy |
| Music | Licensed catalogue with sublicensing for user exports |
| Monitoring | Sentry, PostHog |

## Suggestion model (one shape for every toggle)

```jsonc
{
  "id": "s_42",
  "kind": "cut.silence",        // cut.filler, cut.retake, cut.offtopic, subtitle, caption, image, music, zoom
  "clip_id": "c_2",
  "start": 12.48, "end": 13.10, // seconds in the source clip
  "payload": {},
  "confidence": 0.91,
  "reason": "Said twice; keeping the second take",
  "status": "default",          // default follows the category switch; "on" / "off" override it
  "provenance": {"provider": "gemini", "model": "...", "job_id": "..."}
}
```

Effective state = item status, or the category switch when the item is `default`.

## Defaults
On: silence cuts (Pace = Natural), high-confidence fillers, subtitles, Clean voice, Auto light,
auto-zoom. Suggested (off until enabled): retakes, off-topic, captions, images, music.

## Kept from v1
`EditorDoc`, `EditHistory`, `EditDecisions`, the manifest idea, AI provider interfaces with
provenance and `ProviderError`, separate transcript and story jobs, job state machine, rate limits,
error envelope, pause and filler detection, caption grounding validator, caption layout logic.
The FFmpeg renderer stays as a reference renderer for parity checks only.

## Retired once on-device export works
Video upload and validation, signed video streaming, server render jobs, PATCH sync of cut and
caption decisions, story-analysis windowing.
