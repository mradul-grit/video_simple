# API contract (initial proposal)

Base path: `/api/v1`. All long-running work is asynchronous. Use UUIDs, UTC ISO-8601 timestamps and JSON responses. Return a request ID in every response. Exact schemas should be generated from Pydantic and exposed via OpenAPI.

## Authentication
`Authorization: Bearer <JWT>` for protected routes. Development-only mock auth may be enabled only under `APP_ENV=development`; never in production. Verify issuer, audience, expiry and signature.

## Endpoints

### Health
- `GET /health/live` — process liveness.
- `GET /health/ready` — checks critical dependencies and reports degraded state safely.

### Projects
- `POST /projects` — create project: title, language preference, output preset.
- `GET /projects?cursor=&limit=` — list caller's projects.
- `GET /projects/{project_id}` — project metadata and current manifest version.
- `PATCH /projects/{project_id}` — update title/settings.
- `DELETE /projects/{project_id}` — initiate deletion of all project data and jobs.

### Media
- `POST /projects/{project_id}/media/upload-url` — request a short-lived signed upload grant with filename, content type, expected bytes and media role.
- `POST /projects/{project_id}/media/complete` — confirm upload and enqueue media validation.
- `GET /projects/{project_id}/media` — list media assets.
- `DELETE /media/{media_id}` — delete asset and dependent artifacts when safe.

### Analysis
- `POST /projects/{project_id}/analysis` — enqueue transcription/story analysis; idempotency key required.
- `GET /jobs/{job_id}` — state, stage, progress, safe error and retry availability.
- `POST /jobs/{job_id}/cancel` — cancel if possible.
- `POST /jobs/{job_id}/retry` — retry eligible failed job with quota checks.
- `GET /projects/{project_id}/analysis` — transcript, beats, cut proposals and editorial captions.

### Line priorities (match a reference, Structure dimension)

- `POST /line-priorities-jobs` — body `{client_project_id, clip_job_ids}` (the caller's own finished clip analyses, in clip order). Returns `202` with a job (`id, status, stage, progress, message, error_code, retryable, result, provenance`). The app asks at most once per set of clip analyses and reuses the result.
- `GET /line-priorities-jobs/{id}` — status. When `status` is `completed`, `result` is `{"version": 1, "priorities": {"<line number>": 0.0..1.0}}` with exactly one priority for every transcript line (numbered from 1 across the clips in order); a line the AI did not rank gets 0.5. A failed job carries `error_code` and `retryable`.

Own daily bucket: `max_line_priorities_per_day` (5, never below 3) per UTC day and `max_active_line_priorities` (2) at once, counted apart from `/project-ai-jobs`. Every refusal is a `429` in the standard error shape:

| `error.code` | `retryable` | Extra fields | When |
|---|---|---|---|
| `AI_DAILY_CAP` | false | `reset_at` | The server-wide daily AI spend cap is reached; try again after 00:00 UTC. |
| `DAILY_LIMIT` | false | `limit`, `reset_at` | The user already made `limit` requests this UTC day. |
| `ACTIVE_LIMIT` | true | `limit` | The user already has `limit` requests in progress. |
| `AI_BUSY` | true | `retry_after_seconds` | Queue back-pressure: (queued + running line-priority jobs) x `LINE_PRIORITIES_SECONDS_PER_JOB` (5) is over `LINE_PRIORITIES_BUSY_WAIT_SECONDS` (60), so 13 or more jobs ahead. |

`reset_at` is `YYYY-MM-DDTHH:MM:SSZ`. The job's own failures are retryable for `AI_UNAVAILABLE`, `AI_TIMEOUT`, `AI_FAILED`, `AI_INVALID_OUTPUT` and `ANALYSIS_ERROR`.

### Visual suggestions
- `POST /projects/{project_id}/visual-suggestions` — enqueue/search suggestions for selected story beat IDs.
- `GET /projects/{project_id}/visual-suggestions` — list candidates including provider, preview URL, creator, source URL, license, attribution, score and time recommendation.
- `POST /visual-suggestions/{suggestion_id}/select` — attach selected asset to edit manifest after rights checks.

### Edit manifest
- `GET /projects/{project_id}/edit-manifest` — return current version.
- `PUT /projects/{project_id}/edit-manifest` — save full validated manifest; optimistic concurrency via `If-Match` or `expected_version`.
- `POST /projects/{project_id}/edit-manifest/validate` — validate without saving.

### Rendering/export
- `POST /projects/{project_id}/renders` — enqueue render for a manifest version and preset.
- `GET /renders/{render_id}` — state/progress/metadata.
- `GET /projects/{project_id}/exports` — list completed exports.
- `POST /exports/{export_id}/download-url` — issue short-lived download URL.

## Error shape

```json
{
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "The uploaded file is not a supported video.",
    "field_errors": [],
    "retryable": false
  },
  "request_id": "uuid"
}
```

Do not leak stack traces, filesystem paths, storage credentials, provider responses or signed URLs in public errors.

## Job status shape

```json
{
  "id": "uuid",
  "status": "transcribing",
  "stage": "speech_to_text",
  "progress": 32,
  "message": "Transcribing audio",
  "retryable": false,
  "updated_at": "2026-11-16T00:00:00Z"
}
```

## Idempotency and concurrency
- Use idempotency keys for analysis and render enqueue operations.
- Job retries reuse the same logical job lineage; completed jobs must not be duplicated by network retry.
- Each manifest update increments `version`; reject stale `expected_version` with `409 CONFLICT`.
- Check project ownership for nested objects; never trust an ID without an authorization query.
