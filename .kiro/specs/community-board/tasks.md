# Implementation Plan: Community (community-board)

## Overview

The plan builds the Community bottom-up so the app keeps working after every task. The backend comes first: configuration and the off-by-default gate, models and migration, members and names, posts and pictures, screening, feed/comments/upvotes, reports and blocks, moderation and audit, activity, the legal workflow, then retention and account deletion. The mobile client follows: API client and caches, shell and router, feed, composer, post detail, reports and blocks, moderator mode, activity, and the private-versus-public labels. Documentation and launch checklist items come last.

Languages follow the design: Python (FastAPI, SQLAlchemy, Celery) in `storyforge-ai-studio/backend`, Dart (Flutter) in `storyforge-ai-studio/mobile`, Kotlin only if a native image test is needed, and a small Python service change in `storyforge-ai-studio/gpu`. Paths below are relative to `storyforge-ai-studio/` unless they start with `.kiro`, `scripts` or `docs`.

Backend property tests use Hypothesis, tagged `# Feature: community-board, Property N: ...`. Dart property tests use a seeded `Random` generator (design: Testing Strategy), tagged `// Feature: community-board, Property N: ...`. Each property test runs at least 100 iterations. Property numbers refer to the Correctness Properties section of `design.md`.

## Tasks

- [ ] 1. Backend foundation: configuration, rate limits and public system info
  - [ ] 1.1 Add dev dependencies and community configuration keys
    - Modify `backend/pyproject.toml`: add `hypothesis>=6,<7` and `freezegun>=1.5,<2` to the `dev` extra.
    - Modify `backend/app/config.py`: `community_text_screener`, `community_image_screener`, `community_hash_matcher`, `community_image_moderation_url`, `community_daily_check_cap`, and retention-period overrides (defaults from Requirement 24). Update `backend/.env.example`.
    - _Requirements: 24.14, 25.10, 8.15_
    - Commit on `feat/on-device-v2` (see Notes).

  - [ ] 1.2 Add community rate-limit entries and the `CommunityInfo` block in `SystemInfo`
    - Modify `backend/app/api/ratelimit.py`: add `community:join`, `community:name-change`, `community:block`, `community:posts-create`, `community:posts-edit`, `community:comments-create`, `community:upvotes`, `community:reports` entries (30 data-changing requests per minute per user overall, Requirement 25.4).
    - Modify `backend/app/api/v1/system.py`: add `community: CommunityInfo` (mode, limits, rules_page_url, grievance contact). The mode reports `off` until task 2.3 wires the database row.
    - Modify `mobile/lib/core/models.dart` is done later (task 13.1); the new field is optional so old apps ignore it.
    - _Requirements: 1.8, 25.4, 29.2_
    - Commit on `feat/on-device-v2`.

- [ ] 2. Data models, migration and the community-off gate
  - [ ] 2.1 Add the community ORM models
    - Modify `backend/app/db/models.py`: `Member`, `RulesAcceptance`, `Post`, `PostVersion`, `Picture`, `Comment`, `Upvote`, `Report`, `Block`, `ModerationAction`, `ActivityItem`, `ReviewRequest`, `RestrictedRecord`, `DepartedMemberRecord`, `CommunityConfig`, with the enums, composite keys, unique constraints (`uq_posts_author_draft`, report per reporter/target, review per decision) and indexes from the design's Data Models section.
    - _Requirements: 3.12, 7.9, 12.5, 15.5, 16.9, 19.4, 21.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.2 Create migration 0010
    - Create `backend/migrations/versions/0010_community.py` with `down_revision = "0009"`. Tables in foreign-key order, then insert the single `community_config` row with `mode = "off"`. The migration only adds tables.
    - Test: apply `upgrade` and `downgrade` on SQLite and on the Postgres test setup the repo already uses, and confirm existing tables are unchanged.
    - _Requirements: 1.8, 29.2_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.3 Add the community config service, mode gate and router skeleton
    - Create `backend/app/community/__init__.py`, `backend/app/community/config_service.py` (reads the singleton row with a 5-second cache) and the dependency `require_open_mode` (writes return 503 `SERVICE_UNAVAILABLE` when mode is `off` or `read_only`).
    - Create `backend/app/api/v1/community/__init__.py` with the router and public `GET /community/config` and `GET /community/rules` (en/hi, current version). Mount it in `backend/app/main.py`. Wire `SystemInfo.community` to the real row.
    - _Requirements: 1.5, 1.6, 1.7, 1.8, 1.9, 21.1_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.4 Write the community-off gate tests
    - Create `backend/tests/community/__init__.py`, `conftest.py` helpers and `backend/tests/community/test_gate.py`: new server starts `off`; writes refused in `off` and `read_only`; feed readable in `read_only`; the mode cannot be set to `open` or `read_only` without grievance contact and rules page address; a mode change applies within 1 minute (frozen clock).
    - _Requirements: 1.5, 1.6, 1.8, 1.9_
    - Commit on `feat/on-device-v2`.

  - [ ]* 2.5 Write property test for the mode gate
    - **Property 2: Community_Mode gates write actions and requires legal basics**
    - **Validates: Requirements 1.5, 1.8**
    - Commit on `feat/on-device-v2`.

- [ ] 3. Members, public names and rules acceptance
  - [ ] 3.1 Implement names and text helpers
    - Create `backend/app/community/names.py`: `name_key()` (NFKC, casefold, look-alike fold, strip spaces and punctuation), charset and length check, reserved-word and Reserved_Match check, contact-info detection (`@`, 7 or more digits, email and phone patterns), a grapheme-aware `count_chars()`, and `sanitize_text()` (strip control characters except line breaks and direction-override characters).
    - Create `backend/tests/community/text_gen.py` with the shared Unicode corpus (Devanagari, emoji with ZWJ, combining marks, literal tricky strings).
    - _Requirements: 3.2, 3.3, 3.4, 3.5, 4.4, 27.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 3.2 Implement permissions and the members API
    - Create `backend/app/community/permissions.py`: `require_member`, `require_moderator`, rules-version check, suspension and ban check, Team_Badge and public author serializer (Community_Name, Public_Member_Id, Team_Badge, join month only).
    - Create `backend/app/api/v1/community/members.py`: `POST /community/members` (rules version, language, age confirmation, name), `GET /community/members/me`, `PATCH /community/members/me/name` (30-day cooldown, 30-day hold of the old Name_Key, screened name, moderators may use Reserved_Matches), rules re-acceptance, the 3-month rules reminder fields. The screened-name check calls the screener added in task 5; until then it uses a stub that passes, replaced in task 5.4.
    - _Requirements: 2.1, 2.5, 2.6, 2.7, 2.8, 2.9, 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 3.8, 3.9, 3.10, 3.11, 3.12, 3.13, 3.14_
    - Commit on `feat/on-device-v2`.

  - [ ]* 3.3 Write property tests for names
    - Create `backend/tests/community/test_names_props.py`.
    - **Property 7: Community_Name acceptance matches the charset specification exactly**
    - **Property 8: Name_Key uniqueness is enforced across all registrations**
    - **Property 9: Reserved-match names are refused for ordinary members, accepted for moderators**
    - **Property 10: Contact-info patterns in a name are refused**
    - **Property 14: Name-change cooldown and succession**
    - **Validates: Requirements 3.2, 3.3, 3.4, 3.5, 3.7, 3.12, 3.13, 3.14**
    - Commit on `feat/on-device-v2`.

  - [ ] 3.4 Write members permission and privacy tests
    - Create `backend/tests/community/test_members.py`: a non-member's Post, Comment and Upvote are refused while reading, reporting and blocking work; stale rules version refused; age not confirmed creates no Member; no email address or account id in any member or author response; Team_Badge only for moderators; the reminder is added after 3 months.
    - _Requirements: 2.1, 2.5, 2.6, 2.7, 2.8, 2.9, 3.8, 3.10, 3.11, 30.1_
    - Commit on `feat/on-device-v2`.

  - [ ]* 3.5 Write property tests for joining and public identity
    - Create `backend/tests/community/test_members_props.py`.
    - **Property 3: Non-members may read and report without joining; writes require joining**
    - **Property 4: Joining records exactly the accepted facts**
    - **Property 5: Current-rules-version gate on writes**
    - **Property 6: Rules reminder is due after 90 days, once**
    - **Property 12: Team_Badge presence matches moderator role exactly**
    - **Property 13: No email address or account id reaches a non-moderator (invariant)**
    - **Validates: Requirements 2.1, 2.5, 2.6, 2.7, 2.8, 2.9, 3.8, 3.10, 3.11**
    - Commit on `feat/on-device-v2`.

- [ ] 4. Posts and pictures on the server
  - [ ] 4.1 Implement the server picture pipeline and storage prefix
    - Add `Pillow` to the `dependencies` in `backend/pyproject.toml` (no imaging library exists in the backend today; record the choice and licence in `docs/ENGINEERING.md` in task 20.1).
    - Create `backend/app/community/pictures.py`: JPEG signature check, 1 MB and 1,600 px caps, 10-second decode limit, decode and re-encode to a Feed_Picture (800 px, 200 KB) and Full_Picture (1,600 px, 1 MB) with no metadata, width and height recorded.
    - Modify `backend/app/api/v1/storage.py`: add the `community/` key prefix in `_owner_row_id` and the grant check against `Picture.status == "awaiting_upload"`, one-use, 1 MB limit.
    - Create `backend/tests/community/image_gen.py` (synthetic JPEG/PNG with and without EXIF, GPS and orientation tags).
    - _Requirements: 6.1, 6.2, 6.3, 6.4, 6.5, 6.6, 6.7, 6.8, 27.2_
    - Commit on `feat/on-device-v2`.

  - [ ] 4.2 Implement per-member limits, retry-safe counters and Network_Records
    - Create `backend/app/community/limits.py`: daily Post, Comment, Picture, Upvote-change and Report counts and the 200 MB stored-picture cap, all counted from stored records; stricter New_Account limits; a limit error that names the limit and the retry time; `record_network(db, user_id, action)` writing one `restricted_records` row of kind `network_record`.
    - _Requirements: 25.1, 25.2, 25.3, 25.5, 25.6, 27.8_
    - Commit on `feat/on-device-v2`.

  - [ ] 4.3 Implement the posts API
    - Create `backend/app/api/v1/community/posts.py`: `POST /community/posts` (text, category, picture count, client draft id for idempotence, picture upload grants), `POST /community/posts/{id}/submit`, `PATCH` (24-hour edit window, Suggestion_Status Open or absent, previous version kept, screening of the edit), `DELETE`, `GET /community/posts/{id}`. Counts text with `count_chars` (3 to 2,000), sanitizes text, refuses edits and deletes by non-owners. Screening is started in task 5; until then a submitted post stays `checking`.
    - _Requirements: 4.2, 4.3, 4.4, 7.9, 14.1, 14.2, 14.3, 14.4, 14.5, 14.6, 14.7, 14.9, 14.10, 14.11, 14.13, 24.2, 27.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 4.4 Write picture and posts permission tests
    - Create `backend/tests/community/test_pictures.py` and `test_posts.py`: server-refused non-JPEG, oversize, undecodable and slow-decode uploads; a one-use grant, a foreign grant and an expired grant; Feed_Picture and Full_Picture contain no EXIF or GPS even when the upload carried them (crafted upload); stored dimensions match the response; non-owner edit and delete refused with the post unchanged; idempotent post creation per draft id; edit window boundaries with a frozen clock.
    - _Requirements: 6.1, 6.2, 6.3, 6.4, 6.5, 6.6, 6.8, 7.9, 14.6, 14.13, 30.1_
    - Commit on `feat/on-device-v2`.

  - [ ]* 4.5 Write property tests for pictures, posts and limits
    - Create `backend/tests/community/test_posts_props.py`.
    - **Property 16: Post text length acceptance matches the counted-character bound**
    - **Property 25: A one-use upload grant admits exactly one successful upload, for its own owner only**
    - **Property 26: Non-JPEG or undecodable uploads are refused**
    - **Property 27: Oversized uploads are refused by dimension or byte size**
    - **Property 28: Accepted uploads yield exactly a Feed_Picture and a Full_Picture with correct dimensions**
    - **Property 29: Server-side re-encoding strips metadata even from a crafted upload**
    - **Property 35: At most one Post results from any sequence of sends, retries, and duplicate requests**
    - **Property 70: Edit availability is exactly the documented boolean condition**
    - **Property 73: Delete availability excludes only the Removed state**
    - **Property 76: Non-owners can never edit or delete another user's Item**
    - **Property 129: Daily and lifetime per-member limits are hard boundaries, enforced even without the rate limiter**
    - **Property 130: A limit-exceeded response always names the specific limit and a correct retry time**
    - **Property 140: Control characters and direction-override characters are stripped from stored text**
    - **Validates: Requirements 4.3, 6.1, 6.2, 6.3, 6.5, 6.6, 6.8, 7.9, 14.1, 14.6, 14.9, 14.13, 25.1, 25.2, 25.3, 25.5, 25.6, 27.6**
    - Commit on `feat/on-device-v2`.

- [ ] 5. Screening pipeline (fails closed)
  - [ ] 5.1 Implement screener adapters and registry
    - Create `backend/app/community/screening.py`: `TextScreener`, `ImageScreener`, `HashMatcher` protocols, `ScreeningVerdict` with reasons, registry (`get_text_screener()` and the others, reading the new config keys, empty means not configured), `DemoTextScreener`, a Gemini-backed `TextScreener` following the `GeminiTranslator` pattern in `app/ai/dub.py`, and test-result labelling for development checkers.
    - _Requirements: 8.2, 8.3, 8.4, 8.15, 8.17_
    - Commit on `feat/on-device-v2`.

  - [ ] 5.2 Implement rule-based checks, aggregation and the screening task
    - Create `backend/app/community/moderation.py` (Item_State transitions, deadline computation) and rule-based checks in `screening.py`: contact info, repeat text within 24 hours, New_Account web address. Aggregate to exactly one Pass, Hold or Reject with reasons; a missing adapter gives Hold.
    - Create `backend/app/workers/community_tasks.py` with `screen_item` (retries up to 3 times with growing waits, 30-second adapter timeout; Item stays Checking while retries remain). Modify `backend/app/workers/celery_app.py`: register the module and route it to a `community` queue.
    - _Requirements: 8.1, 8.5, 8.6, 8.7, 8.8, 8.9, 8.10, 8.11, 8.13, 8.15, 29.3_
    - Commit on `feat/on-device-v2`.

  - [ ] 5.3 Add the image moderation endpoint and the image and hash adapters
    - Create `gpu/moderate.py` (`/moderate` endpoint alongside `enhance.py`) and update `gpu/requirements.txt` with the classifier pin. The model and licence confirmation is a launch item in the Notes, so keep the model name in configuration and ship a stub classifier behind a flag.
    - Add `GpuImageScreener` and a `HashMatcher` interface with a `NullHashMatcher` and a fake used only in tests. A known-CSAM match short-circuits other checks and moves the picture to the Evidence_Store (a `restricted_records` row of kind `evidence_csam`) before any user can see it.
    - _Requirements: 8.3, 8.4, 20.3, 20.4_
    - Commit on `feat/on-device-v2`.

  - [ ] 5.4 Wire screening into submit, deadlines, Flood_Mode and the checking cap
    - Modify `posts.py` so submit enqueues `screen_item` once and replaces the name-check stub in `members.py` with the screener.
    - Modify `community_tasks.py`: `legal_deadline_sweep` (beat, every 5 minutes) forces Held for Items still Checking after 30 minutes; `flood_mode_sweep` (beat, every 5 minutes) sets Flood_Mode when more than 60 Posts or 300 Comments were sent in the past hour; Hold for every New_Account Item while Flood_Mode is on, while the daily call cap is reached (until 00:00 UTC), and while the latest recorded evaluation is below the 90% (pictures) or 80% (text) targets.
    - Modify `backend/app/api/health.py`: community problems (missing adapters, Flood_Mode, cap reached, overdue entries, Checking count and oldest age, stored picture size).
    - _Requirements: 8.1, 8.14, 8.16, 25.7, 25.8, 25.9, 25.10, 25.11, 25.12, 30.10_
    - Commit on `feat/on-device-v2`.

  - [ ] 5.5 Write screening tests (fail closed)
    - Create `backend/tests/community/fakes.py` (`FakeTextScreener`, `FakeImageScreener`, `FakeHashMatcher`, never real CSAM material) and `backend/tests/community/test_screening.py`: submit gives one task and state Checking; Pass, Hold and Reject produce the right state and author activity trigger; missing adapter holds and appears on the health page; 30-minute force-Hold with a frozen clock; retry and backoff with a flaky adapter; hash match goes to the Evidence_Store and rejects the post; Flood_Mode, cap and low-evaluation hold for New_Accounts; the daily cap resets at 00:00 UTC.
    - _Requirements: 8.1, 8.5, 8.6, 8.7, 8.8, 8.13, 8.14, 8.15, 8.16, 20.3, 20.4, 25.8, 25.10, 30.10_
    - Commit on `feat/on-device-v2`.

  - [ ]* 5.6 Write property tests for screening and limits
    - Create `backend/tests/community/test_screening_props.py`.
    - **Property 11: Screening-flagged names are refused**
    - **Property 37: Submitting an Item always starts screening exactly once**
    - **Property 38: A configured hash matcher runs before other picture checks**
    - **Property 39: Screening always yields exactly one verdict with reasons**
    - **Property 40: Screening verdict determines the Item's resulting state and side effects exactly**
    - **Property 41: New-account posts with a web address are always held**
    - **Property 42: Repeated text from the same member within 24 hours is rejected**
    - **Property 43: Contact information in an Item is rejected**
    - **Property 44: A flaky outside checking service is retried per the backoff policy, without losing the Item**
    - **Property 45: Unresolved screening after 30 minutes forces Held**
    - **Property 46: Missing adapters force Hold and surface as a health problem**
    - **Property 47: Test-checker results are labelled as test results**
    - **Property 114: A known-CSAM hash match routes the Picture to the Evidence_Store before any user can see it**
    - **Property 131: Flood_Mode threshold is a hard boundary and forces holds for new accounts**
    - **Property 132: The daily outside-checking-service cap forces holds until UTC midnight**
    - **Property 133: Health-page community counters match the underlying data exactly**
    - **Validates: Requirements 3.6, 8.1, 8.4, 8.5, 8.6, 8.7, 8.8, 8.9, 8.10, 8.11, 8.13, 8.14, 8.15, 8.16, 8.17, 20.3, 20.4, 25.7, 25.8, 25.9, 25.10, 25.11, 25.12**
    - Commit on `feat/on-device-v2`.

- [ ] 6. Feed, comments and upvotes
  - [ ] 6.1 Implement the visibility rule and the feed API
    - Modify `backend/app/community/permissions.py`: `visible_to(item, user, blocks)` implementing Item_State, role, authorship and Blocks.
    - Create `backend/app/api/v1/community/feed.py`: `GET /community/feed` with cursor paging (20 per page), Newest and Top orders, category and Suggestion_Status filters, My posts (own Items in every state with labels), a page body of at most 50 KB without pictures, Feed_Picture and Full_Picture links issued only through `visible_to`. Add the indexes the design lists if task 2.2 did not already.
    - _Requirements: 9.1, 9.2, 9.3, 9.4, 9.5, 9.6, 9.7, 9.8, 9.9, 26.2, 27.2, 27.3, 27.4, 27.5_
    - Commit on `feat/on-device-v2`.

  - [ ] 6.2 Implement the comments API
    - Create `backend/app/api/v1/community/comments.py`: `POST /community/posts/{id}/comments` (1 to 1,000 characters, no pictures, 500-comment cap, refused on Hidden or Removed posts and for members blocked by the post's author, screened), `DELETE /community/comments/{id}`, comment paging (50, oldest first) in the post detail.
    - _Requirements: 11.1, 11.2, 11.3, 11.5, 11.6, 14.8, 14.12, 16.5_
    - Commit on `feat/on-device-v2`.

  - [ ] 6.3 Implement the upvotes API
    - Create `backend/app/api/v1/community/upvotes.py`: `POST /community/posts/{id}/upvote` toggle, with the author refused, insert-or-ignore on the composite key and the denormalised count updated in the same transaction. Show the voter list only to moderators.
    - _Requirements: 12.1, 12.2, 12.3, 12.4, 12.5, 12.6, 12.7, 12.9, 12.10_
    - Commit on `feat/on-device-v2`.

  - [ ] 6.4 Write visibility and feed tests
    - Create `backend/tests/community/test_visibility.py` and `test_feed.py`: Checking, Held, Rejected and Hidden Items visible only to the author and moderators; Removed only to moderators; picture links refused once a Post stops being visible, including links issued earlier; every community endpoint returns 401 without a valid token; Newest and Top order; filters; paging with Posts published between pages; the 50 KB page size with maximum text and pictures.
    - _Requirements: 9.1, 9.2, 9.3, 9.5, 9.8, 9.9, 26.2, 27.1, 27.3, 27.4, 27.5, 30.1_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.5 Write property tests for visibility and the feed
    - Create `backend/tests/community/test_feed_props.py`.
    - **Property 49: Feed ordering matches the documented sort for both orders**
    - **Property 50: Feed filters return exactly the matching predicate, with the My-posts visibility exception**
    - **Property 52: Newest-order paging is complete and duplicate-free under concurrent publication**
    - **Property 99: Hidden or Removed posts, and CSAM-marked items, stop being served everywhere, including through earlier links**
    - **Property 134: A serialized feed page of 20 text-only posts stays within the 50 KB budget**
    - **Property 138: Every community request requires a verified sign-in token**
    - **Property 139: The master visibility invariant**
    - **Validates: Requirements 9.1, 9.2, 9.3, 9.4, 9.5, 9.8, 9.9, 17.14, 20.5, 26.2, 27.1, 27.2, 27.3, 27.4, 27.5**
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.6 Write property tests for comments and upvotes
    - Create `backend/tests/community/test_comments_upvotes_props.py`.
    - **Property 60: Comment text length acceptance matches the counted-character bound**
    - **Property 62: The 500-comment cap is a hard boundary**
    - **Property 63: Hidden or Removed posts refuse new Comments**
    - **Property 64: Upvote toggle, with an ownership exception**
    - **Property 65: Upvote count always equals the number of distinct upvoting members**
    - **Property 67: Voter identity is visible only to moderators**
    - **Property 75: Deleting a Comment removes it from every view**
    - **Validates: Requirements 11.2, 11.5, 11.6, 12.2, 12.3, 12.4, 12.5, 12.6, 12.7, 12.9, 14.12**
    - Commit on `feat/on-device-v2`.

- [ ] 7. Reports and blocks
  - [ ] 7.1 Implement the reports API
    - Create `backend/app/api/v1/community/reports.py`: `POST /community/reports` (nine reasons, details up to 500 characters, "Something else illegal" needs 10 characters, own targets refused, one report per reporter and target), queue entry with Deadline (2 hours urgent, 36 hours other), Urgent_Reason hides the target within 1 minute, 3 distinct non-New_Account reporters hide a Published Item, at most 3 hides per reporter per day, reporter identity shown to moderators only.
    - _Requirements: 15.1, 15.2, 15.3, 15.4, 15.5, 15.6, 15.7, 15.8, 15.9, 15.11_
    - Commit on `feat/on-device-v2`.

  - [ ] 7.2 Implement the blocks API
    - Create `backend/app/api/v1/community/blocks.py`: block and unblock, list, 1,000 cap, no self-block and no blocking of moderators, visible only to the blocker and moderators. Ensure the feed, post detail and activity queries exclude blocked members' Items (extends `visible_to` use).
    - _Requirements: 16.1, 16.3, 16.4, 16.5, 16.6, 16.7, 16.8, 16.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 7.3 Write block and report tests
    - Create `backend/tests/community/test_blocks.py` and `test_reports.py`: blocked members' Items absent from the blocker's feed, post detail and activity list; unblock restores them; blocked member cannot comment on the blocker's post; 1,000-block boundary; repeated report is one report; urgent hide and health listing; hide at exactly 3 distinct reporters and not at 2; the per-reporter daily hide cap.
    - _Requirements: 15.5, 15.6, 15.7, 15.8, 15.9, 16.3, 16.4, 16.5, 16.7, 16.9, 30.5_
    - Commit on `feat/on-device-v2`.

  - [ ]* 7.4 Write property tests for reports and blocks
    - Create `backend/tests/community/test_reports_blocks_props.py`.
    - **Property 77: Report availability excludes self**
    - **Property 78: "Something else illegal" requires a minimum description**
    - **Property 79: Accepted reports always get a correct deadline and confirmation**
    - **Property 80: Repeated reports on the same target count as one**
    - **Property 81: Urgent reports hide the target and surface on the health page until decided**
    - **Property 82: The 3-distinct-reporter threshold for hiding is a hard boundary**
    - **Property 83: A reporter's hiding power is capped at 3 per day**
    - **Property 85: Reporter identity is visible only to moderators**
    - **Property 86: Block availability excludes self and moderators**
    - **Property 87: Blocking and unblocking is a visibility round trip, enforced server-side**
    - **Property 88: A blocked member cannot comment on the blocker's posts**
    - **Property 89: Blocks are visible only to the blocker and moderators**
    - **Property 90: The 1,000-block cap is a hard boundary**
    - **Validates: Requirements 15.1, 15.3, 15.4, 15.5, 15.6, 15.7, 15.8, 15.9, 15.11, 16.1, 16.3, 16.4, 16.5, 16.7, 16.8, 16.9**
    - Commit on `feat/on-device-v2`.

- [ ] 8. Moderation tools, sanctions, suggestion status and audit trail
  - [ ] 8.1 Implement the audit writer and moderation state machine
    - Modify `backend/app/community/moderation.py`: the only writer of `moderation_actions` (append-only; no update or delete path), actor kinds moderator, operator and system, ids only and no content or email, and the transitions Approve, Hide, Remove, Restore, Change category with their side effects (rule recorded, author activity, closing open reports, republish on "No rule broken").
    - Add a CLI entry `backend/app/cli.py` command to grant and revoke the moderator role, logged as an Operator action.
    - _Requirements: 17.2, 17.7, 17.8, 17.9, 17.10, 17.11, 17.12, 17.13, 19.1, 19.2, 19.3, 19.4, 19.5, 19.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 8.2 Implement the moderation API
    - Create `backend/app/api/v1/community/moderation.py`: `GET /community/moderation/queue` (deadline order, time left, full entry detail, flagged pictures marked), item actions, report close with outcome, `GET /community/moderation/audit` (newest first), `POST /community/moderation/config` (mode, grievance contact, rules page, rules version; refuses `open` or `read_only` without the contact and address). Every route uses `require_moderator`. Members appear by Community_Name, Public_Member_Id and account age only.
    - _Requirements: 1.8, 1.9, 17.3, 17.4, 17.5, 17.6, 17.17, 19.1, 19.8_
    - Commit on `feat/on-device-v2`.

  - [ ] 8.3 Implement warnings, suspensions, bans and name reset
    - Extend `moderation.py` and the moderation API with `warn`, `suspend` (1, 7, 30 days), `ban` (removes the member's upvotes and keeps counts exact; optional "remove all posts and comments"), `lift`, and `reset-name` ("Member" plus the last 4 characters of the Public_Member_Id; new name required before the next write). Add `suspension_sweep` to `community_tasks.py` and the beat schedule so suspensions end without a moderator.
    - _Requirements: 18.1, 18.2, 18.3, 18.4, 18.5, 18.6, 18.7, 18.8, 18.9, 18.10, 18.11, 21.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 8.4 Implement suggestion status
    - Modify `moderation.py`, the moderation API and `feed.py`: moderators set Suggestion_Status and Team_Note (500 characters); new Suggestions start Open; Category changes to Suggestion set Open, away from Suggestion clear status and note; changes notify the author and each upvoter (via task 9).
    - _Requirements: 13.1, 13.2, 13.3, 13.4, 13.5, 13.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 8.5 Write moderation permission and sanction tests
    - Create `backend/tests/community/test_moderation.py`: every moderation route refused for a non-moderator and nothing changes; each action's state change and audit entry; closing reports with the decision; suspended and banned members cannot post, comment or upvote, and the message carries the end date; allowed actions stay available; a suspension ends on time (frozen clock); ban removes upvotes and keeps counts exact; "remove all" gate; name reset gate; Audit_Log has no update or delete path.
    - _Requirements: 13.2, 17.3, 17.7, 17.8, 17.9, 17.10, 17.12, 18.2, 18.3, 18.5, 18.6, 18.7, 18.8, 18.9, 18.11, 19.4, 30.1, 30.5_
    - Commit on `feat/on-device-v2`.

  - [ ]* 8.6 Write property tests for moderation and sanctions
    - Create `backend/tests/community/test_moderation_props.py`.
    - **Property 68: Suggestion_Status defaults and follows Category changes**
    - **Property 69: Setting a Suggestion_Status is reflected exactly and notifies the right members**
    - **Property 91: Moderation_Tools visibility matches moderator role exactly**
    - **Property 92: Non-moderator moderation requests are always refused and change nothing**
    - **Property 93: Moderation_Queue ordering matches ascending deadline with correct time-left**
    - **Property 96: Moderator actions transition an Item's state exactly as documented, with the matching side effects**
    - **Property 97: Deciding an Item closes every one of its open Reports with that decision**
    - **Property 98: Clearing a report-triggered hide republishes the Item**
    - **Property 102: Warning, suspension, and ban side effects are exactly as documented**
    - **Property 103: Suspended and banned members are refused every write, with the correct end-date message**
    - **Property 104: Banning removes the member's upvotes and preserves the count invariant**
    - **Property 105: "Remove all posts and comments" on a ban is a hard boolean gate**
    - **Property 106: A Suspension's end date passing lifts it automatically**
    - **Property 107: Suspended or banned members retain the documented allowed actions**
    - **Property 108: Name reset shows the fallback label and gates the next write**
    - **Validates: Requirements 13.1, 13.2, 13.3, 13.4, 13.5, 13.6, 17.1, 17.3, 17.4, 17.7, 17.8, 17.9, 17.10, 17.11, 17.12, 17.13, 18.1, 18.2, 18.3, 18.4, 18.5, 18.6, 18.7, 18.8, 18.9, 18.10, 18.11**
    - Commit on `feat/on-device-v2`.

  - [ ]* 8.7 Write property tests for the audit trail
    - Create `backend/tests/community/test_audit_props.py`.
    - **Property 109: Every moderation action and system/operator state change produces exactly one correctly attributed Audit_Log entry, in effect order**
    - **Property 110: Audit_Log entries never carry content or personal data**
    - **Property 111: Audit_Log is always returned newest-first**
    - **Validates: Requirements 19.1, 19.2, 19.3, 19.6, 19.7, 19.8**
    - Commit on `feat/on-device-v2`.

- [ ] 9. Activity items and unread badge count
  - [ ] 9.1 Implement the activity API and wire the triggers
    - Create `backend/app/api/v1/community/activity.py`: `GET /community/activity` (newest first, paged), `GET /community/activity/unread-count`, `POST /community/activity/mark-read`, and the `notify()` helper in `backend/app/community/moderation.py` or a new `activity.py` module under `app/community/`. Combine unread Comments on one Post into one Item by `combine_key`. Wire triggers into screening results other than Pass, comments, Suggestion_Status changes, moderation decisions, report confirmation and outcomes, review outcomes, rules reminders and new rules versions. Blocked members' Items never appear.
    - _Requirements: 8.8, 13.4, 14.5, 15.4, 15.10, 22.1, 22.2, 22.3, 22.4, 16.3_
    - Commit on `feat/on-device-v2`.

  - [ ]* 9.2 Write property tests for activity
    - Create `backend/tests/community/test_activity_props.py`.
    - **Property 84: Closing a Report always notifies the reporter with the exact outcome**
    - **Property 120: Comments on a Member's post combine into one unread Activity_Item per post**
    - **Property 121: Every documented trigger produces exactly one Activity_Item of the matching kind**
    - **Property 122: Activity_List ordering and unread marking, with read-on-open**
    - **Validates: Requirements 15.10, 22.1, 22.2, 22.3, 22.4**
    - Commit on `feat/on-device-v2`.

- [ ] 10. Legal workflow: CSAM, legal orders, grievances and review requests
  - [ ] 10.1 Implement illegal-content removal, legal orders and the CSAM flow
    - Modify `backend/app/community/moderation.py` and the moderation API: removal under a court or government order records the reference and date; removal as illegal content creates a Restricted_Record for 180 days (Item, pictures, Network_Records); `mark-csam` stops serving the Item and pictures within 1 minute, moves them with the author's Network_Records to the Evidence_Store with a Legal_Hold of at least 180 days, bans the author, hides the author's other Items, and opens a reporting task that stays open until a moderator records the report reference. Add the Legal_Hold set and lift actions. Evidence_Store content is never returned by any moderation route.
    - Add `backend/app/cli.py` command `community restricted-records` for Operator access, requiring a reason and writing an Operator Audit_Log entry.
    - _Requirements: 17.14, 19.3, 20.1, 20.2, 20.5, 20.6, 20.7, 20.8, 20.10, 24.11_
    - Commit on `feat/on-device-v2`.

  - [ ] 10.2 Implement deadline sweeps, health problems and the rules reminder
    - Modify `backend/app/workers/community_tasks.py` (`legal_deadline_sweep`): overdue queue entries, urgent open reports and CSAM reporting tasks open 24 hours listed as problems; Held Items past 30 days auto-Rejected with an author activity item; rules-reminder activity items 90 days after the last acceptance or reminder. Modify `backend/app/api/health.py` to list these problems.
    - _Requirements: 2.9, 15.7, 17.15, 17.16, 20.9, 25.12_
    - Commit on `feat/on-device-v2`.

  - [ ] 10.3 Implement review requests
    - Create `backend/app/api/v1/community/review_requests.py` and extend the moderation API: `POST /community/review-requests` (one per decision, 7-day Deadline, confirmation activity item, assigned to a different moderator when more than one exists) and `POST /community/moderation/review-requests/{id}/decide` (uphold or overturn, applies the outcome, notifies the member). Removal, suspension and ban notices carry a link to the rules page.
    - _Requirements: 21.7, 21.8, 21.9, 21.10, 21.11_
    - Commit on `feat/on-device-v2`.

  - [ ] 10.4 Write CSAM, legal and review-request tests
    - Create `backend/tests/community/test_legal.py` and `backend/tests/community/README.md` (states that no real CSAM-like fixture may be added): CSAM mark side effects, Evidence_Store never in moderation responses, reporting task closes only with a reference, task open 24 hours listed as a health problem; 180-day Restricted_Record on illegal-content removal; legal-order reference stored; Held 30-day auto-reject; review request one per decision, correct Deadline and different moderator, uphold and overturn.
    - _Requirements: 17.16, 20.1, 20.2, 20.5, 20.6, 20.7, 20.8, 20.9, 20.10, 21.8, 21.9, 21.10, 21.11, 30.4, 30.7, 30.8_
    - Commit on `feat/on-device-v2`.

  - [ ]* 10.5 Write property tests for the legal workflow
    - Create `backend/tests/community/test_legal_props.py`.
    - **Property 100: Overdue queue entries and open urgent reporting tasks surface on the health page**
    - **Property 101: An Item Held 30 days without a decision is auto-rejected**
    - **Property 112: A legal-order removal records its reference and date exactly**
    - **Property 113: Illegal-content removal preserves a 180-day Restricted_Record outside normal visibility**
    - **Property 115: Marking an Item as CSAM produces the full documented set of side effects**
    - **Property 116: Evidence_Store content never appears through Moderation_Tools**
    - **Property 117: Every removal, suspension, and ban notice links to the Community_Rules_Page**
    - **Property 118: Review_Requests always get a correct deadline, confirmation, one-per-decision guarantee, and a different moderator**
    - **Property 119: Deciding a Review_Request applies the chosen outcome and notifies the Member**
    - **Validates: Requirements 17.15, 17.16, 20.1, 20.2, 20.6, 20.7, 20.8, 20.9, 20.10, 21.7, 21.8, 21.9, 21.10, 21.11**
    - Commit on `feat/on-device-v2`.

- [ ] 11. Retention, purge and account deletion
  - [ ] 11.1 Implement retention and the purge task
    - Create `backend/app/community/retention.py`: configurable lifetimes (defaults from Requirement 24), purge queries for deleted Items (24 hours), Removed (180 days), Rejected (30 days unless a Review_Request is open), orphan pictures (24 hours), Network_Records, closed reports and review requests, Audit_Log (1 year), Activity_Items (90 days), Departed_Member_Records, released Evidence_Store content (24 hours after a lifted hold); Legal_Hold and open reports respected; file erasure through the storage factory; per-kind counts logged. Add `community_purge` (beat, hourly) to `community_tasks.py` and `celery_app.py`.
    - _Requirements: 24.1, 24.2, 24.3, 24.4, 24.5, 24.6, 24.7, 24.8, 24.9, 24.10, 24.11, 24.12, 24.13, 24.14_
    - Commit on `feat/on-device-v2`.

  - [ ] 11.2 Implement member data deletion, leave and account deletion
    - Add `delete_member_data(db, storage, user_id)` to `retention.py`: Items hidden from every view first, then Posts, Comments, Pictures, Upvotes, Blocks, Activity_Items and Community_Name deleted; other users' Comments on the member's Posts deleted with the Posts; the member's identity removed from Reports they filed; Items with an open Report or Legal_Hold kept as Restricted_Records (at most 180 days without a hold); a Departed_Member_Record and a 180-day name hold; the purge finishes an interrupted deletion within 24 hours.
    - Add `POST /community/members/me/leave` in `members.py`. Modify `backend/app/api/v1/account.py` to call `delete_member_data` before the existing deletion steps, with the existing steps, checks and messages unchanged.
    - _Requirements: 23.1, 23.2, 23.3, 23.4, 23.5, 23.6, 23.7, 23.8, 23.9, 23.10, 29.4_
    - Commit on `feat/on-device-v2`.

  - [ ] 11.3 Write deletion and retention tests
    - Create `backend/tests/community/test_deletion.py` and `test_retention.py`: after Leave and after account deletion, search the database and storage directory for anything left for the member other than Restricted_Records, Audit_Log entries and identity-stripped Reports; comments by others on the member's Posts are gone; the `users` row survives a Leave; held Item with an open Report survives as a Restricted_Record; an interrupted deletion (fault injection) leaves nothing visible and the purge completes it; each retention period with a frozen clock including Legal_Hold exceptions and configuration overrides; the existing account deletion tests still pass.
    - _Requirements: 23.2, 23.3, 23.5, 23.6, 23.7, 23.8, 23.9, 23.10, 24.2, 24.3, 24.4, 24.5, 24.13, 29.4, 30.6_
    - Commit on `feat/on-device-v2`.

  - [ ]* 11.4 Write property tests for deletion and retention
    - Create `backend/tests/community/test_retention_props.py`.
    - **Property 74: Deleting a Post removes it, its Pictures, and its Comments from every view and storage**
    - **Property 123: Leaving or deleting the account removes all of a Member's community data except the documented exceptions**
    - **Property 124: An Item under an open Report or legal hold at deletion time survives as a Restricted_Record with the correct expiry**
    - **Property 125: Deletion creates a Departed_Member_Record and holds the released name for 180 days**
    - **Property 126: An interrupted deletion never leaves data visible, and the purge finishes it**
    - **Property 128: The purge leaves no record or file older than its retention period plus 2 hours, honouring legal holds and configuration**
    - **Property 142: Exactly one Network_Record per upload-triggering action, reachable only by Operators**
    - **Validates: Requirements 14.11, 23.2, 23.3, 23.5, 23.6, 23.7, 23.8, 23.9, 23.10, 24.3, 24.4, 24.5, 24.6, 24.7, 24.8, 24.9, 24.10, 24.11, 24.13, 24.14, 27.8**
    - Commit on `feat/on-device-v2`.

  - [ ]* 11.5 Write end-to-end moderation flow tests
    - Create `backend/tests/community/test_flows.py` with `task_always_eager=True`: Hold then Approve; Report, Hide, Remove, Review_Request and Restore; hide by an Urgent_Reason; hide by 3 reports; a Warning; a Suspension that ends on time; a Ban with removal of all Items; a name reset; each Community_Mode; marking CSAM with the reporting task. Include `test_log_hygiene.py` for **Property 141: Community request logs never contain sensitive content**.
    - **Validates: Requirements 27.7, 30.4**
    - Commit on `feat/on-device-v2`.

  - [ ]* 11.6 Write regression and isolation tests
    - Create `backend/tests/community/test_regression.py`: an OpenAPI snapshot test that every pre-existing route's schema is unchanged; **Property 143: The dedicated community queue isolates screening load from clip analysis** (500 queued screening tasks do not delay a clip analysis start beyond its baseline plus 5 seconds, using the Celery routing configuration).
    - **Validates: Requirements 29.1, 29.2, 29.3, 29.5**
    - Commit on `feat/on-device-v2`.

- [ ] 12. Checkpoint - backend complete
  - Run in `backend`: `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `ruff format --check .`, `ruff check .`.
  - Confirm every pre-existing backend test still passes unchanged.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

- [ ] 13. Mobile foundation: models, API client, caches and shared text helpers
  - [ ] 13.1 Add community models, API client and providers
    - Create `mobile/lib/features/community/community_models.dart` (`Post`, `Comment`, `Member`, `ActivityItem`, `Draft`, with `fromJson` and `toJson`) and `mobile/lib/features/community/community_api.dart` (`CommunityApi` on Dio with `AuthRetryInterceptor`, mirroring `EnhanceApi`; feed, post CRUD, picture upload with progress and cancel, comments, upvotes, reports, blocks, activity, join and name, moderation). Retry at most 2 times with growing waits and a 15-second timeout.
    - Modify `mobile/lib/core/models.dart` (parse `SystemInfo.community`) and `mobile/lib/core/providers.dart` (`communityApiProvider`, `communityConfigProvider`, `unreadActivityProvider`).
    - Add `communityApi` calls to the fake in `mobile/test/fakes.dart`.
    - _Requirements: 1.7, 26.6, 26.7, 22.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 13.2 Add the feed cache, draft store and cache clearing
    - Create `mobile/lib/features/community/community_repository.dart`: first-page cache (at most 20 Posts, reload when older than 10 minutes), the single Draft (shared_preferences, with its Upload_Pictures in app-private storage), unread-count polling (foreground, Community screen open, every 5 minutes, no errors outside the Community screen).
    - Modify `mobile/lib/core/db/app_database.dart`: add the feed-cache table at `schemaVersion = 5` with `if (from < 5) createTable`. The reference-style-edit migration to version 4 must already exist (see Notes).
    - Modify `mobile/lib/core/device_storage.dart` and the sign-out and account-deletion paths to delete the Draft, the kept feed page and the picture cache. Exclude these from phone backups in `mobile/android/app/src/main/AndroidManifest.xml` or the backup rules file.
    - _Requirements: 7.1, 7.2, 9.11, 22.6, 22.7, 23.12, 26.3, 27.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 13.3 Add shared text helpers
    - Create `mobile/lib/features/community/text_rules.dart` (grapheme-aware character count matching the server, tappable-link span finder for `http://` and `https://` only, unread-badge text) and `mobile/test/community/text_gen.dart` (the same literal corpus as the backend).
    - _Requirements: 1.3, 4.4, 4.5, 4.6_
    - Commit on `feat/on-device-v2`.

  - [ ]* 13.4 Write property tests for client helpers and caches
    - Create `mobile/test/community/text_rules_props_test.dart`, `community_repository_test.dart`.
    - **Property 1: Unread-count badge formatting**
    - **Property 17: Phone and server agree on character counts**
    - **Property 18: Only http/https-prefixed substrings become tappable links**
    - **Property 53: A stale first page is reloaded, a fresh one is not**
    - **Property 127: Sign-out and account deletion clear all three phone-side caches**
    - **Property 135: The phone keeps only the most recent first page, bounded at 20 posts**
    - **Property 136: Client-side retry follows the documented backoff on failure**
    - **Property 137: Exhausted retries or a 15-second timeout produce the documented failure UI**
    - **Validates: Requirements 1.3, 4.4, 4.6, 9.11, 23.12, 26.3, 26.6, 26.7**
    - Commit on `feat/on-device-v2`.

- [ ] 14. Mobile: Community tab, feed, join flow and rules
  - [ ] 14.1 Add the Community destination, routes and mode notices
    - Modify `mobile/lib/app/shell.dart`: fourth `NavigationDestination` between Exports and Settings with the unread badge, keeping the other destinations, their order and their saved state. Modify `mobile/lib/app/router.dart`: `/community` branch plus `/community/post/:id`, `/community/compose`, `/community/activity`, `/community/moderation`.
    - Create `mobile/lib/features/community/community_screen.dart`: Read_Only notice (feed shown, write actions hidden), Off notice, "no community on this server" notice for a 404, offline notice with the kept page and its load time, "unavailable right now" with Retry, and the menu (rules, activity, blocked members, Community_Name, Leave, moderation for moderators, link to the rules page).
    - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 21.7, 26.4, 26.5, 26.7, 26.8_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.2 Build the feed tab and picture cache
    - Create `mobile/lib/features/community/feed_tab.dart`: Newest and Top, filters All/Suggestions/Questions/Showcase/General/My posts, Suggestion_Status filter, rows with author, Letter_Avatar, Team_Badge, Category, age, first 300 characters with More, pictures, Upvote and comment counts, status and "Edited"; load 20 more within 5 Posts of the end; pull to refresh; placeholder rows; empty-filter message with New post; item-state labels for My posts.
    - Create `mobile/lib/features/community/picture_cache.dart`: Feed_Pictures only in the feed, aspect-ratio placeholders, retry placeholder, 100 MB LRU and 7-day expiry, keyed by picture id (a renewed link does not re-download), removal of cached text and pictures for deleted, Hidden or Removed Posts, included in the "Temporary files" figure.
    - _Requirements: 9.1, 9.2, 9.3, 9.4, 9.5, 9.6, 9.7, 9.9, 9.10, 9.12, 9.13, 9.14, 10.1, 10.3, 10.4, 10.5, 10.6, 10.7, 10.8, 10.9, 26.1, 26.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.3 Build the join flow, name screen and rules screen
    - Create `mobile/lib/features/community/join_flow_screen.dart` (rules in English or Hindi, screening notice, age confirmation, empty name field), `member_name_screen.dart` (change name with the cooldown date), `community_rules_screen.dart` (text from `/community/rules`, link to the public rules page), and the re-accept prompt for a new rules version. Show the join steps when a non-member taps New post, Comment or Upvote.
    - _Requirements: 2.2, 2.3, 2.4, 2.6, 2.7, 3.1, 3.13, 21.7_
    - Commit on `feat/on-device-v2`.

  - [ ]* 14.4 Write widget tests for the Community tab
    - Create `mobile/test/community/community_screen_test.dart`, `feed_tab_test.dart`, `join_flow_test.dart` with the fake API: each mode notice, existing destinations unchanged, filters and orders, join steps appear for a non-member, name field starts empty, age refusal keeps the feed readable, offline and unavailable states.
    - _Requirements: 1.1, 1.3, 1.4, 1.5, 1.6, 1.7, 2.2, 2.6, 3.1, 9.13, 26.4, 26.7_
    - Commit on `feat/on-device-v2`.

  - [ ]* 14.5 Write property tests for feed rendering and the picture cache
    - Create `mobile/test/community/feed_props_test.dart`, `picture_cache_props_test.dart`.
    - **Property 51: Feed row rendering includes every documented field, correctly sourced**
    - **Property 54: Picture placeholder aspect ratio matches the picture's dimensions**
    - **Property 55: Picture cache stays within bounds under LRU eviction and 7-day expiry**
    - **Property 56: A cached picture is never re-downloaded merely because its link was renewed**
    - **Property 57: Deletion/hide/remove notifications clear the phone's cached copy**
    - **Property 58: Clearing temporary files empties the picture cache**
    - **Validates: Requirements 9.6, 10.3, 10.5, 10.6, 10.7, 10.9**
    - Commit on `feat/on-device-v2`.

- [ ] 15. Mobile: composer, picture preparation and sending
  - [ ] 15.1 Implement the Image_Preparer
    - Create `mobile/lib/features/community/image_preparer.dart`: wraps the existing `media_engine.importPhoto` (upright JPEG, EXIF and GPS stripped by re-encode), checks the caps (JPEG, PNG, WebP, GIF, HEIC and HEIF; 50 MB; 200 megapixels), produces at most 1,600 px and 1 MB, uses the first frame of animated pictures, refuses with a limit-naming message when the phone has less than 20 MB free. Pick pictures through the system photo picker without storage permissions.
    - If `importPhoto` does not already downscale to 1,600 px or compress to 1 MB, add the option in `mobile/packages/media_engine` (Pigeon, Dart and Kotlin) without changing its existing behaviour.
    - _Requirements: 5.2, 5.3, 5.4, 5.6, 5.7, 5.8, 5.9, 5.10, 5.12, 5.13_
    - Commit on `feat/on-device-v2`.

  - [ ] 15.2 Build the composer screen and send flow
    - Create `mobile/lib/features/community/composer_screen.dart`: Category required before Post is enabled; 3 to 2,000 characters with a counter under 200 left; up to 4 pictures with thumbnails and Remove, "first frame only" note for animated pictures, over-limit messages; the public-visibility note with a link to Report a problem; overall progress percentage and picture count, Cancel within 2 seconds, Retry that uploads only missing pictures, same client draft id on every retry; Draft kept through close and restart; Discard with confirmation; offline state; "Edit and send again" for Rejected Posts within 24 hours; editing within the 24-hour window. Send only text, Category and pictures.
    - _Requirements: 4.1, 4.2, 4.3, 4.8, 5.1, 5.4, 5.5, 5.11, 5.14, 7.1, 7.3, 7.4, 7.5, 7.6, 7.7, 7.8, 7.10, 7.11, 7.12, 7.13, 14.2, 28.1_
    - Commit on `feat/on-device-v2`.

  - [ ] 15.3 Write the EXIF, orientation and composer tests
    - Create `mobile/test/community/image_preparer_test.dart` and `composer_test.dart` with the fake engine: every cap refused with the limit shown and the Draft unchanged; more than 4 pictures capped at 4; the prepared file passes through `importPhoto` and no tag survives; send failure keeps the Draft and offers Retry; Retry uploads only the missing pictures; cancel keeps the Draft; one Post per Draft id.
    - Add a Kotlin unit test under `mobile/packages/media_engine/android/src/test/kotlin/...` (if none exists) that feeds a JPEG fixture with EXIF GPS and orientation to the `importPhoto` path and asserts no EXIF or GPS tag and an upright result within 3% mean difference.
    - _Requirements: 5.4, 5.5, 5.8, 5.9, 7.7, 7.8, 7.9, 30.2_
    - Commit on `feat/on-device-v2`.

  - [ ]* 15.4 Write property tests for the composer
    - Create `mobile/test/community/composer_props_test.dart`.
    - **Property 15: Post action enabled only once a Category is chosen**
    - **Property 19: Composer submissions carry only the allowed fields**
    - **Property 20: Image acceptance matches the format/size/pixel specification exactly**
    - **Property 21: Attaching more pictures than remain caps at 4**
    - **Property 22: Upload_Picture carries no metadata or GPS tag**
    - **Property 23: Upload_Picture is upright within tolerance**
    - **Property 24: Animated pictures reduce to their first frame**
    - **Property 30: A non-empty Composer always has a persisted, reloadable Draft**
    - **Property 31: At most one Draft exists at any time**
    - **Property 32: Discarding a Draft removes it and every one of its pictures from the phone**
    - **Property 33: Send failure always preserves the Draft and offers Retry**
    - **Property 34: Retry re-uploads exactly the pictures the server has not received**
    - **Property 36: Recovering a Rejected post opens a Draft with the rejected content**
    - **Validates: Requirements 4.2, 4.8, 5.3, 5.4, 5.5, 5.8, 5.9, 5.10, 7.1, 7.2, 7.4, 7.7, 7.8, 7.13**
    - Commit on `feat/on-device-v2`.

- [ ] 16. Mobile: post detail, reports, blocks and activity
  - [ ] 16.1 Build the post screen
    - Create `mobile/lib/features/community/post_screen.dart`: whole text, links that show the full address and open the browser only after confirmation, all pictures with full-screen Full_Picture viewer (pinch zoom, swiping), Comments 50 at a time oldest first with the "Checking" label on the member's own, comment send with kept text and Retry, closed-for-comments message, optimistic Upvote with rollback and a Problem_Message, Suggestion_Status and Team_Note, Edit (when allowed) and Delete with the confirmation about Comments, delete own Comment.
    - _Requirements: 4.5, 4.6, 4.7, 9.14, 10.2, 11.1, 11.3, 11.4, 11.5, 12.1, 12.8, 13.3, 14.1, 14.9, 14.10_
    - Commit on `feat/on-device-v2`.

  - [ ] 16.2 Build reports, blocks and the name sheet
    - Create `mobile/lib/features/community/report_sheet.dart` (nine reasons, details up to 500 characters, "Something else illegal" needs 10 characters, not offered on own Items), `member_sheet.dart` (name sheet with Report and Block, hidden for own and moderators), `blocked_members_screen.dart` (list and Unblock). On Block, remove the member's Items from screens and the cache at once; after a Report, offer to Block.
    - _Requirements: 15.1, 15.2, 15.3, 15.12, 16.1, 16.2, 16.6, 16.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 16.3 Build the activity list and badge refresh
    - Create `mobile/lib/features/community/activity_list_screen.dart`: newest first, unread marked, marked read on open, tapping opens the Post, decision or rules; Review_Request action on warnings, suspensions, bans and removals; badge refresh via `unreadActivityProvider`.
    - _Requirements: 1.3, 21.8, 22.3, 22.4, 22.5, 22.6, 22.7, 22.8_
    - Commit on `feat/on-device-v2`.

  - [ ]* 16.4 Write widget and property tests for post detail, reports and activity
    - Create `mobile/test/community/post_screen_test.dart`, `report_sheet_test.dart`, `activity_list_test.dart`, `post_props_test.dart`.
    - **Property 59: Comment list rendering, ordering, and paging**
    - **Property 61: Comment send failure preserves the text and offers Retry**
    - **Property 66: Optimistic Upvote UI rolls back exactly on refusal**
    - **Property 77: Report availability excludes self**
    - **Property 78: "Something else illegal" requires a minimum description**
    - **Property 86: Block availability excludes self and moderators**
    - **Validates: Requirements 11.1, 11.4, 12.8, 15.1, 15.3, 16.1**
    - Commit on `feat/on-device-v2`.

- [ ] 17. Mobile: moderator mode
  - [ ] 17.1 Build the moderation screens
    - Create `mobile/lib/features/community/moderation_queue_screen.dart` and `moderation_item_screen.dart`, shown only when `members/me.is_moderator` is true: queue in deadline order with time left; entry detail (item with all pictures and earlier versions, author name, Public_Member_Id, account age, earlier actions, report reasons with counts, screening reasons); flagged and urgently reported pictures blurred until tapped; Approve, Hide, Remove (rule and legal-order reference), Restore, Change category, Suggestion_Status with Team_Note, Warn, Suspend (1, 7, 30 days), Ban (with "Remove all posts and comments"), lift, reset name, close report with outcome, decide Review_Request, mark as CSAM and record the report reference, set Legal_Hold, audit view newest first, and Community_Mode and legal contact settings.
    - _Requirements: 1.9, 13.2, 13.3, 17.1, 17.4, 17.5, 17.6, 17.7, 17.8, 17.9, 17.10, 17.11, 17.12, 17.17, 18.1, 18.2, 18.3, 18.6, 18.11, 19.8, 20.1, 20.8, 21.10, 21.11_
    - Commit on `feat/on-device-v2`.

  - [ ]* 17.2 Write widget and property tests for moderator mode
    - Create `mobile/test/community/moderation_screens_test.dart`: tools absent for non-moderators, queue order and time left, blurred pictures stay blurred until tapped, no email shown.
    - **Property 94: Moderation_Queue entry rendering includes every documented field**
    - **Property 95: Flagged or urgently-reported pictures start blurred**
    - **Validates: Requirements 17.1, 17.4, 17.5, 17.6, 17.17**
    - Commit on `feat/on-device-v2`.

- [ ] 18. Mobile: private-versus-public labels, settings and leave flow
  - [ ] 18.1 Label Report a problem as private
    - Modify the existing Report a problem screen under `mobile/lib/features/settings/` (locate the feedback screen): state that only the StoryForge team reads the report, with a link to the Community for ideas others can see and upvote. Behaviour stays as today (private, optional scrubbed log, 5 an hour, kept 180 days).
    - _Requirements: 28.2, 28.3_
    - Commit on `feat/on-device-v2`.

  - [ ] 18.2 Include the picture cache in Settings temporary files
    - Modify `mobile/lib/features/settings/settings_screen.dart`: the "Temporary files" figure includes the community picture cache and "Clear temporary files" clears it.
    - _Requirements: 10.8, 10.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 18.3 Add Leave the community and the account-deletion wording
    - Modify `community_screen.dart` (Leave the community with confirmation) and the existing "Delete my account" confirmation in Settings: state that the member's Posts, Comments and Pictures are deleted, that Comments on the member's Posts go with them, and that legal records are kept for 180 days. Add a widget test in `mobile/test/community/leave_test.dart` that Leave clears the Draft, kept page and picture cache.
    - _Requirements: 23.1, 23.11, 23.12_
    - Commit on `feat/on-device-v2`.

- [ ] 19. Checkpoint - full app
  - Mobile in `mobile`: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --set-exit-if-changed lib test`, `D:\flutter\bin\flutter.bat analyze`.
  - Backend in `backend`: `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `ruff format --check .`, `ruff check .`.
  - Build: `D:\flutter\bin\flutter.bat build apk --debug --dart-define=SF_API_BASE_URL=http://127.0.0.1:8000` in `mobile`.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

- [ ] 20. Documentation and evaluation script
  - [ ] 20.1 Update project documentation
    - Create `docs/COMMUNITY.md` (routes, config keys, limits, retention periods, moderation, CSAM reporting and 3-hour order procedures, whether the purge is its own beat task, migration 0010). Update `API_CONTRACT.md`, `backend/.env.example`, `docs/ENGINEERING.md` (Pillow choice and licence, device test results placeholder), `SECURITY_PRIVACY.md`, and `ARCHITECTURE.md` if it lists backend modules.
    - Add the launch items from the Notes to `docs/RELEASE_CHECKLIST.md`: legal review of the Community_Rules, privacy policy update, Play Data safety answers, content rating questionnaire.
    - _Requirements: 29.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 20.2 Add the screening evaluation script and record
    - Create `scripts/evaluate_screening.py` (manually run, not part of CI): runs the configured screeners on a labelled Screening_Evaluation_Set directory and writes per-check, per-language harmful-found and harmless-held shares, date, services and versions into `docs/AI_EVALUATION.md`. Add a unit test in `backend/tests/community/test_evaluation_gate.py` (using a fake record) that a latest result below 90% (pictures) or 80% (text) forces Hold for New_Account Items.
    - _Requirements: 30.9, 30.10_
    - Commit on `feat/on-device-v2`.

- [ ] 21. Final checkpoint - everything green
  - Mobile: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --set-exit-if-changed lib test`, `D:\flutter\bin\flutter.bat analyze`.
  - Backend: `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `ruff format --check .`, `ruff check .`.
  - Build: `D:\flutter\bin\flutter.bat build apk --debug --dart-define=SF_API_BASE_URL=http://127.0.0.1:8000`.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster MVP. Parent tasks are never optional. The community-off gate tests (2.4), member permission and privacy tests (3.4), picture and EXIF tests (4.4, 15.3), screening fail-closed tests (5.5), visibility tests (6.4), block tests (7.3), moderation permission tests (8.5), CSAM and legal tests (10.4) and deletion tests (11.3) are required.
- Commit rule: stay on branch `feat/on-device-v2`, stage only the files the task touched, and commit with author and committer "Mradul Tripathi" <mradul1900@gmail.com>. In PowerShell set `$env:GIT_AUTHOR_NAME='Mradul Tripathi'; $env:GIT_AUTHOR_EMAIL='mradul1900@gmail.com'; $env:GIT_COMMITTER_NAME='Mradul Tripathi'; $env:GIT_COMMITTER_EMAIL='mradul1900@gmail.com'` before `git commit`. Do not change git config.
- Tasks that run in the same wave of the dependency graph must stage their own files separately to avoid mixed commits.
- Migration coordination: the reference-style-edit spec claims Alembic revision 0009 (LinePriorityJob) and Drift schema version 4 (saved styles). This spec uses migration 0010 (`down_revision = "0009"`) and Drift schema version 5. The reference-style-edit migration must land first. If that spec has not been built when this one is implemented, renumber this spec's migration to the next free revision and its Drift version to the next free version, and update the `down_revision`, `schemaVersion` and `if (from < N)` lines in tasks 2.2 and 13.2.
- Both specs edit `backend/app/workers/celery_app.py`, `backend/app/api/health.py`, `backend/app/db/models.py` and `API_CONTRACT.md`. Merge carefully and keep each spec's additions separate.
- Launch blockers that need the owner (not coding tasks, tracked in `docs/RELEASE_CHECKLIST.md` by task 20.1):
  - A lawyer confirms the legal timelines table and the Community_Rules text (English and Hindi), and the privacy policy update, Play Data safety answers and content rating questionnaire are done.
  - A named Grievance_Officer is staffed to watch the grievance contact at all hours (the 3-hour order deadline), and the Community_Rules_Page is published at a public address.
  - Access to a known-CSAM hash-matching service is arranged, and the CSAM reporting procedure to cybercrime.gov.in or the police is agreed.
  - The image classifier model and its licence are confirmed and pinned in `gpu/requirements.txt` (task 5.3 ships a stub behind a flag until then).
  - The Screening_Evaluation_Set (at least 100 texts each in English, Hindi and Hinglish, and at least 300 lawful pictures) is labelled by people, and the evaluation in task 20.2 meets the 90% and 80% targets before Community_Mode is set to `open`.
  - Device runs of picture preparation, feed scrolling, offline and low-storage tests on a real Android phone and on the Reference_Low_End_Phone are recorded in `docs/ENGINEERING.md` (Requirement 30.11).
- Property numbers refer to the Correctness Properties section of `design.md`.

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2"] },
    { "id": 1, "tasks": ["2.1"] },
    { "id": 2, "tasks": ["2.2"] },
    { "id": 3, "tasks": ["2.3"] },
    { "id": 4, "tasks": ["2.4", "3.1"] },
    { "id": 5, "tasks": ["2.5"] },
    { "id": 6, "tasks": ["3.2"] },
    { "id": 7, "tasks": ["3.3", "3.4", "3.5"] },
    { "id": 8, "tasks": ["4.1"] },
    { "id": 9, "tasks": ["4.2"] },
    { "id": 10, "tasks": ["4.3"] },
    { "id": 11, "tasks": ["4.4", "4.5"] },
    { "id": 12, "tasks": ["5.1"] },
    { "id": 13, "tasks": ["5.2"] },
    { "id": 14, "tasks": ["5.3"] },
    { "id": 15, "tasks": ["5.4"] },
    { "id": 16, "tasks": ["5.5", "5.6"] },
    { "id": 17, "tasks": ["6.1"] },
    { "id": 18, "tasks": ["6.2"] },
    { "id": 19, "tasks": ["6.3"] },
    { "id": 20, "tasks": ["6.4", "6.5", "6.6"] },
    { "id": 21, "tasks": ["7.1"] },
    { "id": 22, "tasks": ["7.2"] },
    { "id": 23, "tasks": ["7.3", "7.4"] },
    { "id": 24, "tasks": ["8.1"] },
    { "id": 25, "tasks": ["8.2"] },
    { "id": 26, "tasks": ["8.3"] },
    { "id": 27, "tasks": ["8.4"] },
    { "id": 28, "tasks": ["8.5", "8.6", "8.7"] },
    { "id": 29, "tasks": ["9.1"] },
    { "id": 30, "tasks": ["9.2"] },
    { "id": 31, "tasks": ["10.1"] },
    { "id": 32, "tasks": ["10.2"] },
    { "id": 33, "tasks": ["10.3"] },
    { "id": 34, "tasks": ["10.4", "10.5"] },
    { "id": 35, "tasks": ["11.1"] },
    { "id": 36, "tasks": ["11.2"] },
    { "id": 37, "tasks": ["11.3", "11.4", "11.5", "11.6"] },
    { "id": 38, "tasks": ["12"] },
    { "id": 39, "tasks": ["13.1", "13.3"] },
    { "id": 40, "tasks": ["13.2"] },
    { "id": 41, "tasks": ["13.4"] },
    { "id": 42, "tasks": ["14.1"] },
    { "id": 43, "tasks": ["14.2"] },
    { "id": 44, "tasks": ["14.3"] },
    { "id": 45, "tasks": ["14.4", "14.5"] },
    { "id": 46, "tasks": ["15.1"] },
    { "id": 47, "tasks": ["15.2"] },
    { "id": 48, "tasks": ["15.3", "15.4"] },
    { "id": 49, "tasks": ["16.1"] },
    { "id": 50, "tasks": ["16.2"] },
    { "id": 51, "tasks": ["16.3"] },
    { "id": 52, "tasks": ["16.4"] },
    { "id": 53, "tasks": ["17.1"] },
    { "id": 54, "tasks": ["17.2"] },
    { "id": 55, "tasks": ["18.1", "18.2", "18.3"] },
    { "id": 56, "tasks": ["19"] },
    { "id": 57, "tasks": ["20.1", "20.2"] },
    { "id": 58, "tasks": ["21"] }
  ]
}
```
