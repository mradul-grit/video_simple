---
inclusion: always
---
# Architecture steering

- See docs/ARCHITECTURE_V2.md. Monorepo: Flutter app + native media engine plugin + FastAPI backend + Celery workers.
- Video never leaves the phone. Only extracted audio is uploaded for AI. Do not add video upload or server storage of video.
- The on-device engine is the renderer: Media3 (Android) now, AVFoundation (iOS) later, both driven by the same render plan
  (manifest v2) for preview and export. The FFmpeg renderer is a reference renderer for parity checks only; do not add features to it.
- Edit logic lives in Dart (`EditDecisions.resolve` -> render plan). Native code executes the plan and holds no edit logic.
- The phone (Drift DB) owns projects, suggestions and edits. The server keeps users, jobs, AI results (a few days) and usage.
- Backend business logic must not depend directly on a specific vendor or model. Use adapters for storage, auth, queues,
  STT, LLM, voice cleanup, image search and music.
- Long-running work is asynchronous; job operations are idempotent and observable.
- Postgres for metadata, never binary media. Audio lives in private object storage and is deleted after processing (max 7 days).
- Do not use retired upstream FFmpegKit.
- UTC timestamps, UUID ids, explicit schema versions. API routes are versioned under /api/v1 and described in OpenAPI.
