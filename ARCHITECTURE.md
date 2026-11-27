# StoryForge AI Studio: technical architecture

A description of how StoryForge is built today, how its parts interact, why they were chosen, and how the design is
meant to grow. Written from the source code on branch `fix/stabilization-m1` (HEAD `402d816`, plus 23 uncommitted
files) on 2026-11-26.

**Where this file sits.** The project lives in `storyforge-ai-studio/`. That folder already has its own, older
`ARCHITECTURE.md`, which this document does not replace or edit. Section 16.4 lists where that older file and the code
disagree. All paths below are relative to `storyforge-ai-studio/` unless they start with `video_simple/`.

**Status labels.**

| Label | Meaning |
|---|---|
| IMPLEMENTED | In the code on HEAD and exercised by a test or a real run |
| PARTIALLY IMPLEMENTED | Some of it exists; the gap is stated |
| PLANNED | Described in a spec or roadmap; no code |
| NOT IMPLEMENTED | Not present, and not yet planned in detail |
| NOT VERIFIED | Could not be confirmed from the code or a run |

"Uncommitted" means the code exists in the working tree but not on HEAD and is not in any installed APK.

## Table of contents

1. [Executive overview](#1-executive-overview)
2. [Product philosophy](#2-product-philosophy)
3. [Current system architecture](#3-current-system-architecture)
4. [Complete technology stack](#4-complete-technology-stack)
5. [Architecture diagrams](#5-architecture-diagrams)
6. [Mobile application architecture](#6-mobile-application-architecture)
7. [Backend architecture](#7-backend-architecture)
8. [AI architecture](#8-ai-architecture)
9. [Video processing and export architecture](#9-video-processing-and-export-architecture)
10. [Database and data flow](#10-database-and-data-flow)
11. [Authentication, security and privacy](#11-authentication-security-and-privacy)
12. [Infrastructure and deployment](#12-infrastructure-and-deployment)
13. [Technology choices and alternatives](#13-technology-choices-and-alternatives)
14. [Architecture decision register](#14-architecture-decision-register)
15. [Performance and hardware considerations](#15-performance-and-hardware-considerations)
16. [Current limitations and technical debt](#16-current-limitations-and-technical-debt)
17. [Future architecture and scalability](#17-future-architecture-and-scalability)
18. [Developer onboarding guide](#18-developer-onboarding-guide)
19. [Source code reference index](#19-source-code-reference-index)
20. [Glossary](#20-glossary)

---

## 1. Executive overview

StoryForge turns a talking-head recording into an edited vertical video. The user imports a clip on an Android phone.
A server on the developer's laptop transcribes it, finds pauses and story structure, and proposes cuts and captions.
The user reviews these in an editor on the phone. The server then renders the final MP4 with FFmpeg.

Architecturally it is a **thin-client, server-rendered** system:

- **Phone (Flutter):** UI, editing state, undo/redo, local draft, playback of the original and of exports.
- **API (FastAPI):** accounts, projects, uploads, signed links, job control, edit manifest storage.
- **Worker (Celery):** media validation, Whisper transcription, pause detection, story analysis (via Ollama), FFmpeg
  rendering.
- **Data:** PostgreSQL for metadata, Redis for the job queue and rate limits, the local filesystem for video files.

Everything runs on one Windows laptop in Docker Compose. Ollama runs directly on Windows. **Nothing is deployed to a
cloud, and there are no real user accounts.** The login is a development-only endpoint (section 11).

What works end to end today, on real data: sign-in, project creation, upload, English transcription, pause cuts, cut
review and adjustment, undo/redo, draft recovery, story analysis on short clips, caption editing, and a valid
1080x1920 export. The main gaps are long-video story analysis, Hindi transcription quality, getting an export out of
the app, and the visual-suggestion feature the product is built around (section 16).

## 2. Product philosophy

### 2.1 What it is for
From `PRODUCT_BRIEF.md`: help people who explain things on camera produce a polished Reel without becoming video
editors. The differentiator is meant to be story-aware visual suggestions placed at the right moment. That feature is
NOT IMPLEMENTED beyond a backend stub (section 8.6).

### 2.2 Principles visible in the code
These are implemented, not just stated:

- **Non-destructive editing.** The original upload is never changed (`storage_key .../original`). Edits live in
  `cut_proposals.accepted`, `editorial_captions.edited_text` and the versioned `edit_manifests` table. AI text is kept
  next to the user's version (`repositories/analysis_repo.py: edit_caption`).
- **No fake AI.** A real provider that fails raises `ProviderError` with a code (`ai/base.py`). The job fails visibly;
  it never falls back to demo text. Demo providers label every line `[DEMO]` (`ai/transcription.py: DemoTranscriber`).
- **Every AI result says where it came from.** Provenance (provider, model, `runs`, `is_demo`) is stored in
  `jobs.result` and shown in the app (`workers/tasks.py: _provenance`, `api/v1/analysis.py`).
- **User approves everything.** Cuts start unreviewed (`accepted = NULL`); captions are hidden until the user shows them.

### 2.3 Android first, iOS later
- **Android:** IMPLEMENTED. Built and run on an API 35 emulator and a Samsung Z Flip 4 (Android 14).
- **iOS:** NOT IMPLEMENTED. The Flutter project would allow an iOS build, but none has been made or tested, and it needs
  macOS and Xcode (`docs/RELEASE_CHECKLIST.md`).
- **Android-only code:** a debug-only Media3 Transformer experiment in Kotlin (section 9.6). Everything else is
  cross-platform Dart.

### 2.4 What runs where, and why

| Work | Where | Status |
|---|---|---|
| UI, editing state, undo/redo, draft | Phone | IMPLEMENTED |
| Caption line breaking for the preview | Phone (Dart port of the server layout) | IMPLEMENTED |
| Video preview playback | Phone (ExoPlayer via `video_player`) | IMPLEMENTED |
| Validation, transcription, pause detection, story analysis | Laptop worker | IMPLEMENTED |
| Final rendering | Laptop worker (FFmpeg) | IMPLEMENTED |
| On-device rendering | Phone (Media3 Transformer) | PARTIALLY IMPLEMENTED (debug experiment only) |

Inferred engineering rationale (from `ARCHITECTURE.md` in the project folder and the audit document; no decision record
explains it fully):
- one renderer gives the same output on every device;
- the models are too large and slow for most phones;
- FFmpegKit, the usual on-device FFmpeg wrapper, was retired upstream;
- server work keeps the phone cool and the app small.

The cost is that nothing works without the laptop. That is the main obstacle to a public app (section 17).

### 2.5 Local-first
The whole product runs with no paid service and no cloud account (`COST_AND_SERVICE_MATRIX.md`, Stage A). AI is local:
faster-whisper inside the worker, Ollama on the host. The storage, queue and AI providers sit behind small interfaces
so cloud versions can be added later (section 13). Only the AI providers are actually swappable today. Storage has one
adapter, and the queue is Celery-on-Redis with no abstraction over it.

## 3. Current system architecture

```text
Phone (Flutter app)
   |  plain HTTP (allowed in debug builds only; no TLS anywhere yet)
   |  USB: adb reverse tcp:8000  -> 127.0.0.1:8000 on the laptop
   |  Wi-Fi: http://<laptop Wi-Fi IP>:8000 (uncommitted setup, see 12.3)
   v
Laptop (Windows 11) --------------------------------------------------------------
   Docker Compose
     api      FastAPI + Uvicorn :8000   -> Postgres, Redis, media volume
     worker   Celery (concurrency 1)    -> Postgres, Redis, media volume, FFmpeg,
                                           faster-whisper, Ollama (host)
     postgres PostgreSQL 16 :5433 (host)
     redis    Redis 7 :6380 (host)
   Host
     Ollama   :11434 on 127.0.0.1 only, model llama3.2:3b
     D:\storyforge\models\whisper  -> mounted into the worker at /models/whisper
```

The API never does heavy work in a request. It writes a `jobs` or `render_jobs` row, queues a Celery task, and returns.
The phone polls `GET /jobs/{id}` or `GET /renders/{id}` until the job ends (`core/api_client.dart: pollUntil`).

## 4. Complete technology stack

Versions are the resolved ones in `mobile/pubspec.lock` and `backend/pyproject.toml` bounds. "Used" means imported
by application code.

### 4.1 Mobile

| Technology | Version | Role | Status |
|---|---|---|---|
| Flutter / Dart | 3.29.2 / SDK `^3.7.2` | App framework | IMPLEMENTED |
| flutter_riverpod | 3.3.2 | State management, dependency injection | IMPLEMENTED |
| go_router | 17.0.0 | Navigation, auth redirect | IMPLEMENTED |
| dio | 5.11.1 | HTTP client | IMPLEMENTED |
| flutter_secure_storage | 10.3.4 | Session token in Android Keystore | IMPLEMENTED |
| shared_preferences | 2.5.3 | Editor drafts; server address (uncommitted) | IMPLEMENTED |
| file_picker | 11.0.3 | Video import (system picker) | IMPLEMENTED |
| video_player / video_player_android | 2.10.1 / 2.8.15 (Media3 ExoPlayer 1.5.1) | Preview and export playback | IMPLEMENTED |
| DejaVu Sans Bold (bundled font) | file SHA-256 `a4c5bc45…` | Caption preview matching the export | IMPLEMENTED |
| Media3 Transformer / Effect | 1.5.1, `debugImplementation` only | On-device export experiment | PARTIALLY IMPLEMENTED |
| mocktail, flutter_test, integration_test | dev | Tests | IMPLEMENTED |
| Android toolchain | AGP 8.7.0, Kotlin 1.8.22, Java 11, minSdk 23 | Android build | IMPLEMENTED |

Not used, despite the older docs: Drift/SQLite, Freezed, json_serializable, `camera`, `image_picker` (section 16.4).

### 4.2 Backend

| Technology | Version bound | Role | Status |
|---|---|---|---|
| Python | `>=3.12` (image `python:3.12-slim`) | Runtime | IMPLEMENTED |
| FastAPI + Uvicorn | `>=0.115` / `>=0.30` | HTTP API | IMPLEMENTED |
| Pydantic v2 + pydantic-settings | `>=2.8` | Schemas, settings from env | IMPLEMENTED |
| SQLAlchemy 2 + psycopg 3 | `>=2.0` / `>=3.2` | Database access | IMPLEMENTED |
| Alembic | `>=1.13` | Migrations (`0001`, `0002`) | IMPLEMENTED |
| Celery + Redis client | `>=5.4` / `>=5` | Background jobs | IMPLEMENTED |
| PyJWT | `>=2.8` | Session tokens (HS256) | IMPLEMENTED |
| jsonschema | `>=4.23` | Edit manifest validation | IMPLEMENTED |
| httpx | `>=0.27` | Calls to Ollama and Openverse | IMPLEMENTED |
| boto3 | `>=1.35` | Intended for S3 | **Declared, never imported** |
| faster-whisper (extra `ai`) | 1.2.1 in the worker | Transcription | IMPLEMENTED (worker image only) |
| FFmpeg / ffprobe | Debian package in the image | Probe, pause detection, audio decode, render | IMPLEMENTED |
| ruff, mypy, pytest | dev | Lint, types, tests | IMPLEMENTED |

### 4.3 Services

| Service | Where | Role | Status |
|---|---|---|---|
| PostgreSQL 16 (alpine) | Compose | Metadata | IMPLEMENTED |
| Redis 7 (alpine, AOF on) | Compose | Celery broker and result store, rate-limit counters | IMPLEMENTED |
| Ollama + `llama3.2:3b` | Windows host | Story analysis | IMPLEMENTED (started by hand) |
| Openverse API | Internet | Image search for visual suggestions | PARTIALLY IMPLEMENTED (never run live) |
| ComfyUI, Pixabay, Pexels, S3 | - | Settings exist, no code uses them | NOT IMPLEMENTED |

## 5. Architecture diagrams

### 5.1 Overall system

```mermaid
flowchart LR
  subgraph Phone["Android phone"]
    UI[Flutter UI]
    ST[(Secure storage: token)]
    SP[(SharedPreferences: drafts)]
    VP[ExoPlayer preview]
  end
  subgraph Laptop["Windows laptop"]
    subgraph Compose["Docker Compose"]
      API[FastAPI api :8000]
      W[Celery worker]
      PG[(PostgreSQL)]
      RD[(Redis)]
      MV[(media_data volume)]
    end
    OL[Ollama :11434]
    MD[(Whisper models on D:)]
  end
  UI -- REST + JWT --> API
  VP -- signed GET link --> API
  API --> PG
  API -- enqueue --> RD
  RD --> W
  W --> PG
  W --> MV
  API --> MV
  W -- HTTP JSON --> OL
  MD --> W
  UI --- ST
  UI --- SP
```

The phone talks only to the API. The worker does every slow task and is the only part that talks to Ollama. Videos
sit in one Docker volume that both the API (serving files) and the worker (reading and writing them) mount.

### 5.2 Mobile-to-backend request

```mermaid
sequenceDiagram
  participant S as Screen (ConsumerWidget)
  participant P as Riverpod provider
  participant C as DioStoryForgeApi
  participant A as FastAPI
  S->>P: ref.watch(projectsProvider)
  P->>C: listProjects()
  C->>A: GET /api/v1/projects (Authorization: Bearer JWT)
  A->>A: get_current_user, rate limit, owner filter
  A-->>C: 200 JSON, or {error, request_id}
  C-->>P: models / ApiException
  P-->>S: AsyncData / AsyncError -> ErrorView with Try again
```

Screens never call HTTP directly. They watch providers (`core/providers.dart`), which call the client
(`core/api_client.dart`). The client turns every failure into `ApiException` with a user-safe message. It retries
nothing by itself, except in `pollUntil`, which keeps polling through dropped requests and 5xx answers.

### 5.3 Import and upload

```mermaid
sequenceDiagram
  participant U as User
  participant App
  participant API
  participant St as Storage endpoint
  participant W as Worker
  U->>App: Choose video (system photo picker)
  App->>U: "Upload this video?" consent dialog
  App->>API: POST /projects/{id}/media/upload-url {filename, type, bytes}
  API-->>App: signed PUT link (HMAC, 5 min, byte cap)
  App->>St: PUT /storage/upload (streamed file, no auth header)
  St->>St: verify token, stream to temp, enforce cap, move to key
  App->>API: POST /media/complete
  API->>W: queue run_media_validation
  App->>API: poll GET /jobs/{id}
  W->>W: magic bytes, ffprobe streams, size, duration, SHA-256
  W-->>API: media ready or failed (code)
```

The file is streamed from disk, never loaded into memory (`api_client.dart: uploadVideo`, `api/v1/storage.py: upload`).
The upload link carries its own HMAC signature, so the session token is not sent to the storage endpoint. Validation
happens after upload, in the worker (`services/ingest.py: validate_media_asset`).

### 5.4 Transcription and story analysis

```mermaid
flowchart TD
  A[POST /projects/id/analysis] --> B[jobs row: transcribe, idempotency key]
  B --> C[run_analysis]
  C --> D[FFmpeg decode to 16 kHz PCM]
  D --> E[faster-whisper small int8, VAD, word timestamps]
  E --> F[ffmpeg silencedetect -> pause cuts]
  E --> G[word timestamps -> filler cuts]
  F & G --> H[(save segments + measured cuts, job completed)]
  H --> I{speech found?}
  I -- yes --> J[jobs row: story_analyse]
  J --> K[run_story_analysis]
  K --> L[windows of transcript segments]
  L --> M[Ollama /api/chat, JSON schema, temperature 0.2]
  M --> N[validate: indexes, grounding, copies, numbers]
  N --> O[(story_beats, editorial_captions, removal cuts)]
  M -- error --> P[job failed, AI_* code, retryable unless permanent]
```

Transcription and story analysis are two separate jobs. A story failure therefore never destroys a finished
transcript. The second job starts only after the transcript is saved (`workers/tasks.py` lines 128-152).

### 5.5 Editing and preview

```mermaid
flowchart LR
  AN[GET /analysis] --> DOC[EditorDoc]
  DR[(Local draft)] --> DOC
  DOC --> H[EditHistory, 100 steps]
  DOC --> ED[EditDecisions.resolve]
  ED --> PV[Preview: skip accepted cuts, draw caption]
  ED --> TL[Timeline + result line]
  DOC --> AS[Autosave]
  AS --> DR
  AS -- PATCH cuts/captions, 700 ms debounce --> API[(Server)]
```

Every change produces a new `EditorDoc` (`features/editor/editor_doc.dart`), pushed onto a 100-step history. The
`Autosave` class writes it to the device at once and sends changed cuts and captions to the server after 700 ms. Both
the preview and the export manifest come from `EditDecisions`, so they cannot disagree about which cuts or captions
apply.

### 5.6 Final export

```mermaid
sequenceDiagram
  participant App
  participant API
  participant W as Worker
  App->>App: EditDecisions.toManifest()
  App->>API: PUT /edit-manifest {expected_version}
  API->>API: JSON schema + semantic rules; 409 if version moved
  App->>API: POST /projects/{id}/renders {version, preset: "preview"}
  API->>W: run_render
  W->>W: caption layout, FFmpeg filtergraph, libx264/AAC, faststart
  W->>W: ffprobe the output, then publish to renders/{id}/output.mp4
  App->>API: poll GET /renders/{id}
  App->>API: POST /exports/{id}/download-url
  App->>App: play signed link in ExportPlayerScreen
```

The app saves the manifest only when the user exports, retrying once on a version conflict
(`editor_screen.dart` lines 215-224). The output is checked with ffprobe before the job is marked complete. A file
that fails the check is never listed as an export.

### 5.7 Authentication and media access

```mermaid
sequenceDiagram
  participant App
  participant API
  App->>API: GET /system/info (environment must be "development")
  App->>API: POST /auth/dev-login {email}
  API-->>App: JWT HS256 {sub, email, exp 24h}
  App->>App: store in flutter_secure_storage
  App->>API: POST /media/{id}/preview-url (Bearer JWT, owner check)
  API-->>App: /api/v1/storage/serve?key&expires&token (HMAC, 5 min)
  App->>API: GET signed link (no JWT; ExoPlayer range requests)
  API-->>App: 200 / 206 file bytes, or 403 after expiry
```

Two credentials exist. The JWT proves who the user is to the API. The HMAC signed link proves that one specific file
may be read until a time. The signed link is not tied to a user: anyone holding it can use it until it expires. That is
standard for signed links, which is why they are short.

### 5.8 Background jobs and queue

```mermaid
flowchart LR
  API -- apply_async task_id=job.id --> Q[(Redis: single default queue)]
  Q --> W[Celery worker, concurrency 1, prefetch 1, acks_late]
  W --> V[run_media_validation]
  W --> T[run_analysis]
  W --> S[run_story_analysis]
  W --> R[run_render]
  W --> X[run_visual_search]
  W -- status, stage, progress --> PG[(jobs / render_jobs)]
  App -- poll --> API --> PG
```

All tasks share one queue and one worker process (`workers/celery_app.py`; Compose runs `--concurrency=1`). A
25-minute story analysis therefore blocks every validation and render behind it. `acks_late` means a task that
crashes the worker is delivered again. Each task re-checks its job's state before writing, so a cancelled job stays
cancelled (`services/job_state.py: advance`).

## 6. Mobile application architecture

### 6.1 Structure
`mobile/lib/` has 29 files, about 5,800 lines.

| Folder | Contents |
|---|---|
| `app/` | `app.dart` (MaterialApp.router), `router.dart` (GoRouter), `shell.dart` (bottom tabs), `theme.dart` |
| `core/` | `api_client.dart` (interface + Dio implementation, `pollUntil`), `models.dart` (hand-written JSON models), `providers.dart`, `config.dart`, `server_address.dart` (uncommitted) |
| `features/auth/` | Sign-in screen; server address dialog (uncommitted) |
| `features/projects/` | Home, new project, project screen (upload, analysis) |
| `features/editor/` | Editor screen, preview, timeline, panels, editing model, autosave, caption layout, manifest building |
| `features/exports/` | Export list and player |
| `features/settings/` | Server facts and sign-out |
| `shared/` | `widgets.dart` (loading, message, error views, buttons); `signed_video.dart` (uncommitted) |

### 6.2 State management (Riverpod 3) - IMPLEMENTED
About 20 providers in `core/providers.dart`, `features/editor/autosave.dart` and `features/projects/project_screen.dart`:

- **Infrastructure:** `apiProvider`, `tokenStoreProvider`, `draftStoreProvider` and `videoPickerProvider`. Tests
  override these with fakes (`test/fakes.dart: pumpApp`).
- **Session:** `sessionProvider` (`SessionController`), an `AsyncNotifier` holding the token.
- **Data:** `projectsProvider`, `projectProvider`, `mediaProvider`, `analysisProvider` and `exportsProvider`, mostly
  `FutureProvider.autoDispose.family`.
- **Editor copy:** `editorAnalysisProvider` exists so a reopened editor always fetches fresh data. Sharing
  `analysisProvider` would have shown the stale copy that the project screen held.

The editor's working state is not in Riverpod. It lives in the editor screen's `State` as an `EditorDoc` plus
`EditHistory` (`editor_screen.dart`).

### 6.3 Navigation (GoRouter 17) - IMPLEMENTED
`app/router.dart`. Routes: `/loading`, `/sign-in`, a three-tab shell (`/`, `/exports`, `/settings`), `/new`,
`/projects/:id`, `/projects/:id/editor`. A redirect sends signed-out users to `/sign-in` and signed-in users away
from it. It listens to `sessionProvider` through `_SessionListenable`.

### 6.4 API communication - IMPLEMENTED
`DioStoryForgeApi` (`core/api_client.dart`): base URL `<server>/api/v1`, 10 s connect timeout, 30 s receive timeout,
bearer token on each call. Errors become `ApiException`:
- 401 asks the user to sign in again;
- other statuses use the server's `detail` text;
- no HTTP answer gives "can't reach". The uncommitted version names the address tried and the reason (refused,
  timeout, cleartext blocked) and flags `isConnection` (`core/server_address.dart: connectionFailureReason`).

The server address comes from the build flag `--dart-define=SF_API_BASE_URL`, default `http://10.0.2.2:8000`
(`core/config.dart`). The uncommitted change lets the user override it on the device (section 12.3).

### 6.5 Authentication and session - IMPLEMENTED (development only)
- **Sign-in:** `features/auth/sign_in_screen.dart` shows the development sign-in only when `/system/info` reports
  `environment == "development"`.
- **Token storage:** `SecureTokenStore` (`core/providers.dart`) keeps the token in `flutter_secure_storage`, which on
  Android means Keystore-backed encrypted preferences.
- **Persistence:** the session survived a force-stop on the phone (2026-11-26).
- **Expiry:** the 24 h token is not refreshed. NOT VERIFIED: whether a 401 now signs the user out. The audit lists this
  as open (bug 9).

### 6.6 Video playback and preview
- **Player:** `video_player` with ExoPlayer, streaming the original through a signed link. There is no proxy or
  low-resolution preview file.
- **Result preview:** `features/editor/preview.dart` skips accepted cuts during playback by seeking past them in the
  position listener. It draws the active caption with the same geometry as the renderer.
- **Expiry handling:**
  - **HEAD and the installed APK:** once the 5-minute link expires, the next range request gets HTTP 403. ExoPlayer
    errors out and the preview shows a spinner forever. Observed on the phone.
  - **Uncommitted fix:** `shared/signed_video.dart: SignedVideoSession` fetches a new link and resumes at the same
    position. After 3 failures in 2 minutes it shows a static "Preview unavailable" with Retry. Unit-tested; NOT
    VERIFIED on the phone. The export player uses the same class.

### 6.7 Editing model and timeline - IMPLEMENTED
- `editor_doc.dart`: `EditorDoc` (immutable maps of `CutEdit` and `CaptionEdit`, plus `CaptionStyle`) and
  `EditHistory` (up to 100 steps). `absorb` and `withMissingFrom` merge server data without losing local edits.
- `edit_decisions.dart`: `EditDecisions.resolve`, `captionAt`, `toManifest`. This is the one place that decides what
  the result contains.
- `edit_plan.dart`: builds the manifest's video track from kept ranges and the caption track (`CaptionItem`, 120-char
  limit, `lines` from the caption layout).
- `timeline.dart`: cut segments, selection and handle drags. A custom gesture recognizer lets a handle drag win over the
  scroll view, including drags shorter than the touch slop. Resolution is 0.1 s.
- `caption_layout.dart`: Dart port of `backend/app/services/captions.py` (1080x1920 canvas, safe zones, pixel-width
  wrapping). A golden fixture generated from the Python code keeps the two identical (`test/caption_layout_test.dart`).

### 6.8 Local persistence and draft recovery - IMPLEMENTED
- **Drafts:** `PrefsDraftStore` (`autosave.dart`) saves the whole `EditorDoc` as JSON under `sf_editor_draft_<projectId>`
  in SharedPreferences.
- **Server sync:** cut and caption decisions go to the server through `PATCH /cuts/{id}` and `PATCH /captions/{id}`.
  Network failures and 5xx retry after 5 s. A 4xx is treated as a real refusal and is not retried.
- **What stays only on the device:** caption style (position, size) until export, when it goes into the manifest.
- **Evidence:** both edits survived a force-stop on the phone, and the server held them (2026-11-26).

### 6.9 File picking, media and permissions - IMPLEMENTED
- **Picker:** `FilePicker.pickFiles(type: FileType.video)` (`project_screen.dart`). On Android 14 this opens the system
  photo picker, which needs no storage permission.
- **Permissions:** the main manifest declares only `INTERNET`. Debug builds add `usesCleartextTraffic="true"`
  (`android/app/src/debug/AndroidManifest.xml`); profile and release builds do not allow plain HTTP.
- **Not present:** in-app camera recording, gallery save and the share sheet (NOT IMPLEMENTED).

## 7. Backend architecture

### 7.1 Layers

| Layer | Folder | Responsibility |
|---|---|---|
| HTTP | `app/api/` | Routers, auth dependency, rate limits, error envelope |
| Domain | `app/domain/` | Pydantic schemas, manifest rules, timeline helpers |
| Data | `app/db/`, `app/repositories/` | SQLAlchemy models, query functions |
| Services | `app/services/` | Ingest, renderer, captions, job state |
| Media | `app/media/` | ffprobe, pause detection |
| AI | `app/ai/` | Provider interfaces and implementations |
| Storage | `app/storage/` | Object-storage protocol and local adapter |
| Workers | `app/workers/` | Celery app and tasks |

Routers call repositories and services directly. There is no separate application-service layer, so business logic
lives partly in route handlers and partly in `workers/tasks.py` (658 lines).

### 7.2 Routes (all under `/api/v1`)

| Router | Routes |
|---|---|
| `health.py` | `GET /health/live`, `GET /health/ready` (database and queue checks) |
| `system.py` | `GET /system/info` (environment, limits, providers, demo flag) |
| `auth.py` | `POST /auth/dev-login` (development only) |
| `projects.py` | `POST /projects`, `GET /projects`, `GET/PATCH/DELETE /projects/{id}` |
| `media.py` | `POST /projects/{id}/media/upload-url`, `POST .../complete`, `GET .../media`, `POST .../media/{mid}/preview-url`, `DELETE .../media/{mid}` |
| `analysis.py` | `POST /projects/{id}/analysis`, `GET .../analysis`, `PATCH .../cuts/{id}`, `PATCH .../captions/{id}` |
| `jobs.py` | `GET /jobs/{id}`, `POST /jobs/{id}/cancel`, `POST /jobs/{id}/retry` |
| `manifest.py` | `GET .../edit-manifest`, `POST .../edit-manifest/validate`, `PUT .../edit-manifest` |
| `renders.py` | `POST /projects/{id}/renders`, `GET /renders/{id}`, `GET /projects/{id}/exports`, `POST /exports/{id}/download-url` |
| `visual.py` | `POST .../visual-search`, `GET .../visual-suggestions`, `POST .../visual-suggestions/{id}/select` |
| `storage.py` | `PUT /storage/upload`, `GET /storage/serve` (mounted only when `STORAGE_BACKEND=local`) |

### 7.3 Authorization - IMPLEMENTED
`get_current_user` (`api/deps.py`) decodes the bearer JWT and loads the user. Every project-scoped router has an
`_assert_project` helper filtering on `Project.owner_id == user.id` (`analysis.py`, `media.py`, `manifest.py`,
`renders.py`, `visual.py`); jobs use `_owned_job`. Another user's resource answers 404, not 403, so its existence is
not revealed. Tests cover this for projects, media, cuts, captions, manifests and exports
(`tests/test_auth_projects.py`, `test_media_ingest.py`, `test_analysis_manifest.py`, `test_captions.py`,
`test_render.py`).

### 7.4 Background jobs - IMPLEMENTED

| Task | Triggered by | Retries |
|---|---|---|
| `run_media_validation` | `POST /media/complete` | via `POST /jobs/{id}/retry` |
| `run_analysis` (transcribe) | `POST /analysis` | auto on `OSError` (3, backoff); manual retry |
| `run_story_analysis` | end of `run_analysis` | auto on `OSError` (3); manual retry |
| `run_render` | `POST /renders` | no automatic retry |
| `run_visual_search` | `POST /visual-search` | auto on `OSError` (2) |

- **Idempotency:** `jobs.idempotency_key` is unique per project (`uq_job_idempotency`).
- **Retry limits:** `Job.retryable` allows a retry only for failed validation, transcription and story jobs, with a
  non-permanent code and retries left (`max_retries = 3`).
- **Cancellation:** a cancel writes `cancelled` atomically; workers check before every write (`services/job_state.py`).

### 7.5 Redis and the queue - IMPLEMENTED
- **Celery:** Redis is both broker and result backend (`workers/celery_app.py`), with JSON serialisation and UTC.
- **Task id:** the Celery task id is the job's database id, so a retry re-queues the same logical job.
- **Rate limits:** Redis also holds the fixed-window counters (`api/ratelimit.py`). Limits are per user per minute:
  projects 20, upload grants 20, analysis 10, visual search 10, renders 10, retries 10. Dev login is 10 per minute per
  IP.
- **Outages:** if Redis is down the limiter lets requests through and logs a warning (fail-open).

### 7.6 PostgreSQL access - IMPLEMENTED
SQLAlchemy 2 typed models (`db/models.py`), sessions through `get_db` (`db/base.py`). Schema changes go through
Alembic (`migrations/versions/0001_initial_schema.py`, `0002_ai_provenance_and_beat_role.py`). CI runs tests on both
SQLite and PostgreSQL and checks a migration round trip (`video_simple/.github/workflows/storyforge-ci.yml`).

### 7.7 Media storage - IMPLEMENTED (local only)
- **Interface:** `ObjectStorageProtocol` (`storage/protocol.py`).
- **Adapter:** only one exists, `LocalFilesystemStorage` (`storage/local.py`). Its `_safe_path` resolves every key
  inside the root and rejects path traversal.
- **Key layout:** `projects/{project_id}/media/{media_id}/original` and
  `projects/{project_id}/renders/{render_id}/output.mp4`.
- **Other backends:** `storage/factory.py: get_storage` raises for anything but `local`; S3 is NOT IMPLEMENTED.

### 7.8 Errors - IMPLEMENTED
- **Envelope:** `api/errors.py` returns `{"error": {code, message, field_errors, retryable}, "request_id", "detail"}`.
  `detail` is kept for older clients.
- **Request ids:** a client-supplied `X-Request-Id` is kept if it is safe (`^[A-Za-z0-9._\-]{1,64}$`); otherwise one is
  generated.
- **Retryable statuses:** 429, 500, 502, 503 and 504.
- **Job failures:** these carry a safe `message` and an `error_code`, never a stack trace.

## 8. AI architecture

### 8.1 Provider model - IMPLEMENTED
- **Interfaces and provenance:** `ai/base.py` defines `ProviderInfo` (kind, name, model, `runs`: local, cloud or demo)
  and `ProviderError` (code + safe message).
- **Selection:** `ai/registry.py` picks providers from settings: `TRANSCRIPTION_PROVIDER` is `mock` or
  `faster_whisper`, and `LLM_PROVIDER` is `mock` or `ollama`. An unknown name is a configuration error, never a
  fallback.
- **Error codes:** `AI_NOT_CONFIGURED`, `AI_MODEL_MISSING` and (uncommitted) `AI_UNSUPPORTED_LANGUAGE` are permanent.
  `AI_UNAVAILABLE`, `AI_TIMEOUT`, `AI_INVALID_OUTPUT` and `AI_FAILED` can be retried.

### 8.2 Transcription - IMPLEMENTED
`ai/transcription.py: FasterWhisperTranscriber`. Its settings come from `config.py` and the Compose environment:

| Setting | Value |
|---|---|
| Model | `small`, `int8`, CPU, 4 threads |
| Model location | loaded offline from `WHISPER_MODEL_DIR/<name>`; the models are on `D:` |
| Decoding | `beam_size=5`, `word_timestamps=True`, `vad_filter=True` |
| Initial prompt | an English sentence full of fillers (`FILLER_PROMPT`), so "um" and "uh" survive for filler detection |
| Audio input | decoded by FFmpeg to PCM (`ai/audio.py`), because PyAV 19 broke faster-whisper's own decoder |

- **Model cache:** one model per worker process (`_MODELS` with a lock).
- **Output:** segments with text, timestamps, mean word probability as confidence (0–1), the detected language and its
  probability. Segments are saved to `transcript_segments`.

### 8.3 Language normalisation
- **On HEAD:** the project's `language_preference` goes to Whisper unchanged, except `auto`, which becomes `None`. The
  app offers `en-IN`, which Whisper rejects. Every transcription of that project failed on the phone.
- **Uncommitted fix:** `whisper_language()` keeps only the language part (`en-IN` to `en`, `hi_IN` to `hi`).
  - Mixed Hindi + English (`hi-en`) goes to automatic detection.
  - An unsupported code fails with `AI_UNSUPPORTED_LANGUAGE`.
  - Checked against faster-whisper's own list of 100 codes by a test inside the worker.
  - Verified live on the phone: a 3:39 clip transcribed, 49 segments, mean confidence 0.88.

### 8.4 Story analysis - IMPLEMENTED (short clips), FAILING (long clips)
`ai/story.py: OllamaStoryAnalyser`:
- **Request:** a `POST /api/chat` to Ollama (`OLLAMA_BASE_URL=http://host.docker.internal:11434`, model `llama3.2:3b`,
  `num_ctx` 4096, temperature 0.2, seed 7). The response format is constrained by a JSON schema (`SCHEMA`).
- **Transcript input:** speech segments only, numbered `[sequence] text`, split into windows of
  `STORY_WINDOW_SEGMENTS=60` segments.
- **Output:** beats with roles (hook, key_point, tangent and others), captions tied to segment indexes, and removal
  suggestions.
- **Validation:** `validate_story` rejects bad indexes and overlaps. It scores how well each caption is grounded in the
  transcript: below 0.34 it is dropped, below 0.6 it is flagged. It rejects captions copied word for word and numbers
  not present in the speech (`_numbers` handles spelled-out numbers).
- **Malformed JSON:** retried once.
- **Saved as:** `story_beats`, `editorial_captions` and `cut_proposals` of type `removal`. Only unreviewed cuts of story
  types are replaced (`save_cut_proposals(only_types=STORY_CUT_TYPES)`).

**Bottleneck (measured):** about 2–3 output tokens per second on the laptop CPU, which works out to 6–9 minutes per
minute of speech (`PROJECT_AUDIT_AND_ROADMAP.md` §12).
- **The failing case:** the phone's 3.7-minute clip has 49 segments, under the 60-segment window, so it went to the
  model as one call.
- **Result:** the call timed out at 1,500 s (`OLLAMA_TIMEOUT_SECONDS`) with `AI_TIMEOUT`.
- **Why nothing was kept:** there is no partial save inside a window.

### 8.5 Pause and filler detection - IMPLEMENTED
- **Pauses:** `media/pauses.py` runs FFmpeg `silencedetect` on the real audio and parses the log. Cuts keep 0.15 s
  padding on each side (`EDGE_PADDING_SECONDS`). On the phone clip it proposed 42 pause cuts for 3.6 minutes.
- **Fillers:** `ai/fillers.py` finds filler words from Whisper word timestamps, clamped to the neighbouring words.
  Recall on real disfluent speech is NOT VERIFIED; there is no evaluation set.

### 8.6 Visual suggestions - PARTIALLY IMPLEMENTED
- **Backend:** `run_visual_search` queries `https://api.openverse.org/v1/images/` with `license_type=commercial`,
  normalises licences (`_normalise_license`) and stores `visual_suggestions` with creator, licence and attribution.
- **Not built:** never run live, no app screen, no renderer support. Picture-in-picture and cutaway exist only as an
  enum (`VisualLayout`).

### 8.7 Results and persistence
- **AI output:** stored in normal tables, never as a blob.
- **Provenance:** in `jobs.result` (migration `0002`).
- **Review state:** `GET /projects/{id}/analysis` returns segments, beats, cuts, captions, provenance and the latest story
  job's status, with `retryable`.
- **User decisions survive re-analysis:** a reviewed cut is never overwritten (`analysis_repo.save_cut_proposals`).

### 8.8 Current AI limitations
- Long videos cannot get story analysis on this laptop (8.4).
- Hindi and auto-detected clips gave unusable transcripts on the phone (repeated "ॐ", garbled Devanagari).
  - **Cause:** NOT VERIFIED.
  - **Candidates:** the English prompt, VAD on chanting or music, the `small` model, short-clip language detection.
- No evaluation corpus exists for Hindi, Indian English or Hinglish (`docs/AI_EVALUATION.md`), so no accuracy claim can
  be made for them.
- A story job that fails because Ollama is down is not retried when it comes back; the user has to tap Retry.

## 9. Video processing and export architecture

### 9.1 FFmpeg's roles - IMPLEMENTED
All FFmpeg calls use argument lists, never a shell. Numbers placed in filtergraphs are formatted by a helper (`_num`).

| Use | Where |
|---|---|
| Probe streams, duration, rotation | `media/probe.py` (ffprobe, 60 s timeout) |
| Pause detection | `media/pauses.py` (`silencedetect`) |
| Audio decode for Whisper | `ai/audio.py` |
| Final render | `services/renderer.py: build_command`, `render_manifest` |
| Output verification | `renderer.py` (ffprobe: H.264, AAC, yuv420p, size) |

### 9.2 Preview versus final render
- **No server-side preview render exists.** The editor "preview" plays the original upload and skips cuts in the
  player.
- **The export uses the lowest preset.** The renderer has three presets, and the app always asks for `preview`
  (`editor_screen.dart:224`), so every export so far used the lowest one.

| Preset | x264 CRF | x264 preset | Max video bitrate | Audio |
|---|---|---|---|---|
| `preview` | 28 | veryfast | 2,500 kbit/s | AAC 128 kbit/s |
| `balanced` | 23 | medium | 6,000 kbit/s | AAC 192 kbit/s |
| `high` | 18 | slow | 12,000 kbit/s | AAC 256 kbit/s |

### 9.3 Encoding and geometry - IMPLEMENTED
- **Canvas:** fixed at `OUTPUT_WIDTH=1080`, `OUTPUT_HEIGHT=1920`. Every source is scaled to fit and padded with black
  (`scale=...:force_original_aspect_ratio=decrease,pad=...,setsar=1`).
- **Landscape sources:** a landscape phone clip ends up as a band in the middle of the vertical frame (observed).
- **Cuts:** kept ranges are trimmed and joined with `concat`.
- **Frame rate:** `fps` comes from the manifest (30 by default). **Pixel format:** `yuv420p`.
- **Container:** MP4 with `-movflags +faststart`. Confirmed on a phone export: the `moov` box is before `mdat`.
- **Audio:** resampled to 48 kHz stereo AAC. When the manifest asks for them, it adds a high-pass filter, `afftdn`
  noise reduction, `loudnorm` (target LUFS from the manifest, true peak −1.5) and `alimiter`.
- **Colour:** `eq` brightness and contrast are supported in the filter but have no editor controls.
- **Other aspect ratios:** 16:9 and 1:1 are NOT IMPLEMENTED. The manifest schema pins 1080x1920.
- **4K:** NOT IMPLEMENTED (section 17.7).

### 9.4 Captions - IMPLEMENTED
- **Layout:** `services/captions.py` lays out editorial captions with real font metrics, read from the TTF's
  `cmap` and `hmtx` tables. It wraps by pixel width, places captions in safe zones, and computes frame-exact
  enable windows.
- **Burn-in:** it writes each caption to a text file and emits `drawtext` filters. FFmpeg runs inside the render temp
  directory, so those relative file paths work.
- **Lines from the app:** the app's `lines` are used only if they pass the same width checks (`client_lines`).
- **Font:** `CAPTION_FONT_PATH`, else the first installed candidate (DejaVu Sans Bold in the image). Text the font can't
  draw (Devanagari, for example) is rejected with an error. **Overlays** other than captions are NOT IMPLEMENTED.

### 9.5 Export storage, playback and signed links - IMPLEMENTED
- **Publishing:** the output is written to a temp directory, verified, then moved to
  `projects/{id}/renders/{render_id}/output.mp4`. A project deleted mid-render never ends up with an export
  (`test_render_deletion.py`).
- **Playback:** `POST /exports/{id}/download-url` returns a 5-minute signed link that the in-app player streams.
- **Leaving the app:** saving to the gallery and sharing are NOT IMPLEMENTED.
- **Link renewal:** see 6.6. The server side needs no change, because the client asks for a new link.

### 9.6 On-device rendering experiment - PARTIALLY IMPLEMENTED (debug only)
- **Code:** `android/app/src/debug/kotlin/.../TransformerPoc.kt` exports the same manifest with Media3 Transformer
  through a platform channel. Profile and release builds get an empty stub.
- **Comparison against FFmpeg** (`scripts/transformer_poc_compare.py`, `PROJECT_AUDIT_AND_ROADMAP.md` §12):

  | Measure | Media3 result |
  |---|---|
  | Frames | 237 of 240 |
  | Stream | 1920x1080 with a rotation flag |
  | A/V offset | about 45 ms added |
  | Speed | 38–67 s for 8 s of video on the emulator's software encoder |

- **Decision:** FFmpeg stays the exporter.

## 10. Database and data flow

### 10.1 Entity relationships

```mermaid
erDiagram
  users ||--o{ projects : owns
  projects ||--o{ media_assets : has
  projects ||--o{ jobs : has
  media_assets |o--o{ jobs : "about (SET NULL)"
  projects ||--o{ transcript_segments : has
  media_assets ||--o{ transcript_segments : from
  projects ||--o{ story_beats : has
  projects ||--o{ cut_proposals : has
  media_assets ||--o{ cut_proposals : on
  projects ||--o{ editorial_captions : has
  projects ||--o{ visual_suggestions : has
  story_beats |o--o{ visual_suggestions : "for (SET NULL)"
  projects ||--o{ edit_manifests : versions
  projects ||--o{ render_jobs : has
  edit_manifests ||--o{ render_jobs : "rendered from (RESTRICT)"
```

All ids are UUID strings (`String(36)`). Every child row points to its project with `ON DELETE CASCADE`, except
`render_jobs.manifest_id`, which is `RESTRICT`: a manifest that has been rendered cannot be deleted.

### 10.2 Tables (`db/models.py`)

| Table | Key columns | Notes |
|---|---|---|
| `users` | `email` (unique), `display_name`, `is_active` | No password column. Created by dev login. |
| `projects` | `owner_id`, `title`, `language_preference`, `output_preset`, `status` (active/deleting/deleted) | Soft-delete states |
| `media_assets` | `role` (primary/b_roll), `status`, `storage_key`, `checksum_sha256`, `duration_seconds`, `width`, `height`, `fps`, codecs, `has_audio`, `orientation`, `probe_metadata` | Bytes are not in the database |
| `jobs` | `job_type`, `status`, `stage`, `progress`, `message`, `error_code`, `result` (JSON), `retry_count`, `max_retries`, `idempotency_key` | One row per logical job; retries reuse it |
| `transcript_segments` | `sequence`, `start_seconds`, `end_seconds`, `text`, `language`, `confidence`, `is_speech`, `words` (JSON) | Word timestamps as JSON |
| `story_beats` | `sequence`, times, `topic`, `summary`, `role`, `transcript_segment_ids`, `visual_query_terms` | |
| `cut_proposals` | times, `reason`, `cut_type`, `confidence`, `accepted` (NULL = unreviewed), `transcript_segment_ids` | User decisions and adjusted bounds |
| `editorial_captions` | times, `text` (AI), `edited_text` (user), `accepted` (shown), `low_confidence`, `transcript_segment_ids` | |
| `visual_suggestions` | `provider`, `source_url`, `creator`, `license_spdx`, `attribution_text`, `layout`, `selected` | Unused by the app |
| `edit_manifests` | `version` (unique per project), `schema_version`, `manifest_json` | Optimistic concurrency |
| `render_jobs` | `manifest_id`, `preset`, `status`, `output_storage_key`, `output_size_bytes`, `output_duration_seconds`, `output_probe` | |

Job statuses are `created`, `queued`, `running`, `completed`, `failed`, `cancelled` and `retrying`. The finer step
lives in `stage` as free text: validating, transcribing, analysing, rendering.

### 10.3 Where data lives

| Data | Location |
|---|---|
| Session token | Phone, `flutter_secure_storage` |
| Editor draft (whole `EditorDoc`) | Phone, SharedPreferences `sf_editor_draft_<id>` |
| Chosen server address (uncommitted) | Phone, SharedPreferences `sf_server_address` |
| Accounts, projects, transcripts, AI results, decisions, manifests, job state | PostgreSQL (`postgres_data` volume) |
| Original videos, exports | `media_data` Docker volume (local files) |
| Queue messages, rate-limit counters | Redis (`redis_data` volume, AOF) |
| Whisper model weights | Host `D:\storyforge\models\whisper` (mounted read-write at `/models`) |
| Ollama model | Ollama's own store on the host |

### 10.4 How an edit is stored
Each layer of an edit is stored in one place:
- **Cut decision:** `cut_proposals.accepted` and, if moved, `start_seconds` and `end_seconds`, sent by `PATCH`.
- **Caption wording or visibility:** `editorial_captions.edited_text` and `accepted`, sent by `PATCH`.
- **Caption style:** in the device draft only, until export.
- **The full edit, for rendering:** an `edit_manifests` row with the next version number.

The manifest is the source of truth for a render. The cut and caption tables are the source of truth for review state.

### 10.5 Signed links
`LocalFilesystemStorage.signed_url` and `signed_upload_url` build
`HMAC-SHA256(STORAGE_SIGNING_SECRET, "METHOD:key:expires:max_bytes")`.
- **Verification:** `verify_token` checks expiry, then compares the token in constant time (`hmac.compare_digest`).
- **Lifetime:** `SIGNED_URL_TTL_SECONDS=300`.
- **What a token binds:** method, key, expiry, and the size cap for uploads. It does not bind a user, an IP or a range.
- **Upload use:** one use only. The media row must still be `pending` or `uploading`.
- **Download headers:** served with `Cache-Control: private, no-store`. Range requests work (HTTP 206 seen in logs).

### 10.6 Data isolation
- **Rows:** every project-scoped query filters by owner (7.3), and tests check two users cannot see each other's data.
- **Database:** has no row-level security; isolation depends entirely on application code.
- **Files:** media files are not encrypted on disk.

## 11. Authentication, security and privacy

### 11.1 Mechanism - IMPLEMENTED (development only)
`POST /auth/dev-login` (`api/v1/auth.py`) takes an email, creates the user if missing, and returns a JWT. It refuses
with 403 unless `APP_ENV=development`.
- **No proof of identity:** there are no passwords and no verification. Anyone who can reach the API can sign in as any
  email.
- **Token:** HS256 with `SECRET_KEY`, claims `sub`, `email` and `exp` (24 h), checked by `PyJWT` with `sub` and `exp`
  required.
- **Missing checks:** there is no `iss` or `aud` claim, no refresh, and no revocation.
- **Leftover setting:** `DEV_AUTH_ENABLED` exists but nothing reads it.

### 11.2 Credentials and secrets
- **Signing keys:** `SECRET_KEY` and `STORAGE_SIGNING_SECRET` default to known development strings. `Settings`
  refuses to start with those or with keys shorter than 32 characters when `APP_ENV` is not `development`
  (`config.py: _refuse_dev_secrets_outside_development`).
- **Database password:** the Compose file holds `storyforge_dev_only` in plain text.
- **Config files:** `.env` is ignored by Git; `.env.example` has placeholders only.
- **The app:** holds no provider keys (`core/config.dart`). Its only build setting is the server address.
- **Secret scanning in CI:** NOT IMPLEMENTED.

### 11.3 API security - IMPLEMENTED
- **Access:** an auth dependency on every non-public route, plus the owner checks (7.3).
- **Rate limits:** per user, on everything that creates work (7.5).
- **CORS:** `allow_origins=["*"]` in development and none otherwise (`main.py`). It matters only for browsers.
- **Upload limits:** 1 GB and 15 minutes, checked both on the grant and while streaming.
- **File checks:** magic bytes (`probe.validate_file_signature`), ffprobe stream checks and an ffprobe timeout.
- **Leaks:** errors never return stack traces.

### 11.4 Network exposure
- **On HEAD:** Compose publishes Postgres (5433), Redis (6380) and the API (8000) on all host interfaces. Anyone on the
  same Wi-Fi could reach a database with a published password and a Redis with no password.
- **Uncommitted change:** binds all three to `127.0.0.1`, with an opt-in `STORYFORGE_API_BIND` for the API only.
- **Transport:** there is no TLS anywhere. Debug builds allow plain HTTP; release builds would refuse it.

### 11.5 Media privacy
- **Default:** private. There are no public links, and files are reached only through owner-checked endpoints and
  short signed links.
- **Deletion:** deleting a project marks it `deleting`, removes `projects/{id}/` from storage, and cascades rows. Tests
  cover a render running during deletion.
- **Retention:** the app's Settings screen says originals are kept for 7 days. **Nothing enforces that**: there is no
  purge job (`default_media_retention_days` is only reported by `/system/info`).
- **Logging:** the app's debug log prints scheme, host and path only, never the token query.

### 11.6 Before public distribution
These follow from `SECURITY_PRIVACY.md` and the gaps above. None are implemented:
1. A real identity provider (Supabase Auth or Cognito, one only), with `iss`, `aud`, `exp` and `sub` checks.
2. Removing dev login from non-development builds of the app.
3. TLS on every connection; release builds only.
4. Private object storage with presigned links, encryption at rest, lifecycle deletion and an enforced retention job.
5. Database credentials from a secret store, a least-privilege database user, backups with a tested restore.
6. Secret and dependency scanning in CI; a non-root, slimmer container image.
7. Per-user quotas, usage tracking and budget limits for AI and render time.
8. A privacy policy and terms reviewed by a qualified person; disclosure of every AI provider data goes to.

## 12. Infrastructure and deployment

### 12.1 Docker Compose (`docker-compose.yml`) - IMPLEMENTED

| Service | Image | Notes |
|---|---|---|
| `postgres` | `postgres:16-alpine` | Health-checked with `pg_isready`; volume `postgres_data` |
| `redis` | `redis:7-alpine --appendonly yes` | Health-checked; volume `redis_data` |
| `api` | built from `backend/Dockerfile` (`EXTRAS=dev`) | Runs `alembic upgrade head`, then Uvicorn with `--reload`; source mounted live |
| `worker` | same Dockerfile, `EXTRAS=dev,ai` | `celery worker --concurrency=1`; source, schema, media and model mounts |

- **Image:** `python:3.12-slim` with `ffmpeg`, `fontconfig`, `fonts-dejavu-core` and `libgomp1`. It runs as root.
- **Ollama:** reached at `host.docker.internal`, which Docker Desktop maps to the host gateway.
- **Default providers:** `faster_whisper` and `ollama`. Setting both to `mock` gives labelled demo data.

### 12.2 Development environment
- **Laptop:** Windows 11, AMD Ryzen 5 3500U (4 cores, 8 threads), 13.9 GB RAM, Radeon Vega 8 (no CUDA), Docker Desktop
  with WSL2.
- **Toolchain:** Flutter 3.29.2 at `D:\flutter`, Android SDK at `D:\AndroidSdk`.
- **Flutter install is damaged:** as of 2026-11-26 `D:\flutter\bin\internal\engine.version` was rewritten and a
  mismatched Dart SDK (3.7.0-dev) downloaded, during a verification run. Builds and tests from that install are NOT
  VERIFIED until it is repaired. That is a toolchain problem, not a repository one.
- **Backend tests:** run from a host virtualenv (`backend/.venv`) against SQLite or the Compose Postgres.

### 12.3 Phone connectivity

| Path | How | Status |
|---|---|---|
| Emulator | `http://10.0.2.2:8000` (the emulator's alias for the host) | IMPLEMENTED; app default |
| USB | `adb reverse tcp:8000 tcp:8000`, app built with `SF_API_BASE_URL=http://127.0.0.1:8000` | IMPLEMENTED; used on the Z Flip 4 |
| Wi-Fi | `scripts/dev-lan.ps1` publishes the API on the laptop's Wi-Fi address; the user enters it with **Change server** | Uncommitted; NOT VERIFIED from the phone |

Cleartext HTTP works only because debug builds set `usesCleartextTraffic`.

### 12.4 Current deployment
None. There is no hosted environment, no cloud account in use, no infrastructure code and no release build. The
`infra/` folder holds design notes only (`infra/aws/README.md`) and one example S3 lifecycle policy.

### 12.5 CI - IMPLEMENTED
`video_simple/.github/workflows/storyforge-ci.yml`:
- **Backend:** ruff lint and format, mypy, pytest on SQLite and on PostgreSQL, and a migration round trip.
- **Mobile:** `dart format` check, `flutter analyze` and `flutter test` with Flutter 3.29.2.
- NOT VERIFIED: the result of the latest remote run.

## 13. Technology choices and alternatives

Rationale marked **(stated)** comes from repository documents; **(inferred)** is an engineering reading of the code where
no document records the reason.

| Technology | What it does here | Why | Alternatives | Advantages | Disadvantages | Cost to change |
|---|---|---|---|---|---|---|
| **Flutter** | Whole mobile app | (stated) cross-platform Android and iOS from one codebase, `START_WITH_KIRO.md` | Native Kotlin/Swift, React Native, Kotlin Multiplatform | One codebase, fast UI work, good tests | Media work needs native plugins; heavier APK (270 MB debug) | High (rewrite) |
| **Riverpod** | State and dependency injection | (stated) older `ARCHITECTURE.md` | Bloc, Provider, signals | Easy test overrides, async state built in | Learning curve; breaking changes across major versions | Medium |
| **GoRouter** | Navigation, auth redirect | (stated) older `ARCHITECTURE.md` | Navigator 2 by hand, auto_route | Declarative, deep-link ready | Redirect logic can get tangled | Low–medium |
| **Dio** | HTTP | (stated) | `http`, Chopper, generated clients | Interceptors, streaming upload, cancel tokens | Manual models drift from the API | Low |
| **Hand-written models** | JSON to Dart | (inferred) avoid code generation early | Freezed, OpenAPI generator | No build step | Drift risk (audit item 12) | Low |
| **SharedPreferences for drafts** | Draft storage | (inferred) simplest store for one JSON blob per project | Drift/SQLite, Hive, files | Tiny, reliable | Not meant for large data; no queries | Low–medium |
| **video_player (ExoPlayer)** | Preview and export playback | (stated) already Media3 underneath | media_kit, better_player, a native view | Hardware decoding, range streaming | Limited control (no frame stepping, no effects) | Medium |
| **FastAPI** | HTTP API | (stated) | Django, Flask, Node | Typed schemas, OpenAPI, async | Fewer built-ins (admin, auth) than Django | High |
| **SQLAlchemy 2 + Alembic** | Data access, migrations | (stated) | Django ORM, SQLModel, raw SQL | Mature, typed, migration history | Verbose | High |
| **PostgreSQL** | Metadata | (stated) | MySQL, SQLite | JSON columns, reliable, managed options everywhere | One more service locally | High |
| **Celery + Redis** | Jobs | (stated) local; SQS planned | RQ, Dramatiq, Arq, SQS, Temporal | Retries, late acks, simple locally | One queue today; Celery and Windows don't mix well (runs in Linux containers here) | Medium |
| **Local filesystem storage** | Media files | (stated) local-first | S3, R2, MinIO | Zero cost and setup | Single machine, no encryption, API serves files | Low (protocol exists) |
| **HMAC signed links** | File access | (stated) mirrors S3 presigned links | Proxying with JWT, cookie sessions | Same client flow as S3 later | Bearer link; client must renew | Low |
| **PyJWT HS256 dev tokens** | Sessions | (stated) placeholder until Supabase/Cognito | Real identity provider | Simple | Not real authentication | Medium (planned) |
| **faster-whisper** | Transcription | (stated) local and free; benchmarked | whisper.cpp, OpenAI Whisper, cloud speech APIs | Fast on CPU (int8), word timestamps, offline | Large-model quality needs GPU; Hindi quality unmeasured | Low (provider interface) |
| **Ollama + llama3.2:3b** | Story analysis | (stated) local; chosen because larger models don't fit beside Docker and the emulator | Larger local models, cloud APIs (Bedrock and others) | Private, free, JSON-schema output | Too slow on this CPU for long videos | Low (provider interface) |
| **FFmpeg (server)** | Rendering and media analysis | (stated) reproducible output; FFmpegKit retired | Media3 Transformer on device, AVFoundation, GStreamer | Complete, deterministic, verified frame-exact | Needs a server; CPU heavy | High |
| **Docker Compose** | Local stack | (stated) | Native installs, Kubernetes | One command, same images everywhere | Docker Desktop has stopped repeatedly on this laptop | Low |

## 14. Architecture decision register

| # | Decision | Current implementation | Reason | Trade-offs | Alternatives | Reconsider when |
|---|---|---|---|---|---|---|
| ADR-1 | Server renders the final video | FFmpeg in the worker | (stated) reproducible output; FFmpegKit retired; Media3 comparison failed | Needs a reachable server and upload | Media3 Transformer, AVFoundation | Media3 matches FFmpeg output on real phones with hardware encoders |
| ADR-2 | Thin client; no AI on the phone | All AI in the worker | (inferred) model size and speed; one implementation | Offline use impossible | On-device Whisper later (older `ARCHITECTURE.md` device tiers) | Reliable on-device models for flagship phones |
| ADR-3 | Non-destructive, manifest-based editing | `edit_manifests` + review tables | (stated) | Two sources of truth: review tables and manifest | Single operation log | Multi-clip editing needs richer history |
| ADR-4 | One decision model for preview and export | `EditDecisions` + caption layout port | (stated) preview must match export | Dart and Python layouts must stay in sync (golden test) | Server-rendered preview | On-device rendering becomes the default |
| ADR-5 | Separate transcription and story jobs | Two job types, chained | (stated) story failures must not lose transcripts | Two polls; second job starts later | One job | Never; keep |
| ADR-6 | No silent fallback to demo output | `ProviderError` + provenance | (stated) | Visible failures when Ollama is down | Fallback to mock | Never; keep |
| ADR-7 | Local-first, free stack | Compose + host Ollama | (stated) `COST_AND_SERVICE_MATRIX.md` | Tied to one laptop; slow AI | Cloud from the start | Public beta (Stage 4) |
| ADR-8 | Object-storage interface + HMAC signed links | `ObjectStorageProtocol`, local adapter | (stated) to swap in S3/R2 | Client must handle expiry | JWT-protected streaming | Moving to S3/R2 (presigned links keep the same flow) |
| ADR-9 | Celery on Redis, one queue | `celery_app.py`, concurrency 1 | (inferred) simplest working setup | Long jobs block short ones | Per-type queues, SQS | More than one concurrent user, or any long-video work |
| ADR-10 | Dev-only JWT login | `auth/dev-login` + PyJWT | (stated) until Phase 6 | No real identity | Supabase Auth, Cognito | Before any outside user |
| ADR-11 | Cleartext HTTP only in debug | Debug manifest flag | (stated) | Release must have TLS | Self-signed TLS locally | First hosted environment |
| ADR-12 | Upload directly to storage with a one-use signed link | `/media/upload-url` + `/storage/upload` | (stated) mirrors S3 | No resume | Chunked/resumable (tus, S3 multipart) | Long videos on mobile networks |
| ADR-13 | Fixed 1080x1920 output | Renderer constants and schema | (stated) MVP is 9:16 Reels | Landscape sources letterboxed; no 16:9, 1:1 or 4K | Resolution-independent canvas | Milestone M3.4 (aspect ratios) |
| ADR-14 | Hand-written Dart models | `core/models.dart` | (inferred) | Can drift from the API | OpenAPI generation | When the API grows further |

## 15. Performance and hardware considerations

All figures are measured unless marked.

| Item | Figure | Source |
|---|---|---|
| Laptop | Ryzen 5 3500U 4C/8T, 13.9 GB RAM, no CUDA GPU | Machine |
| Free RAM with Docker + emulator running | often 1–3 GB | Session logs |
| Whisper `small` int8, 4 threads | real-time factor 0.64 on a benchmark, ~804 MB peak RAM | Audit doc §12 |
| Whisper `small` on the phone's 3:39 clip | 209.7 s | `jobs.result` |
| Whisper `large-v3-turbo` | WER 3.13 % vs 5.74 % for `small`, real-time factor 2.08, ~1.6 GB | Audit doc §12 |
| Ollama `llama3.2:3b` | ~2.5 GB RAM; 100 % CPU; ~2–3 output tokens/s; 6–9 min per minute of speech | `ollama ps`, audit doc |
| Story analysis, 3.7-minute clip | timed out at 1,500 s | Worker log |
| Render, 3:37 output, `preview` preset | about 3 minutes; worker at ~600 % CPU and 1.5 GB | `docker stats`, render job |
| Export size | 15.3 MB for 3:37 (about 0.59 Mbit/s overall) | ffprobe |
| Phone app memory while previewing | 334–557 MB (PSS) | `dumpsys meminfo` |
| Phone app CPU, preview playing | ~79 % as reported by `top` (meaning per core is NOT VERIFIED) | `top` |
| Phone app CPU, stuck on expired link | 70–79 % | `top` |

**Where it will break first:**
1. **Story analysis on any clip longer than about two minutes of speech.** CPU generation speed is the limit, not
   context size.
2. **Queue blocking.** With one worker and one queue, a 25-minute story job delays every upload validation and render.
3. **Memory.** Whisper (~0.8–1.6 GB), Ollama (~2.5 GB), a render (~1.5 GB) and the emulator (~2 GB) cannot all run
   together on 13.9 GB alongside Windows.
4. **Upload.** A 1 GB, 15-minute file is a single PUT with no resume. Phone videos run at roughly 2 MB/s of recording
   (the 3:39 clip was 450.9 MB).
5. **Multi-clip.** Rendering cost grows with total source length. Every source is decoded at full resolution, and there
   are no proxies.

**GPU (inferred).** Whisper and the language model would speed up by an order of magnitude on an NVIDIA GPU. This
laptop has none, so production needs GPU servers or cloud AI (section 17).

**Android.**
- Preview decodes the original at full resolution, so a 4K source on a low-end phone may stutter. There is no proxy
  (NOT VERIFIED on low-end hardware).
- A 270 MB debug APK installs fine. A release build would be much smaller (NOT VERIFIED).
- On the Z Flip 4 only the inner display was used; the cover screen is NOT VERIFIED.

## 16. Current limitations and technical debt

### 16.1 Functional gaps
- Long-video story analysis fails (8.4).
- Hindi and auto-detected transcription quality (8.8).
- No gallery save or share (9.5).
- Fixed 9:16 canvas: landscape letterboxed; no 16:9, 1:1 or 4K (9.3).
- Exports always use the lowest quality preset (9.2).
- Visual suggestions, overlays, picture-in-picture, motion: backend stub only (8.6).
- Single clip per project; no split, reorder or merge.
- No in-app recording; no resumable upload.
- One caption style and font; Devanagari unsupported.
- No music or audio ducking; no colour controls in the editor.

### 16.2 Reliability debt
- Expired signed links break playback in the installed build; the fix is uncommitted (6.6).
- One queue, one worker process (7.5).
- A story job that failed while Ollama was down is not retried automatically.
- Ollama and Docker Desktop must be started by hand; Docker Desktop has stopped on its own several times.
- No retention purge, although the app advertises 7 days (11.5).

### 16.3 Code and configuration debt
- **Unused settings:** `max_concurrent_jobs_per_user`, `dev_auth_enabled`, `pixabay_api_key`, `pexels_api_key`,
  `comfyui_base_url`, `image_generation_provider`, and all `s3_*` settings.
- **Unused dependency:** `boto3`.
- **Large modules:** `workers/tasks.py` (658 lines) and `editor_screen.dart` (844 lines).
- **Drift risk:** hand-written client models.
- **Container:** runs as root with dev tools in the image.
- **Window size mismatch:** `ai/story.py` defaults the window to 120 segments, config uses 60.

### 16.4 Where the older `storyforge-ai-studio/ARCHITECTURE.md` and other docs disagree with the code

| Document says | Code does |
|---|---|
| Drift/SQLite for local drafts | SharedPreferences (`autosave.dart: PrefsDraftStore`) |
| Freezed/json_serializable models | Hand-written `core/models.dart` |
| `camera` or `image_picker` for capture | `file_picker` only; no capture |
| Resumable/chunked upload | Single streamed PUT |
| `boto3` for S3 | Declared, never imported; no S3 adapter |
| Job states `uploading`, `awaiting_review`, `expired`, … | `JobStatus` has `created`, `queued`, `running`, `completed`, `failed`, `cancelled`, `retrying`; detail in `stage` |
| Tables `Transcript`, `ExportAsset`, `UsageLedger`, `ProviderSetting` | Not present |
| Preview renders at lower resolution | No server preview render; the export itself uses the `preview` preset |
| "Store render command metadata" | Only `output_probe` is stored; NOT VERIFIED that the command is |
| A separate VAD step | Whisper's built-in VAD filter plus FFmpeg `silencedetect` |
| Settings screen: originals kept 7 days | Not enforced |
| "No physical Android device has been connected yet" | Superseded: a Z Flip 4 was used on 2026-11-26 |

## 17. Future architecture and scalability

Everything in this section is PLANNED or NOT IMPLEMENTED. No cloud resource exists or may be created without the
owner's approval. Phases and order come from `MASTER_ROADMAP.md`.

### 17.1 Public, multi-user backend
- **Identity:** one provider (Supabase Auth or Cognito) and full JWT validation (`iss`, `aud`, `exp`, `sub`). Owner checks
  stay as they are.
- **Hosting:** the API behind TLS on a managed container service (`infra/aws/README.md` suggests ECS). The laptop, USB
  and Wi-Fi paths stay for development only.
- **Code impact:** small. `get_current_user` changes to validate the provider's tokens; the dev-login route is removed
  from production builds.

### 17.2 Concurrency and job recovery
- Separate queues for validation, AI and rendering, each with its own worker pool. SQS is planned for the cloud
  (`.kiro/specs/06`).
- Heartbeats and visibility timeouts longer than the longest task; dead-letter queues.
- Long story analysis saved per window, so a failure resumes rather than restarts (`MASTER_ROADMAP.md` S2.2).
- Enforce `max_concurrent_jobs_per_user`, add quotas, and add a scheduled retention purge.

### 17.3 Cloud AI
- **Transcription:** a GPU worker or a managed speech API, added as a new provider behind the same interface.
- **Story analysis:** a larger hosted model or API, also a new provider. `ProviderInfo.runs = "cloud"` already exists
  for provenance.
- **Prerequisites:** per-project consent, cost estimates and caps (`COST_AND_SERVICE_MATRIX.md`), not yet built.

### 17.4 Cloud media storage
An S3 or R2 adapter implementing `ObjectStorageProtocol`, with presigned PUT and GET links. The client flow stays the
same: grant, PUT, complete, then signed GET with renewal. The `/storage/*` router is then unmounted, as `main.py`
already does for non-local backends. Server-side encryption and lifecycle rules are in `infra/policies/`.

### 17.5 Multi-clip editing
- The manifest and renderer already accept several source ranges and sources; the app handles one clip.
- **Needed in the app:** clip list, split, reorder, merge.
- **Needed in the preview:** sequencing across sources, which means several players or a composed playlist.
- **Needed in the backend:** analysis per source. `media_assets.role` already allows `b_roll`.

### 17.6 Visual suggestions, B-roll, music, voice-over
- **Data model:** already in place (`visual_suggestions`, `VisualLayout`).
- **Needed:** a suggestion UI, licence display, renderer overlay filters (picture-in-picture, cutaway, motion), and a
  credits file for attribution.
- **Music and voice-over:** new manifest audio tracks, ducking with FFmpeg `sidechaincompress`, and a licensed music
  source, still to be chosen.

### 17.7 4K landscape (3840x2160) and portrait (2160x3840) - PLANNED, readiness only
The current fixed 1080x1920 canvas is the main thing to change. To be ready without building 4K yet:
1. **Normalised coordinates.** Express caption and overlay positions as fractions of the frame. Caption `position.y` is
   already a fraction; caption geometry in `captions.py` and `caption_layout.dart` is in 1080x1920 pixels and must
   scale.
2. **Output size in the manifest.** The schema pins `width` and `height`; allow `{1080x1920, 1920x1080, 1080x1080,
   2160x3840, 3840x2160}` with a source-aware default.
3. **Renderer constants.** `OUTPUT_WIDTH` and `OUTPUT_HEIGHT` become per-job. Font size and box padding scale from the
   reference canvas. Reframing (crop or fill) is chosen instead of always padding.
4. **Presets.** Bitrate scales with pixel count. 1080p presets stay unchanged.
5. **Cost.** A 4K render is roughly four times the pixels of 1080p (inferred: CPU time scales similarly). It needs
   hardware encoding or a GPU worker before it is offered. Optimising for that is deferred.

### 17.8 iOS
- **App:** the Dart code is platform-neutral except `TransformerPoc` (Android debug only) and the Android manifests.
- **Needed:** an iOS build on macOS with Xcode, a real device test, and a decision on on-device export (AVFoundation)
  or staying server-only.

### 17.9 Subscriptions and usage limits
- **Not designed.** No billing, plan or usage tables exist.
- **First step:** a usage ledger (minutes transcribed, model calls, render seconds, storage bytes per user). Recommended
  in `COST_AND_SERVICE_MATRIX.md`. Limits and billing come after.

## 18. Developer onboarding guide

### 18.1 Repository layout (`video_simple/`)

| Path | Purpose |
|---|---|
| `.github/workflows/storyforge-ci.yml` | CI for backend and mobile |
| `storyforge-ai-studio/backend/app/` | FastAPI app, workers, AI, renderer |
| `storyforge-ai-studio/backend/tests/` | 12 pytest files (~185 tests) |
| `storyforge-ai-studio/backend/migrations/` | Alembic migrations |
| `storyforge-ai-studio/mobile/lib/` | Flutter app |
| `storyforge-ai-studio/mobile/test/`, `integration_test/` | Widget/unit tests; device E2E (`e2e_test.dart`) |
| `storyforge-ai-studio/mobile/android/` | Android build and Kotlin (Media3 experiment) |
| `storyforge-ai-studio/scripts/` | Caption golden generator, Media3 comparison, device E2E runner, LAN setup |
| `storyforge-ai-studio/EDIT_MANIFEST.schema.json` | Edit manifest schema (mounted into containers) |
| `storyforge-ai-studio/.kiro/` | Specs and steering rules |
| `storyforge-ai-studio/*.md` | Product brief, quality bar, security, cost, API contract, audit, master roadmap |

### 18.2 Running it locally
1. Start Docker Desktop. From `storyforge-ai-studio/`, run `docker compose up -d` to start `postgres`, `redis`, `api`
   and `worker`. Use `--no-build` if the images exist.
2. Start Ollama on the host (`ollama serve`, listening on `127.0.0.1:11434`) with `llama3.2:3b` pulled. Without it,
   story analysis fails with `AI_UNAVAILABLE`; transcription still works.
3. Put Whisper models under `STORYFORGE_MODELS_DIR` (default `D:/storyforge/models`) at `whisper/small`.
4. Check `GET http://127.0.0.1:8000/api/v1/health/ready`.
5. Run the app on an emulator (default address), or on a phone over USB with `adb reverse` (12.3).

### 18.3 Environment variables
Names only; values for development are in `config.py` defaults and `docker-compose.yml`.

| Group | Variables |
|---|---|
| Core | `APP_ENV`, `DATABASE_URL`, `REDIS_URL`, `SECRET_KEY`*, `STORAGE_SIGNING_SECRET`* |
| Storage and limits | `STORAGE_BACKEND`, `LOCAL_STORAGE_ROOT`, `MAX_UPLOAD_BYTES`, `MAX_VIDEO_DURATION_SECONDS`, `SIGNED_URL_TTL_SECONDS`, `MANIFEST_SCHEMA_PATH`, `CAPTION_FONT_PATH` |
| Transcription | `TRANSCRIPTION_PROVIDER`, `WHISPER_MODEL`, `WHISPER_MODEL_DIR`, `WHISPER_CPU_THREADS`, `WHISPER_COMPUTE_TYPE`, `WHISPER_VAD_FILTER`, `WHISPER_KEEP_FILLERS` |
| Story analysis | `LLM_PROVIDER`, `OLLAMA_BASE_URL`, `OLLAMA_MODEL`, `OLLAMA_TIMEOUT_SECONDS`, `OLLAMA_NUM_CTX`, `STORY_WINDOW_SEGMENTS` |
| Rate limits | `RATE_LIMIT_ENABLED`, `RATE_LIMIT_BACKEND` |
| Compose only | `STORYFORGE_MODELS_DIR`, `STORYFORGE_API_BIND` (uncommitted) |
| App build | `SF_API_BASE_URL` (`--dart-define`) |

\* must be strong, random values whenever `APP_ENV` is not `development`.

### 18.4 How the app talks to the backend
Screen → Riverpod provider → `StoryForgeApi` (`core/api_client.dart`) → REST under `/api/v1`. Long operations return a
job; the app polls with `pollUntil`. Files never pass through JSON; they use signed links.

### 18.5 Understanding the database
Start at `projects`: every table hangs off it (10.1). For a given project:
- the upload is in `media_assets`;
- AI output is in `transcript_segments`, `story_beats`, `cut_proposals` and `editorial_captions`;
- the user's decisions are in the `accepted` and `edited_text` columns;
- what was rendered is in `edit_manifests` and `render_jobs`;
- what happened, and why it failed, is in `jobs`: `stage`, `error_code`, `message` and `result`.

### 18.6 Tracing one video from import to export
1. `project_screen.dart` → `api_client.uploadVideo` → `media.py` (grant) → `storage.py: upload` → `media.py`
   (complete) → `tasks.run_media_validation` → `services/ingest.py`.
2. `project_screen.dart` (Analyse) → `analysis.py` → `tasks.run_analysis` → `ai/transcription.py`, `media/pauses.py`,
   `ai/fillers.py` → `repositories/analysis_repo.py`.
3. → `tasks.run_story_analysis` → `ai/story.py` → `analysis_repo.py`.
4. `editor_screen.dart` loads `GET /analysis` → `EditorDoc` → `Autosave` → `PATCH /cuts`, `PATCH /captions`.
5. Export: `EditDecisions.toManifest` → `manifest.py` → `renders.py` → `tasks.run_render` →
   `services/renderer.py` + `services/captions.py` → `renders/{id}/output.mp4`.
6. `exports_screen.dart` → `POST /exports/{id}/download-url` → plays the signed link.

### 18.7 Where the AI lives
`backend/app/ai/`: `base.py` (types, errors), `registry.py` (choosing providers), `transcription.py`, `audio.py`,
`fillers.py`, `story.py`. Visual search is in `workers/tasks.py` (`_openverse_search`).

### 18.8 Do not change casually
- **`EDIT_MANIFEST.schema.json` and the manifest rules:** every saved manifest and the renderer depend on them.
- **`services/captions.py` and `mobile/lib/features/editor/caption_layout.dart`:** they must change together, then
  regenerate the golden fixture with `scripts/caption_layout_golden.py`.
- **`services/renderer.py`:** export correctness is verified frame by frame; any change needs a render check.
- **`services/job_state.py` and the job-retry rules in `db/models.py`:** cancellation and retry safety.
- **The `_assert_project` owner checks:** data isolation.
- **Migrations:** never edit an applied one; add a new one.
- **The Docker volumes** `postgres_data`, `media_data` and `redis_data`: they hold user data.

## 19. Source code reference index

| Concern | Files and symbols |
|---|---|
| App entry, providers | `mobile/lib/main.dart`, `core/providers.dart` (`apiProvider`, `sessionProvider`, `editorAnalysisProvider`) |
| HTTP client | `core/api_client.dart` (`StoryForgeApi`, `DioStoryForgeApi`, `ApiException`, `pollUntil`) |
| Server address | `core/config.dart` (`AppConfig.apiBaseUrl`); uncommitted `core/server_address.dart`, `features/auth/server_address_dialog.dart` |
| Navigation | `app/router.dart` (`routerProvider`), `app/shell.dart` |
| Upload, analysis UI | `features/projects/project_screen.dart` (`videoPickerProvider`) |
| Editor | `features/editor/editor_screen.dart`, `editor_doc.dart` (`EditorDoc`, `EditHistory`), `edit_decisions.dart`, `edit_plan.dart`, `timeline.dart`, `preview.dart`, `captions_panel.dart`, `story_panel.dart` |
| Drafts | `features/editor/autosave.dart` (`Autosave`, `PrefsDraftStore`) |
| Caption layout (app) | `features/editor/caption_layout.dart` |
| Signed-link playback | uncommitted `shared/signed_video.dart` (`SignedVideoSession`) |
| API app | `backend/app/main.py` |
| Auth | `api/deps.py` (`get_current_user`, `_decode_token`), `api/v1/auth.py` (`dev_login`) |
| Rate limits, errors | `api/ratelimit.py` (`LIMITS`), `api/errors.py` |
| Routers | `api/v1/*.py`, `api/health.py` |
| Settings | `app/config.py` (`Settings`) |
| Schema | `db/models.py`, `migrations/versions/` |
| Repositories | `repositories/project_repo.py`, `repositories/analysis_repo.py` |
| Storage | `storage/protocol.py`, `storage/local.py`, `storage/factory.py`, `api/v1/storage.py` |
| Ingest | `services/ingest.py`, `media/probe.py` |
| Jobs | `workers/celery_app.py`, `workers/tasks.py`, `services/job_state.py` |
| AI | `ai/base.py`, `ai/registry.py`, `ai/transcription.py` (`FasterWhisperTranscriber`), `ai/audio.py`, `ai/story.py` (`OllamaStoryAnalyser`, `validate_story`), `ai/fillers.py`, `media/pauses.py` |
| Rendering | `services/renderer.py` (`PRESETS`, `build_command`, `render_manifest`), `services/captions.py` |
| Manifest | `EDIT_MANIFEST.schema.json`, `domain/manifest_rules.py`, `api/v1/manifest.py` |
| Infrastructure | `docker-compose.yml`, `backend/Dockerfile`, uncommitted `scripts/dev-lan.ps1`, `video_simple/.github/workflows/storyforge-ci.yml` |
| Android | `mobile/android/app/build.gradle.kts`, `src/main/AndroidManifest.xml`, `src/debug/AndroidManifest.xml`, `src/debug/kotlin/.../TransformerPoc.kt` |

## 20. Glossary

| Term | Meaning |
|---|---|
| Edit manifest | The JSON document describing an edit (kept ranges, captions, audio settings, output), validated against `EDIT_MANIFEST.schema.json` and stored with a version |
| Cut proposal | A suggested removal (pause, filler, story removal) with times, reason and confidence; `accepted` NULL means not yet reviewed |
| Editorial caption | A short key-point caption written by the model and tied to transcript segments; separate from the verbatim transcript |
| Story beat | A section of the talk with a role (hook, key point, tangent, conclusion, …) |
| Provenance | The record of which provider and model produced a result, and whether it was demo output |
| Signed link | A URL carrying an HMAC token that allows one method on one file until an expiry time |
| Grounding | How much of a caption's content words appear in the transcript lines it cites |
| VAD | Voice activity detection: finding where speech is |
| WER | Word error rate of a transcript against a reference |
| Real-time factor | Processing time divided by audio duration (below 1 is faster than real time) |
| `adb reverse` | Forwards a port on the phone to the computer over USB |
| `10.0.2.2` | The Android emulator's address for the host computer |
| CRF | x264 constant rate factor: lower means higher quality and larger files |
| Fast-start | MP4 with its index (`moov`) at the front so playback can begin before the whole file downloads |
| PSS | Proportional set size: an app's share of RAM on Android |
| Uncommitted | Present in the working tree, not on HEAD and not in any installed build |
