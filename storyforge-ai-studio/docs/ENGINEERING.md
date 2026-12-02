# Engineering notes: reliability, security and scale

How StoryForge is built to keep working for about 1,000 monthly users, what was audited, what
was fixed, and the failures to expect next. Keep this file current: when a fix lands or a new
risk is found, update the tables.

Last full audit: 30 Nov 2026 (two independent reviews: mobile app and native engine; backend,
workers and deployment). Findings and status are in the last section.

## The shape of the system

- **Phone** (Flutter + native Media3 engine): keeps the videos and the project, plays the edit,
  exports it. Only audio (and the consent recording for an AI voice) leaves the phone.
- **API** (FastAPI, several processes behind a TLS proxy): accounts, jobs, signed file links.
- **Workers** (Celery, Redis queue), one per kind of work:
  - `clips-worker`: clip analysis (speech to text, voice cleanup, pauses), the editorial AI pass,
    voice checks. The user is waiting on these.
  - `dub-worker`: dubbing (minutes of GPU time per video).
  - `worker`: media validation, legacy renders, housekeeping tasks.
  - `beat`: the scheduler (exactly one).
- **GPU service** (`gpu/`): the voice model, stateless, behind a token.
- **Providers**: Sarvam (speech), Gemini (editing, translation), Openverse (pictures), Supabase
  (accounts).

## Rules the code follows

**Every job finishes.** A job is queued, runs, and ends as completed, failed (with a reason and
whether Retry makes sense) or cancelled. Nothing stays "running":

- Worker crashes re-queue the task (`task_reject_on_worker_lost`), tasks have time limits (25 min
  soft, 30 min hard), and Redis waits 3 hours before redelivering (longer than any task).
- The reaper (`app/workers/maintenance.py`, every 5 min) fails anything queued or running longer
  than any real run: clips 45 min, AI pass 30 min, dubs 60 min, voice checks 15 min.
- A dub left "running" by a dead worker is taken over when its task is redelivered.
- The app gives up polling after a deadline (analysis 25 min, dubs 90 min), backs off as it
  waits, and offers Retry.

**Temporary failures are retried; permanent ones fail fast.** Provider calls (Gemini, Sarvam, the
GPU service) retry 429/5xx and dropped connections with exponential backoff and jitter, honouring
Retry-After (`app/ai/retry.py`). If that is not enough, the task itself is retried later and the
uploaded audio is kept for it. A refused key or bad input fails at once.

**Files are written whole or not at all.** Uploads land in a temporary file and are moved into
place; audio extraction, dub indexes, picture indexes and downloads write `.part`/temporary files
and rename them when complete. Concurrent read-modify-write of one file is serialised.

**Data has a lifetime.** Uploaded audio is deleted after analysis; results, clean voice and dubs
expire after 7 days (hourly purge covers every job table, abandoned voice tries and half-written
uploads). Deleting a clip, voice or account removes its files at once, and a worker that finds its
row deleted removes whatever it was writing.

**Least privilege, explicit environment.** The server is production unless `APP_ENV=development`
is set: no dev login, no public API docs, no open CORS, and it refuses to start with weak secrets.
Accounts are found by their Supabase id; an email never links to someone else's account outside
development. Containers run as a non-root user in production. FFmpeg may only read local files.

**One user cannot exhaust the system.** Per-minute rate limits stop bursts; per-user quotas stop
volume (active and per-day limits on clip analysis, AI edits and dubs, `app/services/quota.py`).
Image search backs off for 10 minutes when Openverse says 429.

**Failures leave a trace.** Every log line carries the request id, which is also returned to the
app. Unhandled errors on the phone go to a scrubbed rolling log (no tokens, links or paths) and to
a remote reporter when one is configured. `/api/v1/health/internal` shows queue lengths, worker
heartbeat age, free disk and a list of problems.

## On the phone

- **Sign-in survives token expiry**: before a request the token is refreshed if it has expired; a
  401 refreshes once and repeats the request; only a refused refresh signs the user out. The
  session and the PKCE verifier are in the Android Keystore.
- **Nothing is backed up or copied to a new phone** (tokens, database, voice recordings, exports).
- **Clips stay readable**: the document picker gives lasting access; when a phone only lends a
  file temporarily it is copied into the app (after checking free space).
- **Export**: checks free space first (about 1.6 MB per output second, twice for the gallery copy),
  runs one at a time, frees the preview's decoders first, and keeps working if the editor is
  closed. Its notification shows the percentage; when the user is away a second notification says
  the video is ready or failed.
- **Smooth editor**: the preview clock stops when paused; slider drags are one undo step; pictures
  decode at the size shown.
- **Release build**: signed with the upload key from `android/key.properties` (the Play bundle
  refuses a debug key), R8 shrinking, fails loudly without a server address, server switching
  only in debug builds.

## Going live checklist

1. `.env.prod` with generated secrets (see `docker-compose.prod.yml`), then
   `docker compose -f docker-compose.yml -f docker-compose.prod.yml --env-file .env.prod up -d`.
2. TLS reverse proxy (Caddy or nginx) in front of `127.0.0.1:8000`; strip query strings from its
   access log (signed links carry tokens).
3. Set `INTERNAL_HEALTH_TOKEN` and alert when `/api/v1/health/internal` lists problems
   (workers silent over 3 min, disk under 10% free, more than 200 queued tasks).
4. Set `SENTRY_DSN` for the server; add a remote reporter to `CrashReporter.forward` in the app.
5. Rotate every key that was ever pasted into a chat (Gemini, Sarvam, Supabase).
6. Upload key for the app, Play App Signing, then `flutter build appbundle --obfuscate
   --split-debug-info=build/symbols --dart-define=SF_API_BASE_URL=https://...`.
7. Daily Postgres backups (`pg_dump`, kept 14 days) and a tested restore.

## Capacity at 1,000 monthly users

Assumptions: 1,000 monthly users, about 30% active in a week, 3 videos per active user per week
of 3 clips each, 1.5 minutes of speech per clip; peaks in the evening at about 5x the average.

| Resource | Estimate | Limit to watch |
|---|---|---|
| Clip analyses | ~4,000 a week, peak ~25 an hour | 2 clips-worker processes do ~20-40 an hour with Sarvam; add processes if the clips queue waits over 5 min |
| Sarvam | ~6,000 minutes of speech a month | account rate limit; retries back off |
| Gemini | ~1,300 editing calls + translations a month | per-minute quota; backoff honours Retry-After |
| Openverse | anonymous: about 1,000 requests a day | register an API client before launch |
| Disk (server) | clean + studio voice ~2 MB per clip-minute, kept 7 days: ~25 GB | alert below 10% free |
| Postgres | thousands of small rows a week | pool of 10 + 20 per process; purge keeps tables small |
| Phone disk | ~90 MB per exported minute, twice when saved to the gallery | checked before every export |

## What will break first (and what to do)

| Risk | Likelihood | Effect | Mitigation now | Next step |
|---|---|---|---|---|
| Openverse anonymous quota | High | image search answers "busy" for everyone | 10-min cooldown, 7-day cache, partial results | register an API client |
| One server, local disk | Medium | a disk or host failure loses recent results and stops the service | backups (checklist), purge keeps data small | S3/R2 storage adapter, second API host |
| Provider outage (Sarvam/Gemini) | Medium | analyses queue then fail | backoff + task retries, clear messages, Retry | a second speech provider as fallback |
| Evening queue spikes | Medium | long waits for analysis | separate worker per queue, quotas | autoscale clips-worker on queue length |
| Phone codecs (HDR, 4K, odd encoders) | Medium | export fails on some phones | HDR tone mapping, free-space check, scrubbed crash log | collect crash codes remotely; cap output to encoder capabilities |
| Low-RAM phones | Medium | app killed while editing | bounded picture decodes, one export at a time, preview released during export | measure on a 3 GB phone |
| Expired sessions | Low now | spurious "sign in again" | refresh and retry on 401 | — |
| Account takeover by email | Low now | another user's data | lookup by Supabase id only | require confirmed email in Supabase |

## Audit status (30 Nov 2026)

Fixed (backend `bfb6902`, app `212f86b`): voice uploads; production by default; stuck jobs;
purge of every table; task retries that keep their input; provider backoff; GPU cold starts;
separate workers and a scheduler; quotas; DB connection held during uploads; health endpoints;
email account linking; dub files outliving deletions; Openverse cooldown; FFmpeg protocols;
legacy routes off in production; security headers; unknown signing keys; GPU token compare;
picker access; lost exports; Android 9 gallery saves (permission declared); Supabase config
changes; token refresh; secure session storage; backups; release signing; crash capture;
picture memory; editor battery use; undo flooding; disk checks; parallel exports; partial
files; polling deadlines; project delete leftovers; release configuration; CI Flutter version.

Verified running (1 Dec 2026, dev stack on Postgres): eight services up (api, worker,
clips-worker, beat, dub-worker, gpu, postgres, redis); each worker on its own queue (celery |
clips, voice | dub); migration 0006; readiness ok; the scheduler's heartbeat runs every minute;
the reaper failed a staged 2-hour-old "running" clip job with ANALYSIS_TIMEOUT; a real English
clip went through upload, analysis and clean-voice download in 16 s with its upload deleted.
On the phone (Z Flip 4): an added video tile at its exact place and size, an animated GIF, the
video's own sound on and muted, and speech at 0% volume, all in an exported file.

If Docker Desktop reports "WSL is unresponsive": quit Docker, run `wsl --shutdown`, start Docker
again (no data is lost; it lives in Docker's volumes).

Open, in priority order:

Done on 1 Dec 2026: the storage permission on Android 9 and the notification permission on
Android 13+ are requested at runtime (`debd167`); the export notification shows progress, a
"ready"/"failed" notification appears when the app is in the background, and the Android 15
time limit stops the service cleanly. Settings shows the space used on the phone, clears
temporary files, and sign-out can remove this phone's projects for a shared phone (`73f0004`).
"Report a problem" sends a message with the scrubbed error log to the `feedback` table
(migration 0007, 5 an hour, kept 180 days, deleted with the account) (`0e9986b`). Read reports
with `select created_at, category, message from feedback order by created_at desc;`.

Video enhancement (2 Dec 2026, docs/ENHANCEMENT.md): on-phone Enhance picture (shaders, live,
free) and AI sharpen (Real-ESRGAN compact on the GPU service, exact frame timing), 2K/4K export.
AI sharpening adds an `enhance-worker` and GPU time (estimated $0.04-0.05 per minute of 720p).

1. Drift migration tests (schema dumps for v1 to v3).
2. HDR detection below Android 11 and an encoder-capability cap for 4K output.
3. S3/R2 storage adapter; a remote crash reporter in the app.
4. Batch status endpoint so many waiting phones poll less.
5. List screens: build tiles lazily and check files outside `build`.
6. Device check of the "export ready" notification (the dialog and progress were seen on 2 Dec).
7. Done 3 Dec: Docker Desktop's disk image is on D: (`D:\DockerDesktopWSL`); C: has 27 GB free.
8. Enhancement on a low-end phone and on a real cloud GPU (see docs/ENHANCEMENT.md, Not verified).
   Lip sync of AI-sharpened clips was verified end to end on the Z Flip 4 on 3 Dec.

## Added media (pictures, GIFs, videos over the edit)

Videos added over the edit are drawn as a picture overlay (frames read at the size shown, about
12 per second), not as a second video layer. Media3 1.11 chooses the compositor's main input and
stacking order from which layer starts first, which depends on decoder timing
([androidx/media#3542](https://github.com/androidx/media/issues/3542)); one video layer keeps the
result the same on every phone, in preview and export. Their sound is an audio-only sequence that
starts with real silence. Revisit when Media3 fixes input registration order.
