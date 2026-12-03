# Design Document

## Overview

The Community is a new, self-contained vertical slice added to the existing StoryForge backend
and mobile app: a forum with posts, flat comments, upvotes, reports, blocks, and team-only
moderation, gated behind sign-in, membership, and automatic screening. It follows the
architecture already used by `enhance`, `clip_jobs` and `feedback`: FastAPI routers under
`/api/v1`, SQLAlchemy models with UUID string ids and UTC timestamps, Celery for anything
that waits on an outside service, the existing local-storage HMAC-signed-URL mechanism (real
S3/R2 presigned URLs in production), and Alembic migrations that only add tables.

Nothing here touches video. Posts carry text and up to four still pictures. Pictures are
captured on the phone, stripped of EXIF/GPS by the same re-encode step the native media engine
already does for imported photos, uploaded through a one-use signed grant, decoded and
re-encoded again on the server (so a modified app cannot smuggle metadata or a hostile file to
another phone), and served back only through short-lived signed links.

The feature is off by default (`Community_Mode = off`) until an operator sets the grievance
contact and rules page address — Requirement 1.8. Screening fails closed: if a checking
service is unavailable or not configured, items wait for a moderator rather than publishing
unchecked — Requirement 8 (decision 4).

### Scope boundary with this codebase

- New backend package `app/community/` (models, screening, moderation) plus one router module
  per resource under `app/api/v1/community/`, all mounted under `/api/v1/community`.
- New Celery queue `community` for screening and legal-deadline checks, routed in
  `app.workers.celery_app`, alongside the existing `clips`/`voice`/`dub`/`enhance` queues.
- New mobile feature module `features/community/` (Riverpod + go_router), a fourth bottom-nav
  destination, and a `CommunityApi` client mirroring `EnhanceApi`.
- Reuses: `app.api.deps` (`CurrentUser`, `DbSession`), `app.api.ratelimit` (`per_user`, new
  `LIMITS` entries), `app.storage.factory.get_storage()` and `app/api/v1/storage.py` (one new
  key-prefix case, `community/`), `app.workers.maintenance` purge pattern, `app.api.errors`
  response shape, `app.api.v1.account.delete_account` (extended, not replaced).
- Does **not** touch: video upload, rendering, dubbing, enhance, image search, or any existing
  route, request or response shape (Requirement 29.2).

## Architecture

```mermaid
flowchart LR
    subgraph Phone["StoryForge_App (Flutter)"]
        Composer["Composer\n(draft, Image_Preparer)"]
        Feed["Feed / Post_Screen"]
        Mod["Moderation_Tools\n(moderator accounts)"]
    end

    subgraph API["FastAPI /api/v1/community"]
        Posts["posts, comments,\nupvotes, reports, blocks"]
        Members["members, names"]
        ModApi["moderation, audit"]
        Grant["storage grant\n(community/ prefix)"]
    end

    subgraph Workers["Celery queue: community"]
        Screen["screen_item task"]
        Picture["process_picture task"]
        Legal["legal_deadline_sweep\n(beat)"]
        Purge["community_purge\n(beat)"]
    end

    subgraph Ext["Screening adapters"]
        TextMod["Text moderation\n(provider adapter)"]
        ImgMod["Image moderation\n(provider adapter,\ngpu/ or cloud)"]
        Hash["CSAM hash-match\n(provider adapter, optional)"]
    end

    Composer -- "POST /posts, PUT upload grant" --> Posts
    Posts -- "enqueue" --> Screen
    Screen --> TextMod
    Screen --> ImgMod
    Screen --> Hash
    Screen -- "Pass/Hold/Reject" --> Posts
    Feed -- "GET /feed, /posts/{id}" --> Posts
    Mod -- "GET/POST /moderation/*" --> ModApi
    Posts <--> Members
    ModApi --> Legal
    Purge --> Posts
    Grant <--> Picture
```

**Why Celery for screening, not inline**: screening calls outside services (text and image
moderation providers) with real latency and failure modes; the existing codebase always pushes
such calls to a queue (`clip_tasks`, `dub_tasks`, `enhance_tasks`) and keeps the API responsive
and idempotent. `screen_item` follows the same retry/backoff pattern as `app.ai.retry` and
`GeminiTranslator` (Requirement 8.13).

**Why a new queue instead of reusing `celery`/`clips`**: screening volume is small (tens/day)
but must not queue behind clip analysis or dubbing, and a stuck screening task must not block
legal-deadline sweeps. A dedicated `community` queue mirrors the existing one-queue-per-concern
design in `celery_app.py`.

**Why local file storage reuse instead of a new storage mechanism**: `app/storage/local.py` and
`app/api/v1/storage.py` already implement one-use signed upload grants and short-lived signed
download links with HMAC tokens; Requirement 6.1 and Requirement 27.2 ask for exactly this
pattern. Community pictures get a new key prefix (`community/{post_id}/{picture_id}/...`) and a
new `_owner_row_id` case in `storage.py`, no new mechanism.

### Request flow: posting with pictures (Requirements 4, 5, 6, 7, 8)

```mermaid
sequenceDiagram
    participant App as StoryForge_App
    participant API as /api/v1/community
    participant DB as Postgres
    participant Q as community queue
    participant Mod as Screening adapters

    App->>API: POST /posts (text, category, picture_count)
    API->>DB: insert Post(state=checking), insert Picture rows (state=pending)
    API-->>App: 201 {post, pictures: [{id, upload_url}]}
    loop for each picture (<=4)
        App->>API: PUT upload_url (Upload_Picture bytes, <=1MB, one-use grant)
        API->>API: decode, verify JPEG signature, size/pixel caps, re-encode Feed_Picture+Full_Picture
        API->>DB: Picture state=uploaded
    end
    App->>API: POST /posts/{id}/submit
    API->>DB: Post state=checking (if not already)
    API->>Q: screen_item(post_id)
    Q->>Mod: text check, image check(s), CSAM hash (if configured)
    Mod-->>Q: pass | hold | reject (+reasons)
    Q->>DB: Post state = published | held | rejected
    API-->>App: GET /posts/{id} reflects new state (polled or on next feed refresh)
```

Submission only starts screening once every attached picture is `uploaded`; a post with 0
pictures screens immediately. If 30 minutes pass with no result the post is forced to `held`
(Requirement 8.14), enforced by the same `legal_deadline_sweep` beat task that watches
moderation deadlines.

## Components and Interfaces

### Backend modules

| Module | Responsibility |
|---|---|
| `app/db/models.py` (extended) | New ORM models: `Member`, `RulesAcceptance`, `Post`, `PostVersion`, `Picture`, `Comment`, `Upvote`, `Report`, `Block`, `ModerationAction` (audit), `ActivityItem`, `ReviewRequest`, `RestrictedRecord`, `DepartedMemberRecord`, `CommunityConfig`. |
| `app/community/names.py` | `name_key()` normalisation (NFKC, casefold, look-alike fold), reserved-word/reserved-match checks, contact-info detection (email/phone patterns) shared by name and content validation. |
| `app/community/permissions.py` | `require_member`, `require_moderator`, visibility predicate (`visible_to(item, user, blocks)` — Requirement 27.5), suspension/ban check. |
| `app/community/screening.py` | `Screener` protocol (text, image, hash-match adapters), `ScreeningResult` (pass/hold/reject + reasons), provider registry mirroring `app.ai.registry` / `app.ai.base.ProviderError`. |
| `app/community/moderation.py` | State transitions for `Item_State`, audit-log writer, deadline computation, flood-mode detector. |
| `app/community/retention.py` | Retention periods (config-backed, Requirement 24.14), purge queries. |
| `app/api/v1/community/members.py` | Join, name, rules acceptance, blocks. |
| `app/api/v1/community/posts.py` | Create/edit/delete post, picture upload grants, submit, feed, post detail. |
| `app/api/v1/community/comments.py` | Create/delete comment. |
| `app/api/v1/community/upvotes.py` | Upvote toggle. |
| `app/api/v1/community/reports.py` | Report item/member. |
| `app/api/v1/community/activity.py` | Activity list, unread count. |
| `app/api/v1/community/moderation.py` | Moderation queue, actions, audit log, Community_Mode, review requests — all `require_moderator`. |
| `app/api/v1/storage.py` (extended) | One new `_owner_row_id` prefix (`community`) resolving to `Picture` rows, grant check against `Picture.status == "awaiting_upload"`. |
| `app/workers/community_tasks.py` | `screen_item`, `legal_deadline_sweep` (beat, every 5 min), `community_purge` (beat, hourly, folded into existing `purge_expired` call site or its own task), `flood_mode_sweep` (beat, every 5 min). |
| `app/api/v1/account.py` (extended) | Call `app.community.retention.delete_member_data(db, storage, user_id)` before the existing deletion steps (Requirement 23.3). |
| `app/api/v1/system.py` (extended) | Add `community: CommunityInfo` (mode, limits, rules_page_url, grievance contact) to `SystemInfo`, matching the "public, no secrets" contract already documented there. |

### Screening provider adapters (`app/community/screening.py`)

Mirrors `app/ai/base.py`: a `Screener` is a `Protocol` with `info: ProviderInfo` and a method
per check; `ProviderError` propagates the same way. Three adapter seams:

```python
class TextScreener(Protocol):
    info: ProviderInfo
    def check_text(self, text: str, *, language_hint: str | None) -> ScreeningVerdict: ...

class ImageScreener(Protocol):
    info: ProviderInfo
    def check_image(self, path: Path) -> ScreeningVerdict: ...

class HashMatcher(Protocol):
    info: ProviderInfo
    def match_known_csam(self, path: Path) -> bool: ...
```

`ScreeningVerdict = Literal["pass", "hold", "reject"]` plus `reasons: list[str]`.
`get_text_screener()` / `get_image_screener()` / `get_hash_matcher()` read
`settings.community_text_screener` / `community_image_screener` / `community_hash_matcher`
(new config keys, default `""` = not configured). When a check's provider is not configured,
`Screener.check_*` is never called and the item is routed straight to `hold`
(Requirement 8.15) with the missing-service problem added to `/health/internal`
(Requirement 8.16), reusing the `problems` list pattern already in `app/api/health.py`.

**Image screening provider choice.** The `gpu/` service already runs FastAPI + PyTorch for
`enhance`; the design adds an `/moderate` endpoint there using an open-source NSFW/violence
classifier (e.g. a MIT/Apache-licensed image classification model such as
[Falconsai/nsfw_image_detection](https://huggingface.co/Falconsai/nsfw_image_detection), Apache-2.0)
run on CPU in development the same way `enhance` already does, rather than adding a new paid
cloud dependency to `pyproject.toml`. This keeps "never depend directly on a vendor" (steering:
architecture.md) — the `gpu/` call is itself behind the `ImageScreener` adapter, so a cloud
moderation API (e.g. a vendor's image-safety endpoint) can be swapped in later with no call-site
change. The exact model and its licence must be confirmed and pinned in `gpu/requirements.txt`
before this ships; flagged as a launch task, matching decision 13's wording that a real
CSAM hash-match service is a separate launch task the team must arrange access to.

**Text screening.** Rule-based checks (contact-info regex, repeat-post hash, reserved-word
match) run inline in the API, no adapter needed — they are deterministic and local
(Requirement 8.10, 8.11). Abuse/hate/spam/sexual-content classification is the adapter: Gemini
(already configured via `gemini_api_key`) can serve as the "cloud" `TextScreener`
implementation via a structured-output prompt, with a `DemoTextScreener` for development,
following exactly the `GeminiTranslator` / `DemoTranslator` pattern in `app/ai/dub.py`.

### Mobile modules (`mobile/lib/features/community/`)

| File | Responsibility |
|---|---|
| `community_models.dart` | `Post`, `Comment`, `Member`, `ActivityItem`, `Draft` — plain data classes, `fromJson`/`toJson`. |
| `community_api.dart` | `CommunityApi` (Dio + `AuthRetryInterceptor`, same shape as `EnhanceApi`): feed paging, post CRUD, picture upload/download, comments, upvotes, reports, blocks, activity, join/name, moderation calls. |
| `community_repository.dart` (Riverpod) | Cache of the first feed page (drift table, mirrors `core/db`), draft persistence (shared_preferences, one draft), unread-count polling (foreground + every 5 min, Requirement 22.6). |
| `image_preparer.dart` | Wraps `media_engine.importPhoto` (reused: upright JPEG, EXIF stripped by re-encode) plus the Community's own caps (1,600 px / 1 MB / JPEG-only) and a thumbnail-ratio placeholder. |
| `community_screen.dart`, `feed_tab.dart`, `post_screen.dart`, `composer_screen.dart`, `activity_list_screen.dart`, `moderation_*` screens | UI, one file per screen, feature-first layering per `engineering.md`. |
| `community_rules_screen.dart` | Renders rules text fetched from `/community/rules` (served to signed-out users too, via a public, non-versioned HTML page described in API Contract). |

`app/shell.dart` gains a fourth `NavigationDestination` between Exports and Settings
(Requirement 1.1) with a badge driven by `unreadActivityProvider`. `app/router.dart` gains a
`StatefulShellBranch` for `/community` plus top-level routes `/community/post/:id`,
`/community/compose`, `/community/activity`, `/community/moderation`.

## Data Models

All new tables live in one additive migration, `0009_community.py` (`down_revision = "0008"`),
following the existing style (string(36) UUID primary keys via `_uuid`, `DateTime(timezone=True)`
via `_now`/`onupdate=_now`, `ForeignKey(..., ondelete="CASCADE")` from child to `users.id`).

```mermaid
erDiagram
    USERS ||--o| MEMBERS : "becomes"
    MEMBERS ||--o{ RULES_ACCEPTANCES : accepts
    MEMBERS ||--o{ POSTS : authors
    MEMBERS ||--o{ COMMENTS : authors
    MEMBERS ||--o{ UPVOTES : casts
    MEMBERS ||--o{ REPORTS : files
    MEMBERS ||--o{ BLOCKS : "blocks (blocker)"
    MEMBERS ||--o{ BLOCKS : "is blocked (blocked)"
    POSTS ||--o{ PICTURES : has
    POSTS ||--o{ COMMENTS : has
    POSTS ||--o{ UPVOTES : has
    POSTS ||--o{ POST_VERSIONS : "earlier versions"
    POSTS ||--o{ REPORTS : "reported as"
    COMMENTS ||--o{ REPORTS : "reported as"
    MEMBERS ||--o{ REPORTS : "reported as"
    MODERATION_ACTIONS }o--|| MEMBERS : "acted by (nullable: system)"
    MEMBERS ||--o{ ACTIVITY_ITEMS : receives
    MEMBERS ||--o{ REVIEW_REQUESTS : files
```

### `members`

One row per user who has joined. `users.id` stays the backend's own identity; this table is the
Community's extra profile. Separate from `RulesAcceptance` history so the "current" name/role
lookup stays a single-row read.

| Column | Type | Notes |
|---|---|---|
| `user_id` | `String(36)` PK, FK `users.id` CASCADE | one-to-one with `users` |
| `public_id` | `String(36)` unique, default `_uuid` | Requirement 3.10 — never the account id |
| `community_name` | `String(30)` unique | current name; empty until joined is modelled as no row |
| `name_key` | `String(60)` unique, indexed | Requirement 3.12 invariant, enforced by a DB unique constraint (not just app logic) so the invariant holds even under concurrent inserts |
| `name_changed_at` | `DateTime(tz)` nullable | for the 30-day cooldown (Requirement 3.13) |
| `previous_name_keys` | `JSON` (list of `{name_key, released_at}`) | Requirement 3.14, 30-day hold |
| `is_moderator` | `Boolean` default `False` | set only by an Operator CLI command (Requirement 17.2), never by API |
| `joined_at` | `DateTime(tz)` | |
| `current_rules_version` | `String(20)` | last accepted version |
| `age_confirmed_at` | `DateTime(tz)` | Requirement 2.5 |
| `status` | `Enum(MemberStatus)` | `active`, `suspended`, `banned` |
| `suspended_until` | `DateTime(tz)` nullable | null for a ban (no end date) |
| `status_reason` | `String(500)` nullable | shown in the Problem_Message |
| `rules_reminder_due_at` | `DateTime(tz)` | Requirement 2.9, set to `joined_at`/`last reminder + 90 days` |
| `created_at`, `updated_at` | `DateTime(tz)` | |

A **check constraint** `name_key` matches the Name_Key normalisation output format keeps garbage
out at the DB layer; the real normalisation (Unicode fold, look-alikes) happens in
`app/community/names.py` before insert — the DB only guarantees *uniqueness*, not correctness of
the fold, which is why Property tests on `name_key()` matter (see Correctness Properties).

### `rules_acceptances`

Append-only history (Requirement 2.5, 19 audit needs, 23.11 "legal records kept").

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `user_id` | `String(36)` FK `users.id` CASCADE | |
| `rules_version` | `String(20)` | |
| `language` | `String(5)` | `en` or `hi` |
| `accepted_at` | `DateTime(tz)` | |

### `posts`

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `author_id` | `String(36)` FK `members.user_id` CASCADE | |
| `client_draft_id` | `String(64)` indexed | Requirement 7.9 idempotence key — one Draft -> one Post. Unique together with `author_id` (`uq_posts_author_draft`) |
| `category` | `Enum(Category)` | `suggestion`, `question`, `showcase`, `general` |
| `text` | `Text` | 3–2,000 chars enforced in the API (grapheme-aware, Requirement 4.4) |
| `state` | `Enum(ItemState)` | `checking`, `published`, `held`, `rejected`, `hidden`, `removed` |
| `suggestion_status` | `Enum(SuggestionStatus)` nullable | `open`, `planned`, `in_progress`, `done`, `declined`; null unless `category=suggestion` |
| `team_note` | `String(500)` nullable | |
| `screening_reasons` | `JSON` nullable | shown to author only |
| `published_at` | `DateTime(tz)` nullable | Newest-order sort key (Requirement 9.1) |
| `edited_at` | `DateTime(tz)` nullable | drives the "Edited" label |
| `edit_window_closes_at` | `DateTime(tz)` | `published_at + 24h`, computed on first publish, immutable after |
| `upvote_count` | `Integer` default 0 | denormalised, kept exact by the toggle transaction (Property 5) |
| `comment_count` | `Integer` default 0 | denormalised Published-comment count |
| `held_since` | `DateTime(tz)` nullable | deadline basis |
| `deadline_at` | `DateTime(tz)` nullable | earliest open deadline across reports/held/review, recomputed on state change |
| `created_at`, `updated_at` | `DateTime(tz)` | |
| `deleted_at` | `DateTime(tz)` nullable | soft delete; purge removes the row later |

Indexes: `(state, published_at)` for Newest feed paging; `(state, upvote_count, published_at)` for
Top order; `(author_id, state)` for "My posts"; `(category, suggestion_status, state)` for the
Suggestions filter.

### `post_versions`

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `post_id` | `String(36)` FK `posts.id` CASCADE | |
| `text`, `category` | as `posts` | snapshot before an edit replaces them |
| `picture_ids` | `JSON` (list of picture id strings) | pictures attached to that version |
| `created_at` | `DateTime(tz)` | |

Moderators only (Requirement 14.7); never purged while the post exists, purged with the post.

### `pictures`

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `post_id` | `String(36)` FK `posts.id` CASCADE, nullable | null while uploaded-but-unattached (orphan, purged after 24h — Requirement 24.5) |
| `owner_id` | `String(36)` FK `users.id` CASCADE | for the orphan purge and quota (Requirement 25.3) |
| `position` | `Integer` | 0–3, order within the post |
| `status` | `Enum(PictureStatus)` | `awaiting_upload`, `uploaded`, `screening`, `ready`, `rejected` |
| `upload_key`, `feed_key`, `full_key` | `String(500)` nullable | storage keys; `upload_key` deleted once `feed_key`/`full_key` exist (Requirement 6.7: DB keeps only keys, never bytes) |
| `width`, `height` | `Integer` nullable | of the stored Feed_Picture/Full_Picture (Requirement 6.8) |
| `bytes` | `Integer` nullable | uploaded size, for the 200 MB/member cap |
| `flagged` | `Boolean` default `False` | screening flagged this picture — blurred in Moderation_Tools (17.6) |
| `created_at` | `DateTime(tz)` | |

### `comments`

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `post_id` | `String(36)` FK `posts.id` CASCADE | |
| `author_id` | `String(36)` FK `members.user_id` CASCADE | |
| `text` | `Text` | 1–1,000 chars |
| `state` | `Enum(ItemState)` | same enum as posts (no `held` picture concerns, but held/rejected/hidden/removed all apply) |
| `screening_reasons` | `JSON` nullable | |
| `created_at` | `DateTime(tz)` | oldest-first sort key |
| `deleted_at` | `DateTime(tz)` nullable | |

Index: `(post_id, state, created_at)` for paging comments; `(post_id)` with a partial count for
the 500-comment cap (Requirement 11.5), enforced by a transactional count-then-insert (race is
acceptable to overshoot by a handful under concurrent load — not a legal requirement).

### `upvotes`

| Column | Type | Notes |
|---|---|---|
| `post_id` | `String(36)` FK `posts.id` CASCADE, PK (composite) | |
| `member_id` | `String(36)` FK `members.user_id` CASCADE, PK (composite) | |
| `created_at` | `DateTime(tz)` | |

Composite primary key makes "add the same Upvote twice" a no-op at the DB layer (Property 6,
idempotence) — the API does `INSERT ... ON CONFLICT DO NOTHING` (SQLite: `INSERT OR IGNORE` in
tests) and only increments `posts.upvote_count` when a row was actually inserted, in the same
transaction, keeping the Requirement 12.5 invariant exact rather than eventually-consistent.

### `reports`

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `reporter_id` | `String(36)` FK `members.user_id` CASCADE | |
| `target_type` | `Enum(ReportTarget)` | `post`, `comment`, `member` |
| `target_id` | `String(36)` | post/comment/member id, not a DB FK (polymorphic) |
| `reason` | `Enum(ReportReason)` | the nine listed reasons |
| `details` | `String(500)` nullable | |
| `status` | `Enum(ReportStatus)` | `open`, `closed` |
| `outcome` | `Enum(ReportOutcome)` nullable | `removed`, `action_taken`, `no_rule_broken` |
| `deadline_at` | `DateTime(tz)` | 2h (urgent) / 36h (other) from `created_at` |
| `closed_at`, `closed_by_id` | nullable | |
| `created_at` | `DateTime(tz)` | |

Unique constraint `(reporter_id, target_type, target_id)` makes repeat reports a no-op
(Property: Requirement 15.5 idempotence) — second insert is caught and treated as success.

### `blocks`

| Column | Type | Notes |
|---|---|---|
| `blocker_id` | `String(36)` FK `members.user_id` CASCADE, PK (composite) | |
| `blocked_id` | `String(36)` FK `members.user_id` CASCADE, PK (composite) | |
| `created_at` | `DateTime(tz)` | |

Composite PK enforces "at most one Block per pair" directly. A `CHECK (blocker_id <> blocked_id)`
stops self-blocks at the DB layer too.

### `moderation_actions` (the Audit_Log)

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `actor_id` | `String(36)` FK `users.id`, nullable | null means `"system"` (Requirement 19.2) |
| `actor_kind` | `Enum(ActorKind)` | `moderator`, `operator`, `system` |
| `action` | `Enum(ModerationActionType)` | approve, hide, remove, restore, change_category, set_suggestion_status, warn, suspend, ban, lift_suspension, lift_ban, reset_name, close_report, decide_review_request, set_community_mode, set_legal_hold, csam_mark, operator_role_grant, operator_role_revoke, operator_restricted_record_access |
| `target_type`, `target_id` | `String` | polymorphic, like `reports` |
| `reason` | `String(500)` nullable | rule broken / legal reference |
| `state_before`, `state_after` | `JSON` nullable | |
| `legal_reference` | `String(200)` nullable | court/government order reference (Requirement 20.1) |
| `created_at` | `DateTime(tz)` | append-only; no `updated_at` (Requirement 19.4) |

No `ON DELETE` for anything referencing this table from app code — rows are deleted only by the
1-year purge (Requirement 24.8) or never, under a legal hold. Application code never issues
`UPDATE` or app-level `DELETE` against this table; this is enforced by code review and a
dedicated repository function (`moderation_audit.append_only`) being the only writer, since
SQLAlchemy/Postgres has no cheap way to make a table immutable to its own owning role without
a second DB role, which is out of scope for a 1,000-user Postgres instance.

### `activity_items`

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `member_id` | `String(36)` FK `members.user_id` CASCADE | |
| `kind` | `Enum(ActivityKind)` | comment_on_post (combined), suggestion_status_changed, screening_result, moderation_decision, report_outcome, review_request_outcome, rules_reminder, new_rules_version |
| `target_type`, `target_id` | nullable | what to open on tap |
| `summary` | `String(300)` | precomputed text, no joins needed to render the list |
| `read_at` | `DateTime(tz)` nullable | |
| `combine_key` | `String(100)` nullable | e.g. `comment_on_post:{post_id}` — upsert target for Requirement 22.1 combining |
| `created_at` | `DateTime(tz)` | |

Unique constraint on `(member_id, combine_key)` where `combine_key IS NOT NULL AND read_at IS
NULL` is awkward in portable SQL, so combining is done in application code: on a new comment,
look up an existing unread row with the same `combine_key` and update its `summary`/`created_at`
instead of inserting, inside the same transaction as the comment's publish.

### `review_requests`

| Column | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `member_id` | `String(36)` FK `members.user_id` CASCADE | |
| `decision_type` | `Enum(ReviewableDecision)` | item_rejected, item_removed, warning, suspension, ban, name_reset |
| `decision_ref_id` | `String(36)` | moderation_actions.id or item id |
| `status` | `Enum(ReviewStatus)` | `open`, `upheld`, `overturned` |
| `assigned_moderator_id` | `String(36)` nullable | different moderator than the original decision (Requirement 21.10) |
| `deadline_at` | `DateTime(tz)` | `created_at + 7 days` |
| `decided_at`, `decided_by_id` | nullable | |
| `created_at` | `DateTime(tz)` | |

Unique constraint `(member_id, decision_ref_id)` — "one Review_Request per decision"
(Requirement 21.9).

### `restricted_records` and `departed_member_records`

These back Requirements 20.2/20.6, 23.7/23.8, and the Evidence_Store/Network_Record/
Departed_Member_Record glossary entries. Modelled as their own tables rather than reusing
`posts`/`comments` with a flag, because their access control is categorically different
(Operator-only, server command, never the moderator app — Requirement 17.17, 20.10).

| `restricted_records` | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `kind` | `Enum(RestrictedKind)` | `evidence_csam`, `network_record`, `preserved_item` |
| `payload` | `JSON` | item snapshot (text+picture keys) for `preserved_item`/`evidence_csam`; `{ip, port, user_id, action}` for `network_record` |
| `legal_hold` | `Boolean` default `False` | |
| `legal_hold_reason` | `String(300)` nullable | |
| `expires_at` | `DateTime(tz)` nullable | null while `legal_hold` |
| `created_at` | `DateTime(tz)` | |

| `departed_member_records` | Type | Notes |
|---|---|---|
| `id` | `String(36)` PK | |
| `email`, `community_name`, `public_id` | `String` | snapshot at departure |
| `joined_at`, `departed_at` | `DateTime(tz)` | |
| `accepted_rules_versions` | `JSON` | list of versions/timestamps |
| `expires_at` | `DateTime(tz)` | `departed_at + 180 days` |

Both tables are written only by server-side functions (`app.community.retention`), never exposed
through any API route to a moderator; Operator read access is a server CLI command
(`python -m app.cli community restricted-records ...`) that logs a `moderation_actions` row with
`actor_kind=operator` and the supplied reason (Requirement 19.3) — no new web admin surface.

### `community_config`

Single-row table (id fixed `"singleton"`) instead of new `Settings` fields, because
`Community_Mode`, the grievance contact and the rules-page address are **operational, runtime-
changeable facts** (Requirement 1.9: a mode change must apply within 1 minute across all
instances) rather than deploy-time configuration — a `Settings` (env-var) change would need a
redeploy, which Requirement 1.9 forbids.

| Column | Type | Notes |
|---|---|---|
| `id` | `String(20)` PK, fixed `"singleton"` | |
| `mode` | `Enum(CommunityMode)` default `off` | `off`, `read_only`, `open` |
| `grievance_officer_name` | `String(200)` nullable | |
| `grievance_officer_contact` | `String(300)` nullable | |
| `rules_page_url` | `String(300)` nullable | |
| `rules_version` | `String(20)` default `"1"` | |
| `flood_mode_until` | `DateTime(tz)` nullable | |
| `updated_at` | `DateTime(tz)` | |

`mode` only becomes `open`/`read_only` through a moderator API call that first checks
`grievance_officer_contact` and `rules_page_url` are set (Requirement 1.8) — enforced in
`app/api/v1/community/moderation.py`, not just by a migration default. Every request handler
reads this single row (cached in Redis with a 5-second TTL, same pattern as `/health/ready`'s
in-process cache) so the 1-minute propagation requirement is trivially met even across multiple
API processes.

### Migration plan

`migrations/versions/0009_community.py`, `down_revision = "0008"`: creates all tables above with
their indexes and constraints, in FK-dependency order (`members` before `posts`, `posts` before
`pictures`/`comments`/`upvotes`/`post_versions`, etc.), and inserts the single `community_config`
row with `mode="off"`. Entirely additive — no existing table is altered, satisfying
Requirement 29.2's "add the Community under new versioned routes" and the steering rule that
schema changes are explicit and versioned.

## API Contract

All routes below are under `/api/v1/community` (mounted unconditionally; `Community_Mode = off`
makes write routes return 503 rather than removing the routes — Requirement 1.7's "older server"
case is distinguished by a 404 on the whole prefix). `DbSession`/`CurrentUser` dependencies and
the `per_user(name)` rate-limit dependency follow the exact pattern of every existing router.
Full request/response field lists live in `API_CONTRACT.md` once implemented; this table is the
contract summary driving task breakdown.

| Method & path | Purpose | Auth | Rate limit (new `LIMITS` entry) |
|---|---|---|---|
| `GET /community/config` | Public: mode, rules_page_url, grievance contact (for the public Rules page) | none | — |
| `GET /community/rules` | Public: Community_Rules text, en/hi, current version | none | — |
| `POST /community/members` | Join: accept rules, confirm age, choose name | signed-in | `community:join` (10/h) |
| `GET /community/members/me` | Current member profile (name, status, moderator flag) | signed-in | — |
| `PATCH /community/members/me/name` | Change Community_Name | member | `community:name-change` (5/day) |
| `GET /community/members/blocked` | List blocked members | member | — |
| `POST /community/members/{id}/block` | Block a member | member | `community:block` (30/day) |
| `DELETE /community/members/{id}/block` | Unblock | member | — |
| `POST /community/posts` | Create a Post (text, category, picture_count) -> picture upload grants | member | `community:posts-create` (10/day, 2/day new-account — enforced in handler, not just `LIMITS`) |
| `POST /community/posts/{id}/pictures/{pid}` | (storage grant; see `app/api/v1/storage.py`) | one-use HMAC grant | — |
| `POST /community/posts/{id}/submit` | Start screening once pictures are uploaded | member, owner | `community:posts-create` shared bucket |
| `PATCH /community/posts/{id}` | Edit within the 24h window | member, owner | `community:posts-edit` (10/day) |
| `DELETE /community/posts/{id}` | Delete own post | member, owner | — |
| `GET /community/feed` | Paged feed: order, filters, cursor | signed-in (member for "My posts") | — |
| `GET /community/posts/{id}` | Post detail with comments page 1 | signed-in | — |
| `POST /community/posts/{id}/comments` | Create a comment | member | `community:comments-create` (50/day, 10/day new-account) |
| `DELETE /community/comments/{id}` | Delete own comment | member, owner | — |
| `POST /community/posts/{id}/upvote` | Toggle upvote | member, not author | `community:upvotes` (200/day) |
| `POST /community/reports` | Report a post/comment/member | signed-in | `community:reports` (20/day) |
| `GET /community/activity` | Activity list, paged | member | — |
| `GET /community/activity/unread-count` | Unread badge count | member | — |
| `POST /community/activity/mark-read` | Mark shown items read | member | — |
| `POST /community/review-requests` | File a Review_Request on a decision | member | — |
| `DELETE /community/account` *(not a route — see Account deletion)* | | | |
| `GET /community/moderation/queue` | Moderation_Queue, deadline-ordered | moderator | — |
| `POST /community/moderation/items/{id}/{action}` | approve, hide, remove, restore, change-category, set-suggestion-status, mark-csam | moderator | — |
| `POST /community/moderation/members/{id}/{action}` | warn, suspend, ban, lift, reset-name | moderator | — |
| `POST /community/moderation/reports/{id}/close` | Close a report with an outcome | moderator | — |
| `POST /community/moderation/review-requests/{id}/decide` | Uphold/overturn | moderator | — |
| `GET /community/moderation/audit` | Audit_Log for an item/member | moderator | — |
| `POST /community/moderation/config` | Set Community_Mode, grievance contact, rules_page_url, rules_version | moderator | — |

**Where Moderation_Tools live**: inside the StoryForge_App itself, shown only when
`members.me.is_moderator` is true (Requirement 17.1, 17.15 — "no web console"). No
server-rendered admin page is added; the moderation API above is consumed by the same app,
behind the same auth, through the same `CommunityApi` Dio client the ordinary member screens
use. This matches decision 15 exactly and avoids a second, separately-secured surface.

## Cost and Scale at ~1,000 Monthly Users

Grounded in decision 16's figures (30 posts/day, 100 comments/day, 500 upvotes/day, ~600
pictures/month) with Requirement 25's limits set at roughly 10× that:

- **Picture storage**: at most 1 MB per uploaded original, re-encoded to a Feed_Picture (≤200 KB)
  and a Full_Picture (≤1 MB) — worst case ~1.2 MB stored per picture. At 600 pictures/month that
  is ~720 MB/month gross; Requirement 24.2–24.4's deletion/rejection/removal purges and the
  200 MB/member cap (Requirement 25.3) keep steady-state storage well under 1 GB for the
  modelled user base, confirming decision 16's "~350 MB/month" estimate is conservative once
  purge lifetimes are applied.
- **Postgres rows**: at 30 posts + 100 comments + 500 upvotes/day, a year of full activity is
  roughly 11,000 posts, 36,500 comments, 182,500 upvote rows — trivial for Postgres with the
  indexes defined above; the composite-PK `upvotes` table in particular never needs a secondary
  uniqueness index.
  - Requirement 9.15's load-test figures (100,000 posts / 500,000 comments / 1,000,000 upvotes /
    1,000 blocks per requesting user) are roughly 10× a full year at this user base, giving
    headroom; the `(state, published_at)` and `(state, upvote_count, published_at)` indexes are
    sized against that load-test figure, not just the organic figure.
- **Screening calls**: ~30 text checks/day + up to 4 image checks per post with pictures. Well
  within typical per-minute/per-day quotas of a cloud text-moderation or Gemini-based checker;
  the image-moderation `gpu/` service only needs CPU-level throughput at this volume (seconds per
  image), unlike `enhance`'s GPU-bound video work.
- **Spam/flood ceiling**: Requirement 25's Flood_Mode trigger (>60 posts/hour or >300
  comments/hour) is roughly double the organic daily volume concentrated into one hour — a
  realistic attack threshold without being so low that a single enthusiastic day trips it.
- **Celery `community` queue**: at this volume (tens of screening tasks/day) the queue is almost
  always empty; the dedicated-queue decision (Architecture section) is about failure isolation
  and worst-case latency guarantees (Property 143), not steady-state throughput.

## File-by-File Change List

**Backend — new files**
- `backend/migrations/versions/0009_community.py`
- `backend/app/community/__init__.py`, `names.py`, `permissions.py`, `screening.py`,
  `moderation.py`, `retention.py`
- `backend/app/api/v1/community/__init__.py`, `members.py`, `posts.py`, `comments.py`,
  `upvotes.py`, `reports.py`, `activity.py`, `moderation.py`
- `backend/app/workers/community_tasks.py`
- `backend/tests/community/` (`fakes.py`, `text_gen.py`, `image_gen.py`, `test_*.py` per module)
- `gpu/moderate.py` (new `/moderate` endpoint alongside existing `enhance.py`), update
  `gpu/requirements.txt` with the pinned, licence-checked image classifier
- `docs/COMMUNITY.md` (routes, config keys, retention periods, moderation and CSAM procedures —
  Requirement 29.7)
- `scripts/evaluate_screening.py`, `docs/AI_EVALUATION.md` (Requirement 30.9)

**Backend — edited files**
- `backend/app/db/models.py` — add all new ORM classes from Data Models
- `backend/app/main.py` — import and `include_router` the seven new community routers under
  `_V1`, guarded by nothing extra (mode gating happens per-request, not per-router)
- `backend/app/api/v1/storage.py` — add a `community` prefix case to `_owner_row_id`/
  `_check_grant`, resolving to `Picture` rows
- `backend/app/api/v1/account.py` — call `app.community.retention.delete_member_data(...)` before
  the existing project/job deletion loop
- `backend/app/api/v1/system.py` — add `CommunityInfo` (mode, rules_page_url, grievance contact,
  limits) to `SystemInfo`
- `backend/app/api/health.py` — extend the `problems` list with the community checks (missing
  adapters, Flood_Mode, overdue queue, open urgent reports, open CSAM reporting tasks)
- `backend/app/api/ratelimit.py` — add the `community:*` entries to `LIMITS`
- `backend/app/workers/celery_app.py` — register `app.workers.community_tasks`, add the
  `community` queue to `task_routes`, add `legal-deadline-sweep`, `community-purge`,
  `flood-mode-sweep` to `beat_schedule`
- `backend/app/workers/maintenance.py` — either call into `app.community.retention`'s purge from
  the existing `purge_expired` task, or leave it a separate beat entry (implementation choice,
  record in `docs/COMMUNITY.md`)
- `backend/app/config.py` — add `community_text_screener`, `community_image_screener`,
  `community_hash_matcher`, `community_image_moderation_url`, retention-period overrides
  (Requirement 24.14)
- `backend/app/ai/registry.py` (or a new `app/community/screening_registry.py`, implementation
  choice) — register the text/image/hash screener adapters
- `backend/API_CONTRACT.md`, `backend/.env.example`, OpenAPI tags — updated per steering's
  "update docs whenever behavior/config/API changes"

**Mobile — new files**
- `mobile/lib/features/community/` — `community_models.dart`, `community_api.dart`,
  `community_repository.dart`, `image_preparer.dart`, `community_screen.dart`, `feed_tab.dart`,
  `post_screen.dart`, `composer_screen.dart`, `activity_list_screen.dart`,
  `community_rules_screen.dart`, `moderation_queue_screen.dart`, `moderation_item_screen.dart`,
  `join_flow_screen.dart`, `member_name_screen.dart`
- `mobile/test/community/` (`text_gen.dart`, `image_gen.dart`, widget/property tests per module)

**Mobile — edited files**
- `mobile/lib/app/shell.dart` — fourth `NavigationDestination`, badge
- `mobile/lib/app/router.dart` — `/community` branch plus `/community/post/:id`,
  `/community/compose`, `/community/activity`, `/community/moderation` routes
- `mobile/lib/core/models.dart` — extend `SystemInfo` parsing with the new `community` field
- `mobile/lib/core/providers.dart` — `communityApiProvider`, `unreadActivityProvider`,
  `communityConfigProvider`
- `mobile/lib/features/settings/settings_screen.dart` — "Temporary files" figure includes the
  picture cache; "Clear temporary files" clears it too
- `mobile/pubspec.yaml` — optionally add a property-testing package (see Testing Strategy); no
  image-processing package needed since `media_engine.importPhoto` is reused

**Unchanged by design** (explicitly, to keep Requirement 29.2's guarantee visible): every
existing route file in `backend/app/api/v1/` other than the four "edited" ones above; every
existing mobile feature module under `lib/features/` other than `settings_screen.dart`'s two-line
addition; the renderer, manifest, dubbing, enhance, and clip-analysis pipelines in full.

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions
of a system — essentially, a formal statement about what the system should do. Properties serve
as the bridge between human-readable specifications and machine-verifiable correctness
guarantees.*

The prework above classified every acceptance criterion; UI copy, device benchmarks, SLA/load
claims, and claims about an external provider's accuracy are covered by example tests,
benchmarks, or the evaluation-set process (Requirement 30.9) instead of property tests. The
properties below consolidate the prework's "merge" groups so each property has unique
validation value, per the property-reflection step.

### Property 1: Unread-count badge formatting

*For any* non-negative integer count of unread Activity_Items, the badge text equals the count
as a string when the count is 9 or less, and equals "9+" when the count is greater than 9.

**Validates: Requirements 1.3**

### Property 2: Community_Mode gates write actions and requires legal basics

*For any* Community_Mode and any sequence of New post/Comment/Upvote attempts, write actions are
offered only while the mode is `open`, and *for any* attempt to set the mode to `open` or
`read_only` while the grievance contact or the rules-page address is unset, the server refuses
the change and the mode remains unchanged.

**Validates: Requirements 1.5, 1.8**

### Property 3: Non-members may read and report without joining; writes require joining

*For any* signed-in user who is not yet a Member, requests to read the Feed, open a Post, read
the Community_Rules, Report, or Block succeed, while New post, Comment, and Upvote requests are
refused until the user completes the join steps.

**Validates: Requirements 2.1**

### Property 4: Joining records exactly the accepted facts

*For any* valid combination of an accepted Community_Rules version, an age confirmation of 18 or
older, and an available Community_Name, completing the join steps creates exactly one Member row
recording that rules version, the time, and the age confirmation, and no Member row is created
when the age is not confirmed.

**Validates: Requirements 2.5, 2.6**

### Property 5: Current-rules-version gate on writes

*For any* Member whose accepted rules version is not the server's current rules version, the
server refuses the Member's next Post, Comment, or Upvote and requires accepting the current
version first; *for any* Member on the current version, the same request succeeds.

**Validates: Requirements 2.7, 2.8**

### Property 6: Rules reminder is due after 90 days, once

*For any* Member whose time since the last rules acceptance or reminder is at least 90 days,
the server adds exactly one rules-reminder Activity_Item and resets the due time, and adds none
for a Member under 90 days.

**Validates: Requirements 2.9**

### Property 7: Community_Name acceptance matches the charset specification exactly

*For any* candidate string, the server accepts it as a Community_Name if and only if it is 3 to
30 characters, composed only of Latin letters, Devanagari letters and signs, digits 0–9, single
spaces, full stops, hyphens and underscores, and starts and ends with a letter or digit.

**Validates: Requirements 3.2**

### Property 8: Name_Key uniqueness is enforced across all registrations

*For any* sequence of Community_Name registrations, including names submitted at the same
moment, at most one registration per distinct Name_Key succeeds; every later registration whose
Name_Key equals an already-accepted Name_Key is refused with a "name is taken" message.

**Validates: Requirements 3.3, 3.12**

### Property 9: Reserved-match names are refused for ordinary members, accepted for moderators

*For any* Community_Name that is a Reserved_Match, the server refuses it when the submitting
account is not a moderator and accepts it when the account is a moderator.

**Validates: Requirements 3.4, 3.7**

### Property 10: Contact-info patterns in a name are refused

*For any* Community_Name containing an "@" character or 7 or more consecutive digits, the server
refuses the name with a message that names cannot contain email addresses or phone numbers.

**Validates: Requirements 3.5**

### Property 11: Screening-flagged names are refused

*For any* Community_Name for which the (possibly faked, for the test) Screening_Service reports
abuse, the server refuses the name with a Problem_Message.

**Validates: Requirements 3.6**

### Property 12: Team_Badge presence matches moderator role exactly

*For any* Member, a community response marks the author with the Team_Badge if and only if the
author's account currently has the moderator role.

**Validates: Requirements 3.8**

### Property 13: No email address or account id reaches a non-moderator (invariant)

*For any* community response returned to a user without the moderator role, the serialized body
contains no email address and no account id; it identifies authors only by Community_Name,
Public_Member_Id, Team_Badge, and join month.

**Validates: Requirements 3.10, 3.11, 17.17**

### Property 14: Name-change cooldown and succession

*For any* Member and any attempted Community_Name change less than 30 days after the previous
change, the server refuses the change and states the date of the next allowed change; *for any*
successful name change, the previous Name_Key becomes unavailable to every other Member for 30
days and every existing Item by that Member shows the new Community_Name immediately afterward.

**Validates: Requirements 3.13, 3.14**

### Property 15: Post action enabled only once a Category is chosen

*For any* Composer state, the Post action is enabled if and only if a Category has been chosen.

**Validates: Requirements 4.2**

### Property 16: Post text length acceptance matches the counted-character bound

*For any* string, the server accepts it as Post text if and only if its character count, counted
the same way as criterion 4.4 defines, is between 3 and 2,000 inclusive.

**Validates: Requirements 4.3**

### Property 17: Phone and server agree on character counts (metamorphic, cross-implementation)

*For any* string, including strings containing Devanagari text, emoji, and combined/combining
characters, the StoryForge_App's character count and the StoryForge_Server's character count of
that string are equal.

**Validates: Requirements 4.4**

### Property 18: Only http/https-prefixed substrings become tappable links

*For any* Item text containing arbitrary substrings that look like addresses, the set of spans
the StoryForge_App makes tappable equals exactly the substrings that start with "http://" or
"https://".

**Validates: Requirements 4.6**

### Property 19: Composer submissions carry only the allowed fields

*For any* Composer state, the serialized request sent to the server contains only text,
Category, and Pictures chosen by the Member, and never an error log, device detail, or app
version.

**Validates: Requirements 4.8**

### Property 20: Image acceptance matches the format/size/pixel specification exactly

*For any* picked file, the Image_Preparer accepts it if and only if it is JPEG, PNG, WebP, GIF,
HEIC, or HEIF, at most 50 MB, and at most 200 megapixels; for any file outside those bounds, the
Composer shows a Problem_Message naming the limit and leaves the Draft unchanged.

**Validates: Requirements 5.3, 5.4**

### Property 21: Attaching more pictures than remain caps at 4

*For any* Draft with M already-attached Pictures (0 ≤ M ≤ 4) and any attempt to add N more
pictures, the resulting attached count equals `min(4, M + N)`, and the excess is not added.

**Validates: Requirements 5.5**

### Property 22: Upload_Picture carries no metadata or GPS tag (property, explicit)

*For any* picked picture, including one with Picture_Metadata and a GPS location tag, the
Upload_Picture the Image_Preparer produces contains no Picture_Metadata and no GPS tag.

**Validates: Requirements 5.8**

### Property 23: Upload_Picture is upright within tolerance (property, explicit)

*For any* picked picture with an EXIF orientation, the Upload_Picture is upright, with a mean
pixel difference of at most 3% from the picked picture turned upright and scaled to the same
size.

**Validates: Requirements 5.9**

### Property 24: Animated pictures reduce to their first frame

*For any* animated GIF or animated WebP, the Upload_Picture the Image_Preparer produces equals
the still image derived from that file's first frame.

**Validates: Requirements 5.10**

### Property 25: A one-use upload grant admits exactly one successful upload, for its own owner only

*For any* community picture upload grant, at most one PUT request against it succeeds; a request
using a different member's grant, an expired grant, or a grant for a post the requester does not
own is refused.

**Validates: Requirements 6.1**

### Property 26: Non-JPEG or undecodable uploads are refused

*For any* byte stream that is not a decodable JPEG with a valid JPEG file signature, the server
refuses the upload.

**Validates: Requirements 6.2**

### Property 27: Oversized uploads are refused by dimension or byte size

*For any* uploaded picture larger than 1,600 pixels on its longest side or larger than 1 MB, the
server refuses the upload.

**Validates: Requirements 6.3**

### Property 28: Accepted uploads yield exactly a Feed_Picture and a Full_Picture with correct dimensions

*For any* accepted picture upload, the server produces exactly two derived files — a
Feed_Picture and a Full_Picture, each decoded and re-encoded from the uploaded pixels — and the
post response's width/height for that picture equal the dimensions of the stored files; no other
derived file is servable.

**Validates: Requirements 6.5, 6.8**

### Property 29: Server-side re-encoding strips metadata even from a crafted upload (property, explicit)

*For any* uploaded picture, including one with Picture_Metadata injected by a modified app, the
Feed_Picture and the Full_Picture the server produces contain no Picture_Metadata.

**Validates: Requirements 6.6**

### Property 30: A non-empty Composer always has a persisted, reloadable Draft

*For any* Composer state with non-empty text, a chosen Category, or at least one attached
picture, a Draft is persisted on the phone and is reloadable, including after the app restarts.

**Validates: Requirements 7.1**

### Property 31: At most one Draft exists at any time

*For any* sequence of Draft-saving operations, exactly one Draft exists afterward.

**Validates: Requirements 7.2**

### Property 32: Discarding a Draft removes it and every one of its pictures from the phone

*For any* Draft with N attached Upload_Pictures, confirming Discard leaves no Draft and none of
the N picture files on the phone.

**Validates: Requirements 7.4**

### Property 33: Send failure always preserves the Draft and offers Retry

*For any* injected failure (connection loss, 4xx, 5xx) while sending a Post, the Composer shows a
Problem_Message naming the reason, keeps the Draft, and offers Retry.

**Validates: Requirements 7.7**

### Property 34: Retry re-uploads exactly the pictures the server has not received

*For any* Draft with a subset of its Pictures already confirmed uploaded, tapping Retry uploads
exactly the complementary subset.

**Validates: Requirements 7.8**

### Property 35: At most one Post results from any sequence of sends, retries, and duplicate requests (idempotence, explicit)

*For any* sequence of send, retry, cancel, and repeated requests carrying the same Draft's
client-generated id, the server creates at most one Post.

**Validates: Requirements 7.9**

### Property 36: Recovering a Rejected post opens a Draft with the rejected content

*For any* Rejected Post within 24 hours of its rejection, choosing "Edit and send again" opens a
Draft whose text, Category, and Pictures equal the rejected Post's.

**Validates: Requirements 7.13**

### Property 37: Submitting an Item always starts screening exactly once

*For any* new Post or Comment, the resulting state is Checking and exactly one screening task is
enqueued for it.

**Validates: Requirements 8.1**

### Property 38: A configured hash matcher runs before other picture checks

*For any* Picture and a configured (possibly faked) known-CSAM hash matcher, the matcher runs
before any other picture check, and a match short-circuits the remaining checks.

**Validates: Requirements 8.4**

### Property 39: Screening always yields exactly one verdict with reasons

*For any* combination of adapter outputs (text verdict, zero or more picture verdicts, hash-match
result), the screening aggregation produces exactly one of Pass, Hold, or Reject for the Item,
accompanied by a reasons list.

**Validates: Requirements 8.5**

### Property 40: Screening verdict determines the Item's resulting state and side effects exactly

*For any* Item and any screening verdict, the Item's resulting state and side effects match the
verdict: Pass makes it Published; Hold makes it Held and adds it to the Moderation_Queue; Reject
makes it Rejected and adds an Activity_Item for the author carrying the reason and the
Review_Request action.

**Validates: Requirements 8.6, 8.7, 8.8**

### Property 41: New-account posts with a web address are always held

*For any* Post from a New_Account that contains a web address, the screening verdict includes
Hold.

**Validates: Requirements 8.9**

### Property 42: Repeated text from the same member within 24 hours is rejected

*For any* two Posts by the same Member with identical text sent within 24 hours of each other,
the second is Rejected with the reason that the text was already posted.

**Validates: Requirements 8.10**

### Property 43: Contact information in an Item is rejected

*For any* Item whose text contains an email address pattern or a phone number pattern, the
screening verdict is Reject with the reason that the contact details would be visible to
everyone.

**Validates: Requirements 8.11**

### Property 44: A flaky outside checking service is retried per the backoff policy, without losing the Item

*For any* sequence of up to 3 injected outside-service failures followed by a success or a final
failure, the number of retry attempts and the resulting Item state (still Checking while retries
remain available) match the documented backoff policy.

**Validates: Requirements 8.13**

### Property 45: Unresolved screening after 30 minutes forces Held

*For any* Item whose Checking state began at least 30 minutes ago with no verdict, the deadline
sweep makes it Held and adds it to the Moderation_Queue.

**Validates: Requirements 8.14**

### Property 46: Missing adapters force Hold and surface as a health problem

*For any* check whose adapter is not configured, every Item needing that check receives Hold
regardless of content, and that missing adapter appears in the Internal_Health_Page problem
list; once configured, it no longer appears.

**Validates: Requirements 8.15, 8.16**

### Property 47: Test-checker results are labelled as test results

*For any* screening result produced while a development test checker is active, the
corresponding Audit_Log and Moderation_Tools entries are labelled as test results.

**Validates: Requirements 8.17**

### Property 48: Author sees a state-appropriate label and reason

*For any* Item in Checking, Held, or Rejected state, the author's view includes the matching
label ("Checking", "Waiting for review", or "Not published") and the reason, when one exists.

**Validates: Requirements 8.18**

### Property 49: Feed ordering matches the documented sort for both orders

*For any* set of Published Posts, the Newest order equals sorting by first-published time
descending, and the Top order equals sorting by Upvote count descending with ties broken by
newer-first.

**Validates: Requirements 9.1, 9.2, 12.10**

### Property 50: Feed filters return exactly the matching predicate, with the My-posts visibility exception

*For any* set of Posts and a chosen filter (category, Suggestion_Status sub-filter, or My posts),
the returned Posts equal exactly those matching that filter's predicate; under My posts, the
viewer's own Posts appear in every Item_State, each labelled with its state, overriding the
normal visibility restriction for that viewer only.

**Validates: Requirements 9.3, 9.4, 9.5**

### Property 51: Feed row rendering includes every documented field, correctly sourced

*For any* Post, the rendered feed row includes the author's Community_Name, Letter_Avatar, and
Team_Badge, the Category, the Post's age, the first 300 characters of the text with a More
action when truncated, the Pictures, the Upvote count, the Published-comment count, the
Suggestion_Status, and the "Edited" label when applicable — each value matching the Post's
underlying data.

**Validates: Requirements 9.6**

### Property 52: Newest-order paging is complete and duplicate-free under concurrent publication

*For any* sequence of pages fetched in the Newest order while other Posts are being published,
the pages together contain, exactly once each, every Post that was Published when the first page
loaded and remains Published, and no Post appears more than once across the pages in either
order.

**Validates: Requirements 9.8, 9.9**

### Property 53: A stale first page is reloaded, a fresh one is not

*For any* cached first page, the Feed reloads it on screen open if and only if it is older than
10 minutes.

**Validates: Requirements 9.11**

### Property 54: Picture placeholder aspect ratio matches the picture's dimensions

*For any* Picture with known width and height, the placeholder shown while it loads has that same
width-to-height ratio.

**Validates: Requirements 10.3**

### Property 55: Picture cache stays within bounds under LRU eviction and 7-day expiry

*For any* sequence of picture cache insertions and views, the cache never exceeds 100 MB, evicts
the least-recently-shown pictures first when over budget, and contains no picture older than 7
days.

**Validates: Requirements 10.5**

### Property 56: A cached picture is never re-downloaded merely because its link was renewed

*For any* Picture already present in the phone's cache by picture id, renewing its Picture_Link
does not trigger a new download.

**Validates: Requirements 10.6**

### Property 57: Deletion/hide/remove notifications clear the phone's cached copy

*For any* Post the server reports as deleted, Hidden, or Removed, the phone's cached text and
pictures for that Post are absent afterward.

**Validates: Requirements 10.7**

### Property 58: Clearing temporary files empties the picture cache (round trip)

*For any* non-empty picture cache, choosing "Clear temporary files" leaves the cache empty.

**Validates: Requirements 10.9**

### Property 59: Comment list rendering, ordering, and paging

*For any* set of Published Comments on a Post, they render oldest-first, 50 at a time, each with
the author's Community_Name, Letter_Avatar, Team_Badge, and age.

**Validates: Requirements 11.1**

### Property 60: Comment text length acceptance matches the counted-character bound

*For any* string, the server accepts it as Comment text if and only if its character count is
between 1 and 1,000 inclusive; Comments never accept Pictures.

**Validates: Requirements 11.2**

### Property 61: Comment send failure preserves the text and offers Retry

*For any* injected failure while sending a Comment, the text remains in the text box and a
Problem_Message with Retry is shown.

**Validates: Requirements 11.4**

### Property 62: The 500-comment cap is a hard boundary

*For any* Post with exactly 500 Comments (Published or Checking), a further Comment is refused
with a Problem_Message that the Post is closed for comments; at 499, a further Comment succeeds.

**Validates: Requirements 11.5**

### Property 63: Hidden or Removed posts refuse new Comments

*For any* Post in the Hidden or Removed state, a new Comment is refused regardless of its
content.

**Validates: Requirements 11.6**

### Property 64: Upvote toggle, with an ownership exception (round trip, idempotence, explicit)

*For any* Member and Post where the Member is not the author: tapping Upvote with no existing
Upvote adds exactly one; tapping Upvote again removes it, restoring the original count (round
trip); adding the same Upvote twice gives the same count as adding it once (idempotence); and
tapping Upvote when the Member is the author is refused with the count unchanged.

**Validates: Requirements 12.2, 12.3, 12.4, 12.6, 12.7**

### Property 65: Upvote count always equals the number of distinct upvoting members (invariant, explicit)

*For any* Post, at every point after any sequence of Upvote toggles, the Post's Upvote count
equals the number of Members with an Upvote on it.

**Validates: Requirements 12.5**

### Property 66: Optimistic Upvote UI rolls back exactly on refusal

*For any* server response to an Upvote tap, the StoryForge_App shows the new count at once, and,
for any refusal, restores exactly the pre-tap count together with a Problem_Message.

**Validates: Requirements 12.8**

### Property 67: Voter identity is visible only to moderators

*For any* Post and any non-moderator requester, the response never includes the list of Members
who upvoted it; a moderator's request does include it.

**Validates: Requirements 12.9**

### Property 68: Suggestion_Status defaults and follows Category changes

*For any* newly created Suggestion Post, its Suggestion_Status starts Open; *for any* Post whose
Category is changed to Suggestion, its Suggestion_Status becomes Open; *for any* Suggestion Post
whose Category is changed away from Suggestion, its Suggestion_Status and Team_Note become null.

**Validates: Requirements 13.1, 13.5, 13.6**

### Property 69: Setting a Suggestion_Status is reflected exactly and notifies the right members

*For any* Suggestion_Status and optional Team_Note a moderator sets, the Post shows exactly that
status and note afterward, and an Activity_Item is created for exactly the set containing the
Post's author and every Member with an Upvote on the Post.

**Validates: Requirements 13.3, 13.4**

### Property 70: Edit availability is exactly the documented boolean condition

*For any* Post and elapsed time since first publication and Suggestion_Status, Edit is offered to
the author if and only if fewer than 24 hours have passed and the Suggestion_Status is Open or
absent; outside that condition, an edit attempt is refused with a Problem_Message that editing
has closed, and the Post is unchanged.

**Validates: Requirements 14.1, 14.6**

### Property 71: Edit screening preserves the previously published version until the edit's own verdict is known

*For any* edit submission, the publicly visible version of the Post during the edit's screening
equals the pre-edit version; when the edit's verdict is Pass, the new version is published and
labelled "Edited"; when the verdict is Hold or Reject, the previous version stays published and
an Activity_Item with the reason is added for the author.

**Validates: Requirements 14.3, 14.4, 14.5**

### Property 72: Every edit is preserved as a readable version for moderators

*For any* sequence of edits to a Post, the number of stored previous versions equals the number
of edits, and every one of them remains readable by moderators while the Post exists.

**Validates: Requirements 14.7**

### Property 73: Delete availability excludes only the Removed state

*For any* Item a user owns, Delete is offered if and only if its state is not Removed.

**Validates: Requirements 14.9**

### Property 74: Deleting a Post removes it, its Pictures, and its Comments from every view and storage

*For any* Post with N Comments and M Pictures, after the author deletes it, none of the Post, its
Comments, or its Pictures remain visible to any user or retrievable from storage.

**Validates: Requirements 14.11**

### Property 75: Deleting a Comment removes it from every view

*For any* Comment, after the author deletes it, it is absent from every user's view of the Post.

**Validates: Requirements 14.12**

### Property 76: Non-owners can never edit or delete another user's Item (permission property, explicit)

*For any* user and any Item owned by a different user, an edit or delete request is refused and
the Item is unchanged.

**Validates: Requirements 14.13**

### Property 77: Report availability excludes self

*For any* Item or Member and any viewing user, Report is offered if and only if the target is not
the viewing user themself.

**Validates: Requirements 15.1**

### Property 78: "Something else illegal" requires a minimum description

*For any* Report submission, sending is blocked if and only if the reason is "Something else
illegal" and the details text has fewer than 10 characters.

**Validates: Requirements 15.3**

### Property 79: Accepted reports always get a correct deadline and confirmation

*For any* accepted Report, a Moderation_Queue entry exists with the correct Deadline (2 hours for
an Urgent_Reason, 36 hours otherwise), and the reporter receives a confirmation Activity_Item.

**Validates: Requirements 15.4**

### Property 80: Repeated reports on the same target count as one (idempotence, explicit)

*For any* user and target, reporting the same target more than once results in exactly one open
Report.

**Validates: Requirements 15.5**

### Property 81: Urgent reports hide the target and surface on the health page until decided

*For any* Report carrying an Urgent_Reason, the target becomes Hidden and appears in the
Internal_Health_Page problem list; once a moderator decides it, it no longer appears there.

**Validates: Requirements 15.6, 15.7**

### Property 82: The 3-distinct-reporter threshold for hiding is a hard boundary

*For any* Published Item, it becomes Hidden if and only if at least 3 open Reports from distinct
reporters whose accounts are not New_Accounts exist on it; 2 such reports do not hide it.

**Validates: Requirements 15.8**

### Property 83: A reporter's hiding power is capped at 3 per day

*For any* reporter whose Reports have already hidden 3 Items on the same day, further Reports
that day are added to the Moderation_Queue without hiding their targets.

**Validates: Requirements 15.9**

### Property 84: Closing a Report always notifies the reporter with the exact outcome

*For any* Report a moderator closes, the reporter's resulting Activity_Item states exactly the
outcome chosen (removed, action taken, or no rule broken).

**Validates: Requirements 15.10**

### Property 85: Reporter identity is visible only to moderators

*For any* Report and any non-moderator requester, the response never includes the reporter's
identity; a moderator's request does.

**Validates: Requirements 15.11**

### Property 86: Block availability excludes self and moderators

*For any* viewer and target Member, Block is offered if and only if the target is not the viewer
and the target is not a moderator.

**Validates: Requirements 16.1**

### Property 87: Blocking and unblocking is a visibility round trip, enforced server-side (property, explicit)

*For any* blocker and blocked Member, while the Block exists, no server response to the blocker
contains any Item by the blocked Member; blocking also removes the blocked Member's Items from
the blocker's phone-side cache at once; unblocking restores the blocked Member's Published Items
to the blocker's responses, matching their visibility before the Block.

**Validates: Requirements 16.2, 16.3, 16.4, 16.7**

### Property 88: A blocked member cannot comment on the blocker's posts

*For any* Member blocked by a Post's author, a Comment attempt by that Member on that Post is
refused with a Problem_Message.

**Validates: Requirements 16.5**

### Property 89: Blocks are visible only to the blocker and moderators

*For any* user's list of Blocks and any other non-moderator requester, the Blocks are not
returned; the blocker's own request and a moderator's request do return them.

**Validates: Requirements 16.8**

### Property 90: The 1,000-block cap is a hard boundary

*For any* user with exactly 1,000 Blocks, a further Block is refused with a Problem_Message
stating the limit; at 999, a further Block succeeds.

**Validates: Requirements 16.9**

### Property 91: Moderation_Tools visibility matches the moderator role exactly

*For any* account, the Moderation_Tools are offered if and only if the account's moderator role
is set.

**Validates: Requirements 17.1**

### Property 92: Non-moderator moderation requests are always refused and change nothing (permission property, explicit)

*For any* moderation request (approve, hide, remove, restore, change category, set
Suggestion_Status, warn, suspend, ban, lift, reset name, close report, decide review request,
set Community_Mode, set legal hold) from an account without the moderator role, the server
refuses the request and every Item, Member, Report, and Review_Request remains unchanged.

**Validates: Requirements 13.2, 17.3**

### Property 93: Moderation_Queue ordering matches ascending deadline with correct time-left

*For any* set of Held Items, open Reports, and open Review_Requests, the Moderation_Queue lists
them in ascending Deadline order, and each entry's displayed time-left equals its Deadline minus
the current time.

**Validates: Requirements 17.4**

### Property 94: Moderation_Queue entry rendering includes every documented field

*For any* Moderation_Queue entry, the rendered fields include the Item with all Pictures and
earlier versions, the author's Community_Name, Public_Member_Id, account age, earlier moderation
actions, the Report_Reasons with counts and details, and the Screening_Service's reasons.

**Validates: Requirements 17.5**

### Property 95: Flagged or urgently-reported pictures start blurred

*For any* Picture that the Screening_Service flagged or that was reported with an Urgent_Reason,
the Moderation_Tools render it blurred until a moderator taps to reveal it.

**Validates: Requirements 17.6**

### Property 96: Moderator actions transition an Item's state exactly as documented, with the matching side effects

*For any* Item and any moderator action — Approve on a Held Item, Hide on a Published Item,
Remove on an Item, Restore on a Hidden or Removed Item, or Change category on a Post — the
Item's resulting state and recorded side effects (rule recorded and an author Activity_Item on
Remove) match that action exactly.

**Validates: Requirements 17.7, 17.8, 17.9, 17.10, 17.11**

### Property 97: Deciding an Item closes every one of its open Reports with that decision

*For any* Item with N open Reports, a moderator's decision on the Item closes all N Reports with
an outcome matching that decision.

**Validates: Requirements 17.12**

### Property 98: Clearing a report-triggered hide republishes the Item

*For any* Item that became Hidden because of Reports (Property 82), closing its last open Report
with "No rule broken" makes the Item Published again.

**Validates: Requirements 17.13**

### Property 99: Hidden or Removed items, and CSAM-marked items, stop being served everywhere, including through earlier links (property, explicit)

*For any* Item that becomes Hidden, Removed, or marked CSAM, and *for any* Picture_Link issued
for it before that change, every subsequent request for the Item or its Pictures — including
through that earlier link — is refused.

**Validates: Requirements 17.14, 20.5, 27.3**

### Property 100: Overdue queue entries and open urgent reporting tasks surface on the health page

*For any* Moderation_Queue entry past its Deadline, or any CSAM reporting task open more than 24
hours, it appears in the Internal_Health_Page problem list; once decided, closed, or still within
its deadline/window, it does not.

**Validates: Requirements 17.15, 20.9**

### Property 101: An Item Held 30 days without a decision is auto-rejected

*For any* Item that has been Held for at least 30 days with no moderator decision, the sweep
makes it Rejected and adds an Activity_Item for the author stating it could not be reviewed in
time.

**Validates: Requirements 17.16**

### Property 102: Warning, suspension, and ban side effects are exactly as documented

*For any* Member a moderator warns, suspends (1, 7, or 30 days), or bans, the resulting
Activity_Item carries the rule or reason, the end date when one applies, a link to the
Community_Rules_Page, and the Review_Request action.

**Validates: Requirements 18.1, 18.4**

### Property 103: Suspended and banned members are refused every write, with the correct end-date message (permission property, explicit)

*For any* suspended or banned Member, every Post, Comment, Upvote, and Community_Name-change
attempt is refused with a Problem_Message; for a Suspension, the message states the correct end
date.

**Validates: Requirements 18.2, 18.3, 18.9**

### Property 104: Banning removes the member's upvotes and preserves the count invariant

*For any* banned Member with N existing Upvotes, after the ban none of those N Upvotes remain,
and every affected Post's Upvote count still equals the number of its remaining upvoting
Members (Property 65 continues to hold).

**Validates: Requirements 18.5**

### Property 105: "Remove all posts and comments" on a ban is a hard boolean gate

*For any* banned Member with N Items, every one of the N Items becomes Removed if and only if the
ban was issued with the "Remove all posts and comments" option.

**Validates: Requirements 18.6**

### Property 106: A Suspension's end date passing lifts it automatically (round trip)

*For any* Suspension whose end date has passed, the sweep restores the Member to active status
without a moderator's action, with writes behaving as before the Suspension.

**Validates: Requirements 18.7**

### Property 107: Suspended or banned members retain the documented allowed actions

*For any* suspended or banned Member, reading the Feed, Reporting, Blocking, deleting their own
Items, and leaving the Community all still succeed; every feature outside the Community remains
available.

**Validates: Requirements 18.8, 18.10**

### Property 108: Name reset shows the fallback label and gates the next write

*For any* Member whose Community_Name a moderator resets, their Items render under "Member"
followed by the last 4 characters of the Public_Member_Id, and their next Post, Comment, or
Upvote is refused until they choose a new Community_Name.

**Validates: Requirements 18.11**

### Property 109: Every moderation action and system/operator state change produces exactly one correctly attributed Audit_Log entry, in effect order (invariant, explicit)

*For any* sequence of moderator actions, system-driven state changes (screening verdicts,
report-triggered hides, 30-day auto-rejections, Flood_Mode toggles), and Operator actions (role
grant/revoke, Restricted_Record access), the Audit_Log contains exactly one entry per action, in
the order the actions took effect, each carrying the correct actor (moderator, "system", or
Operator), time, action, target, reason, state before/after, and — for Operator legal access —
the request reference.

**Validates: Requirements 19.1, 19.2, 19.3, 19.6**

### Property 110: Audit_Log entries never carry content or personal data

*For any* Audit_Log entry, it refers to Items and Members only by id, and never contains post
text, comment text, picture bytes, or an email address.

**Validates: Requirements 19.7**

### Property 111: Audit_Log is always returned newest-first

*For any* Audit_Log query for an Item or a Member, the returned entries are ordered by time
descending.

**Validates: Requirements 19.8**

### Property 112: A legal-order removal records its reference and date exactly

*For any* removal performed under a court or government order with a supplied reference, the
Audit_Log entry stores that reference and date unchanged.

**Validates: Requirements 20.1**

### Property 113: Illegal-content removal preserves a 180-day Restricted_Record outside normal visibility

*For any* Item a moderator removes as illegal content, a Restricted_Record for the Item, its
Pictures, and the related Network_Records exists with an expiry 180 days after the removal, and
none of it appears in any normal community response.

**Validates: Requirements 20.2**

### Property 114: A known-CSAM hash match routes the Picture to the Evidence_Store before any user can see it

*For any* Picture that a (faked, for the test — never real CSAM material, per Requirements 30.7
and 30.8) known-CSAM hash matcher reports as a match, the Picture is never servable through the
normal picture-serving path and exists only in the Evidence_Store; the owning Post becomes
Rejected with a generic reason, the author is suspended pending the Grievance_Officer's
decision, and the match appears as an urgent Internal_Health_Page problem.

**Validates: Requirements 20.3, 20.4**

### Property 115: Marking an Item as CSAM produces the full documented set of side effects

*For any* Item a moderator marks as CSAM, the Item and its Pictures stop being served (Property
99); the Item, its Pictures, and the author's Network_Records move to the Evidence_Store with a
legal hold of at least 180 days; the author is banned and every other Item of the author becomes
Hidden pending review; and a reporting task opens, closing only when a moderator records the
report reference.

**Validates: Requirements 20.6, 20.7, 20.8**

### Property 116: Evidence_Store content never appears through Moderation_Tools

*For any* Moderation_Tools query, no response contains Evidence_Store content; such content is
reachable only through a logged Operator server command.

**Validates: Requirements 20.10**

### Property 117: Every removal, suspension, and ban notice links to the Community_Rules_Page

*For any* Activity_Item notifying a removal, Suspension, or Ban, it includes a link to the
Community_Rules_Page.

**Validates: Requirements 21.7**

### Property 118: Review_Requests always get a correct deadline, confirmation, one-per-decision guarantee, and a different moderator

*For any* Review_Request a Member files, a Moderation_Queue entry exists with Deadline =
creation time + 7 days and a confirmation Activity_Item is sent; a second Review_Request on the
same decision is refused (one per decision); and, whenever at least 2 moderators exist, the
assigned moderator differs from the moderator who made the original decision.

**Validates: Requirements 21.8, 21.9, 21.10**

### Property 119: Deciding a Review_Request applies the chosen outcome and notifies the Member

*For any* Review_Request decision (uphold or overturn), the underlying Item or Member state
matches the chosen outcome exactly, and the Member receives an Activity_Item stating that
outcome.

**Validates: Requirements 21.11**

### Property 120: Comments on a Member's post combine into one unread Activity_Item per post

*For any* sequence of N Comments by other Members on one Post, the Post's author has exactly one
unread Activity_Item referencing that Post, not N, and its summary reflects the latest comment.

**Validates: Requirements 22.1**

### Property 121: Every documented trigger produces exactly one Activity_Item of the matching kind

*For any* event of a documented kind other than a comment (Suggestion_Status change, screening
result other than Pass, moderation decision, Report outcome, Review_Request outcome, rules
reminder, new Community_Rules version), exactly one Activity_Item of that kind is created for the
intended recipient.

**Validates: Requirements 22.2**

### Property 122: Activity_List ordering and unread marking, with read-on-open (invariant + round trip)

*For any* set of Activity_Items, the Activity_List renders them newest-first with unread items
marked exactly where `read_at` is null; opening the list marks every then-shown item read.

**Validates: Requirements 22.3, 22.4**

### Property 123: Leaving or deleting the account removes all of a Member's community data except the documented exceptions (property, explicit)

*For any* Member's Posts, Comments, Pictures, Upvotes, Blocks, Activity_Items, and
Community_Name, after the Member leaves the community or deletes the account, none of them
appear in any community response; the only data about the Member that remains is Restricted
Records, Audit_Log entries, and Reports stripped of the Member's identity; a Post's Comments by
other Members are deleted together with that Post; the Member's identity is removed from Reports
they filed while the Reports themselves are kept for moderators; and the `users` row survives
when the Member merely leaves the community.

**Validates: Requirements 23.2, 23.3, 23.5, 23.6, 23.9**

### Property 124: An Item under an open Report or legal hold at deletion time survives as a Restricted_Record with the correct expiry

*For any* Item that has an open Report or a legal hold when its author's community data is
deleted, the Item is kept as a Restricted_Record until the Report closes or the hold ends, and
for at most 180 days when no hold applies.

**Validates: Requirements 23.7, 24.2**

### Property 125: Deletion creates a Departed_Member_Record and holds the released name for 180 days

*For any* community-data deletion, a Departed_Member_Record with a 180-day expiry is created, and
the Member's released Name_Key is unavailable to other Members for 180 days.

**Validates: Requirements 23.8**

### Property 126: An interrupted deletion never leaves data visible, and the purge finishes it

*For any* community-data deletion interrupted part-way (simulated by fault injection), the
Member's Items remain outside every user's view, and a subsequent purge run completes the
deletion within 24 hours.

**Validates: Requirements 23.10**

### Property 127: Sign-out and account deletion clear all three phone-side caches

*For any* phone-side Draft, kept Feed page, and picture cache state, after sign-out or account
deletion all three are empty.

**Validates: Requirements 23.12**

### Property 128: The purge leaves no record or file older than its retention period plus 2 hours, honouring legal holds and configuration (invariant, explicit)

*For any* kind of community data with a retention period (Removed Items at 180 days, Rejected
Items at 30 days, orphaned Pictures at 24 hours, Network_Records at 180 days, closed
Reports/Review_Requests at 180 days, Audit_Log entries at 1 year, Activity_Items at 90 days,
Departed_Member_Records at 180 days, released Evidence_Store content within 24 hours of a lifted
hold) and for any configured override of that period, the purge leaves no record or file of that
kind older than its (possibly reconfigured) period plus 2 hours, except where a legal hold or an
open Review_Request applies.

**Validates: Requirements 24.3, 24.4, 24.5, 24.6, 24.7, 24.8, 24.9, 24.10, 24.11, 24.13, 24.14**

### Property 129: Daily and lifetime per-member limits are hard boundaries, enforced even without the rate limiter

*For any* Member and any capped action kind (Posts, Comments, Pictures, Upvote changes, Reports,
stricter New_Account limits, or the 200 MB stored-picture cap), the (limit+1)th action within the
relevant day or lifetime is refused while the limit-th succeeds; this holds even when the
per-minute Redis-backed rate limiter is simulated as unreachable, because these caps are counted
from stored records.

**Validates: Requirements 25.1, 25.2, 25.3, 25.6**

### Property 130: A limit-exceeded response always names the specific limit and a correct retry time

*For any* request refused for exceeding a documented limit, the Problem_Message names that exact
limit and states a retry time consistent with the limit's window.

**Validates: Requirements 25.5**

### Property 131: Flood_Mode threshold is a hard boundary and forces holds for new accounts

*For any* hourly count of community-wide Posts and Comments, Flood_Mode turns on if and only if
more than 60 Posts or more than 300 Comments were sent in the past hour; while on, every Item
from a New_Account receives Hold regardless of content, and Flood_Mode appears on the
Internal_Health_Page.

**Validates: Requirements 25.7, 25.8, 25.9**

### Property 132: The daily outside-checking-service cap forces holds until UTC midnight

*For any* day on which the configured cap on outside checking-service calls is reached, every
new Item submitted after the cap and before the next 00:00 UTC receives Hold, the cap appears on
the Internal_Health_Page, and normal processing resumes after midnight.

**Validates: Requirements 25.10, 25.11**

### Property 133: Health-page community counters match the underlying data exactly

*For any* database state, the Internal_Health_Page's Checking-item count, oldest-Checking age,
overdue-queue count, Flood_Mode flag, and total stored-picture size each equal the corresponding
value computed directly from the stored data.

**Validates: Requirements 25.12**

### Property 134: A serialized feed page of 20 text-only posts stays within the 50 KB budget

*For any* 20 Published Posts, including ones using the maximum 2,000-character text and the
maximum 4 pictures, the serialized Feed page (excluding picture bytes) is at most 50 KB.

**Validates: Requirements 26.2**

### Property 135: The phone keeps only the most recent first page, bounded at 20 posts

*For any* sequence of first-page loads, the phone's kept copy equals the most recently loaded
page, truncated to at most 20 Posts.

**Validates: Requirements 26.3**

### Property 136: Client-side retry follows the documented backoff on failure

*For any* sequence of up to 2 injected request failures, the StoryForge_App's retry count and
growing wait between attempts match the documented policy.

**Validates: Requirements 26.6**

### Property 137: Exhausted retries or a 15-second timeout produce the documented failure UI

*For any* community request that fails to answer within 15 seconds, or that answers with a
server error after retries are exhausted, the Community_Screen shows a Problem_Message that the
Community is unavailable, the kept first page, and a Retry action.

**Validates: Requirements 26.7**

### Property 138: Every community request requires a verified sign-in token

*For any* community endpoint and any request missing a token or carrying an invalid or expired
one, the server refuses it with 401.

**Validates: Requirements 27.1**

### Property 139: The master visibility invariant — an Item reaches a user only when state, role, authorship, and Blocks allow it (property, explicit)

*For any* user, any Item, and any combination of the Item's Item_State, the user's role, whether
the user authored the Item, and the user's Blocks, the server includes the Item in a response to
that user if and only if that combination permits it: Checking, Held, Rejected, and Hidden items
are visible only to their author and to moderators; Removed items are visible only to moderators;
Published items by a Member the user has blocked are never visible to that user; and a Picture is
served to a user only when the owning Post is visible to that user.

**Validates: Requirements 16.3, 16.4, 27.2, 27.4, 27.5**

### Property 140: Control characters and direction-override characters are stripped from stored text

*For any* input string containing control characters other than line breaks, or Unicode
direction-override characters, the value stored for post text, comment text, Report details, or
a Community_Name has those characters removed while every other character is preserved.

**Validates: Requirements 27.6**

### Property 141: Community request logs never contain sensitive content

*For any* community request the server logs, the log line contains no post text, comment text,
Report details, Picture_Link, sign-in token, or email address.

**Validates: Requirements 27.7**

### Property 142: Exactly one Network_Record per upload-triggering action, reachable only by Operators

*For any* Post, Comment, or Picture upload, exactly one Network_Record is created for it, and it
is not reachable through any app-facing endpoint.

**Validates: Requirements 27.8**

### Property 143: The dedicated community queue isolates screening load from clip analysis

*For any* queue depth on the `community` Celery queue, including 500 queued screening tasks, the
start latency of a newly queued clip-analysis task on the `clips` queue is not delayed beyond its
baseline start time plus 5 seconds.

**Validates: Requirements 29.3**

## Error Handling

Community endpoints reuse the existing error envelope (`app/api/errors.py`):
`{"error": {"code", "message", "field_errors", "retryable"}, "request_id"}`. No new envelope is
introduced. The table below lists error paths specific to this feature; everything else (
malformed JSON, auth failures, generic 500s) is already handled by the installed exception
handlers.

| Condition | HTTP status | Code | Notes |
|---|---|---|---|
| Community_Mode is `off` | 200 (feed endpoints) with a `community_mode` field; writes 503 | `SERVICE_UNAVAILABLE` | App renders the closed notice (Req 1.6) rather than treating it as a hard error, matching how `SystemInfo` already exposes server state. |
| Older server, route not found | 404 (framework default) | `NOT_FOUND` | App distinguishes this from `off` by catching 404 specifically against `/community/*` (Req 1.7). |
| Not yet a Member, write attempted | 403 | `FORBIDDEN` | Detail names the missing join step. |
| Rules version stale | 403 | `FORBIDDEN` | Detail carries the current `rules_version` so the app can route straight to re-acceptance. |
| Name validation (charset, taken, reserved, contact-info, screened) | 422 | `VALIDATION_ERROR` | `field_errors` names the specific rule, per Property 7/9/10/11. |
| Name change inside 30-day cooldown | 409 | `CONFLICT` | Detail carries `next_allowed_at`. |
| Post/comment text length out of bounds | 422 | `VALIDATION_ERROR` | Counted with the shared grapheme-aware counter (Property 17), same function used by both length validation and the character-count endpoint the app calls to pre-validate. |
| Picture upload: wrong signature, over size/pixels, grant reused/expired/foreign | 403 / 413 / 409 | `FORBIDDEN` / `PAYLOAD_TOO_LARGE` / `CONFLICT` | Mirrors the existing `_USED` pattern in `app/api/v1/storage.py`. |
| Over a daily/lifetime/storage limit | 429 | `RATE_LIMITED` | `Retry-After` header set; message names the specific limit (Property 130), reusing `app.services.quota.enforce`'s shape extended with a storage-bytes variant. |
| Over the per-minute write-rate limit | 429 | `RATE_LIMITED` | Delegates to `app.api.ratelimit.per_user`, fails open on limiter outage exactly like every other endpoint. |
| Edit outside the 24h/status window | 409 | `CONFLICT` | "Editing has closed" message (Property 70). |
| Comment on a closed (500-comment) or Hidden/Removed post | 409 | `CONFLICT` | |
| Upvote by the author on their own post | 403 | `FORBIDDEN` | |
| Comment by a blocked member on the blocker's post | 403 | `FORBIDDEN` | |
| Report "something else illegal" with short details | 422 | `VALIDATION_ERROR` | Caught client-side first (Property 78); server re-validates. |
| 1,000-block or 500-comment or 1,000-review-request-per-decision boundary | 409 | `CONFLICT` | |
| Moderation action by a non-moderator | 403 | `FORBIDDEN` | Nothing is changed (Property 92); logged as a suspicious-access warning, not an audit entry (audit entries are only for actions that actually happened). |
| Suspended/banned member writes | 403 | `FORBIDDEN` | Message carries the end date for a Suspension. |
| Screening adapter unavailable/timeout | — (internal) | n/a | Never surfaced to the app as an error; the Item simply stays Checking or moves to Held per Property 44/46 — screening failures are an internal retry concern, not a user-facing error, matching `app.ai.retry`'s philosophy that provider flakiness costs seconds, not a failed request. |
| Storage grant verification failure (tampered token) | 403 | `FORBIDDEN` | Constant-time comparison, reusing `LocalFilesystemStorage.verify_token`. |
| Operator CLI misuse (e.g. restricted-record access without a reason) | CLI exit code, not HTTP | n/a | Out of the HTTP error surface entirely — Restricted_Records have no HTTP route. |

Any error path that is also a correctness property (e.g. Property 20's rejection of
out-of-bounds pictures, Property 26's rejection of non-JPEG uploads) is exercised by that
property test with the error path as one of its assertions, not duplicated as a separate example
test, to keep the suite from growing redundant low-value tests per the Testing Strategy's "avoid
too many unit tests" guidance.

## Testing Strategy

### Dual approach

- **Unit and integration tests** cover specific examples, UI flows, device benchmarks, SLA/load
  claims, and the test-suite-process requirements (30.9, 30.11) that the prework classified as
  not property-testable — see the "Testable: no" and "Testable: yes - example" rows throughout
  the prework.
- **Property-based tests** cover the 143 properties above, implemented with a property-based
  testing library (not hand-rolled randomisation):
  - **Backend (Python)**: add `hypothesis>=6,<7` to the `dev` extra in `backend/pyproject.toml`
    (not present today — no PBT library currently exists in this repo, confirmed by inspecting
    `pyproject.toml` and `gpu/requirements.txt`). Hypothesis integrates directly with pytest,
    matching the existing `tests/` layout and fixtures (`client`, `alice`, `bob`,
    `session_factory`, `storage_root`).
  - **Mobile (Dart)**: no property-testing package exists in `pubspec.yaml` either. Add
    `package:glados` or hand-roll a small seeded generator using `dart:math`'s `Random(seed)`
    with a fixed seed logged on failure for reproducibility, consistent with `flutter_test`'s
    existing `pumpApp`/`FakeApi` fixtures in `test/fakes.dart`. Given the mobile suite's current
    style (plain `flutter_test`, `mocktail`), the pragmatic default is the seeded-generator
    approach unless the team prefers adding a dependency; both satisfy "minimum 100 iterations."
  - Every property test runs **at least 100 iterations** and is tagged in a comment:
    `// Feature: community-board, Property N: <property title>` (Dart) or
    `# Feature: community-board, Property N: <property title>` (Python).
  - Properties whose "random input" is actually a small enumerable domain (e.g. Property 2's
    mode × config-completeness, Property 68's three category-transition cases) still run 100+
    iterations by sampling repeatedly over that domain plus randomised surrounding state (member
    status, timestamps), so the iteration-count rule stays meaningful rather than a formality.

### Test harnesses needed (new, beyond what exists)

- A `FakeTextScreener` / `FakeImageScreener` / `FakeHashMatcher` in
  `backend/tests/community/fakes.py`, each a trivial `Screener` implementation whose verdict is
  supplied per-call by the test — used by Properties 11, 38, 39, 40, 44, 46, 47, 114, 115, so
  screening-outcome properties never make a real network call and never need real CSAM-like
  material (Requirements 30.7, 30.8).
- A seeded Unicode text generator covering Devanagari, emoji (including ZWJ sequences), and
  combining marks, shared between Property 17 (phone/server character-count parity) and Property
  140 (control-character stripping) — written once in `backend/tests/community/text_gen.py` and
  mirrored in Dart as `mobile/test/community/text_gen.dart` so both sides draw from the same
  corpus of tricky strings (recorded literally, not regenerated independently, to avoid two
  generators silently drifting apart).
- A synthetic-image fixture generator (`backend/tests/community/image_gen.py`) producing small
  JPEG/PNG/WebP/GIF/HEIC fixtures with and without EXIF/GPS blocks and with varying orientation
  tags, for Properties 20, 22, 23, 24, 26, 27, 28, 29 — built with the `av` library already a
  backend dependency, or a minimal hand-written JPEG/EXIF writer if `av` cannot write EXIF;
  confirm during implementation and record the choice in `docs/ENGINEERING.md`.
- A fault-injection failure-mode generator (connection drop, 4xx, 5xx, timeout) reused across
  Properties 33, 44, 61, 136, matching the existing `ProviderError`/retry test style already used
  for `GeminiTranslator`.
- A frozen-clock / time-travel fixture (`freezegun` or manual monkeypatching of `_now`) for every
  elapsed-time property (6, 14, 45, 53, 70, 82 [time-independent but threshold-based], 101, 106,
  113, 118, 124, 128, 131, 132) — `freezegun` is not currently a dependency; add it to the `dev`
  extra alongside `hypothesis`.

### Unit and integration tests (representative, not exhaustive)

- Permission matrix: for every data-changing community endpoint, one test asserting a
  non-owner/non-moderator request is refused and storage is unchanged (Requirement 30.1) — these
  compose with Properties 76, 92, 103 rather than duplicating them; the unit test covers the
  enumerable endpoint list, the property covers the input-variation dimension.
  **Feature: community-board, Testing Strategy — Requirement 30.1**
- Limit boundary tests at the limit and one above, for ordinary Members, New_Accounts,
  Flood_Mode, and the checking cap (Requirement 30.3) — folded into Property 129/131/132's
  generators by explicitly including the boundary values among the generated cases (Hypothesis's
  `@example` decorator / Dart's explicit boundary cases alongside randomised ones).
- End-to-end moderation-flow tests (Requirement 30.4): Hold→Approve; Report→Hide→Remove→
  Review_Request→Restore; urgent-reason hide; 3-report hide; a Warning; a Suspension that ends on
  time; a Ban with "remove all"; a name reset; each Community_Mode; CSAM mark with the reporting
  task — these are integration tests exercising the full Celery+DB pipeline with
  `task_always_eager=True` (existing `conftest.py` pattern), one example per flow, not
  property-generated, since the value here is wiring correctness, not input variation.
- Deletion tests (Requirement 30.6): after Leave/account-deletion, search the test database and
  storage directory for any remaining row or file referencing the Member other than
  Restricted_Records, Audit_Log entries, and identity-stripped Reports — implemented as an
  assertion helper used by Property 123/124's test and reused directly for this requirement.
- CSAM hash-matching tests use only the matching service's own test hashes/images, never real
  material (Requirements 30.7, 30.8) — enforced by `FakeHashMatcher` always, and documented in
  `backend/tests/community/README.md` that no real CSAM-adjacent fixture may ever be added.
- Screening evaluation (Requirement 30.9): a separate, manually-triggered script
  (`scripts/evaluate_screening.py`) run against the Screening_Evaluation_Set, recording per-check
  per-language hit/false-positive rates in `docs/AI_EVALUATION.md` — not part of the pytest/CI
  run, since it calls real provider APIs and needs curated labelled data.
- Low-threshold auto-hold (Requirement 30.10): a unit test asserting that when the latest
  recorded evaluation is below 90% (pictures) or 80% (text, per language), New_Account items are
  forced to Hold — a direct configuration-driven unit test, not a property, since it is a single
  threshold-crossing fact about a stored evaluation record, already covered in spirit by the
  Property 46/131 "forced hold" family but kept explicit because its trigger (a stored evaluation
  score) is distinct from screening-availability or flood triggers.
- Device-level runs (Requirement 30.11): picture preparation, Feed scrolling, offline, and
  low-storage tests on a real Android phone and the Reference_Low_End_Phone, results recorded in
  `docs/ENGINEERING.md` — manual/CI-device-lab step, outside the pytest/flutter_test property
  suite.

### Regression coverage

Requirement 29.1/29.2/29.5 are satisfied by running the existing backend and mobile suites
unchanged (no existing test is modified to accommodate this feature) plus one new contract
snapshot test asserting the OpenAPI schema for every pre-existing route is byte-identical before
and after this feature merges.
