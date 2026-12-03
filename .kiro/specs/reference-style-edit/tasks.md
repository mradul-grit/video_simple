# Implementation Plan: Match a Reference (reference-style-edit)

## Overview

The plan builds the feature bottom-up so the app keeps working after every task. Data models and JSON codecs come first. Native reference analysis follows, one dimension at a time. Then the Dart mapping from StyleProfile to EditSettings, the out-of-order segment change in the render plan, the backend Line_Priorities endpoint, apply/remove/undo and saved styles, the UI, and finally device accuracy tests and docs.

Languages follow the design: Dart (Flutter, `storyforge-ai-studio/mobile`), Kotlin (`mobile/packages/media_engine/android`), Python (`storyforge-ai-studio/backend`). Paths below are relative to `storyforge-ai-studio/` unless they start with `.kiro` or `scripts`. Dart property tests use the hand-rolled `forAll` helper in `mobile/test/style/prop.dart` (design: Testing Strategy), tagged `// Feature: reference-style-edit, Property N: ...`.

## Tasks

- [ ] 1. Data models and JSON round trips
  - [ ] 1.1 Create StyleProfile model and JSON codec
    - Create `mobile/lib/features/style/style_profile.dart`: `StyleProfile`, the nine per-dimension records, `DimensionStatus` (matched, partlyMatched(reason), notMeasured(reason)), `NotMatchedItem`, `AppliedStyle`, `LengthTrim`, `StructurePlan`, `ParseError`.
    - Printer writes keys in fixed order with `schema_version: 1`. Parser names the field on out-of-range values, maps missing or older-version fields to `notMeasured`, and returns `NEWER_APP_REQUIRED` for a newer schema.
    - Implement `==`/`hashCode` with the same stringify-map approach `EditSettings` uses.
    - Profile holds numbers and categories only.
    - _Requirements: 3.5, 20.6, 20.7, 20.8, 20.9, 20.10_
    - Commit on `feat/on-device-v2` (see Notes).

  - [ ]* 1.2 Add property-test helper and StyleProfile codec tests
    - Create `mobile/test/style/prop.dart` (`forAll` with seed, 100+ iterations, halving shrink) and `mobile/test/style/style_profile_codec_test.dart`.
    - **Property 17: StyleProfile JSON round-trips through the printer and parser**
    - Example tests: field-naming `ParseError`, older schema, newer schema.
    - **Validates: Requirements 20.11, 20.8, 20.9, 20.10**
    - Commit on `feat/on-device-v2`.

  - [ ] 1.3 Extend EditSettings with the new fields
    - Modify `mobile/lib/features/edit/edit_settings.dart`: `subtitleWordsPerChunk` (3), `subtitleUppercase` (false), `subtitleTextColor/HighlightColor/BoxColor` (null), `punchInStrength` (1.12), `musicDuckDepthDb` (18), `colourAdjustStrength` (0), `appliedStyle` (null). Extend `fromJson`, `toJson`, `copyWith`, equality.
    - Defaults must reproduce today's behaviour when keys are missing from saved JSON.
    - _Requirements: 14.8, 20.2, 20.12_
    - Commit on `feat/on-device-v2`.

  - [ ]* 1.4 Write EditSettings codec tests
    - Create `mobile/test/style/edit_settings_codec_test.dart`.
    - **Property 18: EditSettings JSON round-trips including every new field**
    - Example test: a fixture JSON without any new field loads with the old-behaviour defaults.
    - **Validates: Requirements 20.12, 20.2**
    - Commit on `feat/on-device-v2`.

- [ ] 2. Native reference analysis (Pigeon + Kotlin)
  - [ ] 2.1 Add the Pigeon API and plugin wiring
    - Modify `mobile/packages/media_engine/pigeon/messages.dart`: `StyleMeasurement` class and `analyzeReference(String uri, String taskId)` (`@async`). Regenerate with the documented `dart run pigeon` command (updates generated Dart and `Messages.g.kt`).
    - Modify `MediaEnginePlugin.kt` to call `ReferenceAnalyzer.run` with the existing `TaskRegistry` cancellation. Create `ReferenceAnalyzer.kt` returning a measurement with probe-only fields (duration, shape class) and throwing `REF_UNREADABLE` / `REF_NO_VIDEO_TRACK`.
    - Add `analyzeReference` to the fake engine in `mobile/test/fakes.dart`.
    - _Requirements: 1.8, 2.1, 2.2, 11.1, 11.2, 19.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.2 Implement ShotDetector (shots, framing, not-matched shot features)
    - Create `ShotDetector.kt`: sample about every 0.2 s via `getScaledFrameAtTime` at 320 px, histogram distance for Shot_Boundaries, shot count and average shot length, Fill/Fit classification, split-screen and camera-move detection, transition counts.
    - Fill `ReferenceAnalyzer.kt` with these results and `notMatchedKinds` entries. Recycle bitmaps after each sample.
    - _Requirements: 4.1, 5.3, 13.1, 13.5, 13.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.3 Measure faces, punch-in rate/strength and face centre
    - Reuse `FaceFinder.kt` in `ReferenceAnalyzer.kt` across sampled frames (capped). Compute Punch_In_Rate, Punch_In_Strength (median larger/smaller face height), median face centre. Set `noFaceFound` when none is found.
    - _Requirements: 5.1, 5.2, 5.4, 2.8_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.4 Measure audio: kept pauses, music presence, level and ducking
    - Extend the audio pipeline (`AudioExtractor.kt` or a new `AudioStyleMeter.kt`): RMS envelope, median Kept_Pause (0.05 to 2 s), music presence and level relative to speech in dB, Ducked vs Steady and ducking depth, sound-effect hits at Shot_Boundaries.
    - Set `noAudioTrack` / `noSpeechFound` and null fields accordingly.
    - _Requirements: 4.2, 9.1, 9.2, 9.3, 2.6, 2.7, 13.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.5 Detect on-screen text: subtitles and headline
    - Create `TextRegionDetector.kt` (ML Kit Text Recognition v2, Latin and Devanagari). Classify subtitle-like vs headline-like text; measure style category, words per chunk, text/highlight/box colours from glyph pixels, centre, text height fraction, Uppercase (80% of Latin letters), script, headline duration and later key-point text. Other scripts set `subtitleScript = other`.
    - Detect animated or moving text for the not-matched list. Discard recognised text after measurement and never log it.
    - _Requirements: 6.1, 6.2, 6.3, 6.4, 6.5, 6.6, 6.7, 6.8, 7.1, 7.2, 7.3, 13.2, 13.3, 3.4, 3.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.6 Measure pictures and Look_Measures
    - In `ReferenceAnalyzer.kt` (using the shared frame stream): Picture_Rate per minute, median picture time on screen, full vs card layout, moving non-speaker footage for the not-matched list; brightness, contrast, saturation and warmth over Speaker_Shots, with HDR frames tone-mapped to SDR.
    - _Requirements: 8.1, 8.2, 8.3, 10.1, 2.10, 13.4_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.7 Add cancellation, cleanup and resource guards
    - In `ReferenceAnalyzer.kt`: cooperative cancel checked between samples (stop within 2 s); `finally` deletes all temp files; temp use at most 50 MB; catch `OutOfMemoryError` and throw `REF_OUT_OF_MEMORY`; progress callbacks at least once per second with stage names; strip the reference URI and name from any log output.
    - _Requirements: 3.6, 3.9, 18.1, 18.2, 19.2, 19.3, 19.6_
    - Commit on `feat/on-device-v2`.

  - [ ]* 2.8 Write Kotlin unit tests for the measurers
    - Add tests under `mobile/packages/media_engine/android/src/test/kotlin/...` for ShotDetector histogram logic, Kept_Pause median and Uppercase classification using generated frames and PCM arrays.
    - _Requirements: 4.1, 4.2, 6.6_
    - Commit on `feat/on-device-v2`.

- [ ] 3. Dart analyzer and engine extensions for the new settings
  - [ ] 3.1 Implement StyleAnalyzer (measurement to StyleProfile)
    - Create `mobile/lib/features/style/style_analyzer.dart`: call `analyzeReference`, build `StyleProfile.fromMeasurement` with named threshold constants, Dimension_Status and Plain_Language_Line reasons, Not_Matched_Items with reasons, shape class, and the all-Not_Measured problem result (leave project unchanged). Map native error codes to a sealed `ReferenceCheckResult`.
    - Ensure no log or report path includes the reference URI or name.
    - _Requirements: 2.1, 2.2, 2.6, 2.7, 2.8, 2.11, 3.5, 3.9, 4.7, 5.10, 5.11, 13.1, 13.2, 13.3, 13.4, 13.5, 13.6, 13.7, 13.8, 13.9, 18.3_
    - Commit on `feat/on-device-v2`.

  - [ ]* 3.2 Write StyleAnalyzer unit tests
    - Create `mobile/test/style/style_analyzer_test.dart` with the fake engine: every Not_Measured branch, Partly_Matched reasons, error-code mapping, fixed ordering of Not_Matched_Items.
    - _Requirements: 2.6, 2.7, 2.8, 2.11, 13.8, 13.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 3.3 Make the render plan and native engine honour the new settings
    - Modify `mobile/lib/features/editor/render_plan.dart` and `subtitle_chunks` code: words per chunk (original and dubbed), Uppercase for Latin letters only, text/highlight/box colours, punch-in strength, music ducking depth, colour adjustment (warmth/contrast/saturation). Emit new JSON keys only when they differ from defaults.
    - Modify `Plan.kt` and `PlanComposition.kt` to parse and apply the colour adjustment, ducking depth and punch-in values.
    - _Requirements: 5.6, 6.11, 6.12, 6.13, 6.15, 6.16, 9.5, 9.6, 10.2, 14.8, 20.1_
    - Commit on `feat/on-device-v2`.

  - [ ]* 3.4 Write no-style regression test for the render plan
    - Create `mobile/test/style/plan_regression_test.dart`.
    - **Property 16: A project without an applied style builds the same render plan as before this feature**
    - **Validates: Requirements 20.1, 20.5**
    - Commit on `feat/on-device-v2`.

- [ ] 4. Out-of-order segments for the hook move
  - [ ] 4.1 Add leadSegmentIds reordering to buildRenderPlan
    - Modify `render_plan.dart`: optional `leadSegmentIds`; after the normal kept-range list is built, move the matching segment run to the front and recompute `outStart`. Verify `timeOf`, `mapRange`, subtitles, captions, images and music ducking map correctly; fix any place that assumes clip order. Verify `Plan.kt`/`PlanComposition.kt` walk segments in list order and add a Kotlin test if a gap is found.
    - _Requirements: 12.1, 12.2, 12.3, 22.4_
    - Commit on `feat/on-device-v2`.

  - [ ]* 4.2 Write reordering tests
    - Create `mobile/test/style/render_plan_reorder_test.dart`.
    - **Property 9: Reordering segments for the hook never changes total duration**
    - Example test: hook moved with subtitle, caption, image and ducking overlays; output times shift with the line.
    - **Validates: Requirements 12.2, 12.3**
    - Commit on `feat/on-device-v2`.

- [ ] 5. Checkpoint - mobile foundations
  - Run in `mobile`: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --set-exit-if-changed lib test`, `D:\flutter\bin\flutter.bat analyze`.
  - Build: `D:\flutter\bin\flutter.bat build apk --debug --dart-define=SF_API_BASE_URL=http://127.0.0.1:8000`.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

- [ ] 6. Style applier (pure Dart mapping)
  - [ ] 6.1 Implement applier core: Pacing, Zoom_And_Framing, Format
    - Create `mobile/lib/features/style/style_applier.dart` with per-dimension pure functions `EditSettings -> EditSettings`: nearest Pace (ties go tighter), `punchInStrength` clamp 1.05 to 1.40, auto-zoom off without punch-ins, Fill/Fit, face-centre target, Video-format Partly_Matched, Format mapping and the "which switches shorten the edit" note. Not_Measured dimensions return input unchanged.
    - _Requirements: 4.3, 5.5, 5.6, 5.7, 5.8, 5.9, 5.10, 5.11, 11.3, 11.4, 11.5, 11.6, 11.7, 11.8, 14.1, 14.6_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.2 Write property tests for Pacing and punch-in clamp
    - Create `mobile/test/style/style_applier_test.dart`.
    - **Property 1: Pacing maps to the nearest Pace**
    - **Property 3: Punch-in strength is always clamped to 1.05-1.40**
    - Unit tests for the Format mapping table (5 shapes by preset state).
    - **Validates: Requirements 4.3, 5.6, 11.3, 11.4**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.3 Add Subtitle_Look, Headline and Pictures mapping
    - Extend `style_applier.dart`: subtitle on/off, category, words per chunk clamp 1 to 6, colours, Uppercase, position (x 0.2 to 0.8, y 0.1 to 0.95) and scale (0.6 to 1.8), Partly_Matched when clamped; Hook_Caption duration clamp 1.5 to 6 s, off without headline, key-point captions, missing Hook_Caption reason; picture count nearest to rate times minutes, moment selection that maximises the minimum gap, layout, on-screen time clamps (2.5 to 3.5 full, 3 to 5 card), off at zero rate, shortfall reason.
    - _Requirements: 6.9, 6.10, 6.11, 6.12, 6.13, 6.14, 6.16, 6.17, 7.4, 7.5, 7.6, 7.7, 8.4, 8.5, 8.6, 8.7, 8.8, 8.9_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.4 Write property tests for subtitle, headline and picture mapping
    - Extend `mobile/test/style/style_applier_test.dart`.
    - **Property 4: Subtitle words-per-chunk is always clamped to 1-6**
    - **Property 5: Subtitle position and scale are always clamped**
    - **Property 6: Headline duration is always clamped to 1.5-6 seconds**
    - **Property 8: Picture spacing maximizes the minimum gap**
    - **Validates: Requirements 6.11, 6.14, 6.16, 7.4, 8.4, 8.5**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.5 Add Music and Colour_Look mapping
    - Extend `style_applier.dart`: music on/off, volume so level relative to speech is within 4 dB, ducking depth clamp 3 to 30 dB (0 for Steady), "choose a track" Partly_Matched; per-clip light preset, strength and brightness ±0.15, contrast ±25%, saturation ±30%, warmth ±0.10, never moving a measure away from the reference, Partly_Matched when tolerance is not reached.
    - _Requirements: 9.4, 9.5, 9.6, 9.7, 9.8, 10.2, 10.3, 10.4, 10.5_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.6 Write property test for colour adjustment
    - Extend `mobile/test/style/style_applier_test.dart`.
    - **Property 7: Colour adjustments are always within bounds and never move away from the reference**
    - Unit tests for music mapping cases.
    - **Validates: Requirements 10.3, 10.4, 9.4, 9.5**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.7 Implement StructurePlanner
    - Create `mobile/lib/features/style/structure_planner.dart`: Framing_Changes (`zoom.step` items) at Word_Boundaries at least 0.8 s from other Shot_Boundaries until average shot length is at most 1.2 times the reference; Hook_Line move via `leadSegmentIds`; switch on retake/off-topic cuts when over 1.15 times the reference length; `cut.trim` items for whole Transcript_Lines by ascending priority, excluding the hook, stopping at 60% of kept speech; Partly_Matched reasons for length, missing hook, missing priorities.
    - Modify `mobile/lib/features/edit/suggestions.dart` so `cut.trim` and `zoom.step` fold into the existing cuts category and per-item switches.
    - _Requirements: 4.4, 4.5, 4.6, 12.1, 12.2, 12.4, 12.5, 12.6, 12.7, 12.8, 12.9, 12.10, 12.11, 12.12, 12.13, 12.14_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.8 Write property tests for structure planning
    - Create `mobile/test/style/structure_planner_test.dart`.
    - **Property 2: Added framing changes never shrink the duration**
    - **Property 10: Length trims only remove whole transcript lines, never the hook, and stop at the 60% cap**
    - **Validates: Requirements 4.4, 4.5, 4.6, 12.5, 12.6, 12.7, 12.8**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.9 Compose applyStyle and removeStyle
    - Extend `style_applier.dart`: `applyStyle(profile, old, onDimensions)` storing `AppliedStyle` with the `preStyleSettings` snapshot; replace an earlier style starting from its snapshot; keep user overrides; `removeStyle` as a field-wise 3-way merge; per-dimension off/on restores from the snapshot or re-derives from the profile.
    - _Requirements: 14.1, 14.5, 14.6, 15.5, 15.6, 16.2, 16.3, 16.4, 16.5, 16.6, 16.7_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.10 Write property tests for apply/remove semantics
    - Extend `mobile/test/style/style_applier_test.dart`.
    - **Property 11: Applying a style preserves every override the user set before applying**
    - **Property 12: A Not_Measured dimension never changes settings**
    - **Property 13: Apply then remove with no change in between restores the original settings exactly**
    - **Property 14: Applying the same style profile twice is the same as applying it once**
    - **Property 15: Switching a dimension off then on again restores that dimension's settings**
    - **Validates: Requirements 14.5, 14.6, 16.5, 16.6, 16.7**
    - Commit on `feat/on-device-v2`.

- [ ] 7. Backend Line_Priorities
  - [ ] 7.1 Add config, model, migration and spend cap
    - Modify `backend/app/config.py` (`max_active_line_priorities`, `max_line_priorities_per_day`, `ai_daily_spend_cap_usd`, `gemini_cost_per_call_usd`) and `backend/.env.example`. Add `LinePriorityJob` to `backend/app/db/models.py`. Create `backend/migrations/versions/0009_line_priority_jobs.py`. Create `backend/app/services/spend.py::check_daily_cap` raising 429 `AI_DAILY_CAP` and call it from `project_ai.py` too.
    - _Requirements: 19.9, 19.11, 19.12_
    - Commit on `feat/on-device-v2`.

  - [ ] 7.2 Add rank_lines and validate_priorities to the editorial brain
    - Modify `backend/app/ai/edit_brain.py`: `rank_lines` for Gemini, Ollama and mock providers, short schema, `validate_priorities` requiring exactly one priority per existing line number (missing lines default to 0.5, unusable output raises `AI_INVALID_OUTPUT`).
    - _Requirements: 19.13, 19.14_
    - Commit on `feat/on-device-v2`.

  - [ ] 7.3 Add the Celery task and API endpoints
    - Modify `backend/app/workers/clip_tasks.py` (`run_line_priorities`) and `celery_app.py` (route to the clips queue). Create `backend/app/api/v1/line_priorities.py` with `POST /line-priorities-jobs` and `GET /line-priorities-jobs/{id}`, separate quota bucket via `enforce`, `check_daily_cap`, retryable flag in errors. Register the router.
    - Update `API_CONTRACT.md` for the new endpoints.
    - _Requirements: 19.9, 19.10, 19.11, 19.12, 19.13, 19.14, 19.15_
    - Commit on `feat/on-device-v2`.

  - [ ]* 7.4 Write backend tests
    - Create `backend/tests/test_line_priorities.py` (provider success/failure, quota bucket, retryable flag, exactly-one-priority validator with generated line sets) and `backend/tests/test_spend.py` (under, at, over cap; UTC day boundary).
    - _Requirements: 19.11, 19.12, 19.13, 19.14_
    - Commit on `feat/on-device-v2`.

- [ ] 8. Checkpoint - mobile logic and backend
  - Mobile in `mobile`: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --set-exit-if-changed lib test`, `D:\flutter\bin\flutter.bat analyze`.
  - Backend in `backend`: `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `ruff format --check .`, `ruff check .`.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

- [ ] 9. App integration: API client, storage, controllers
  - [ ] 9.1 Implement the Line_Priorities client
    - Create `mobile/lib/features/style/line_priorities_api.dart` (mirrors `clip_jobs_api.dart`): POST, poll, cache per set of clip analyses so it is requested at most once; map `AI_DAILY_CAP` and retryable errors to Structure reasons and a "Try again" flag.
    - _Requirements: 19.10, 19.12, 19.14, 19.15, 12.13, 18.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 9.2 Implement saved styles and the Drift table
    - Create `mobile/lib/features/style/saved_styles.dart` (`SavedStylesStore`: save with name 1 to 40 chars, list newest first, rename, delete, 50 cap). Modify `mobile/lib/core/db/app_database.dart` (`SavedStyles` table, `schemaVersion = 4`, `if (from < 4) createTable`) and regenerate Drift code. Modify `mobile/lib/core/device_storage.dart` so `removeAllProjects()` deletes saved styles.
    - _Requirements: 17.1, 17.2, 17.3, 17.4, 17.5, 17.6, 17.7, 19.8_
    - Commit on `feat/on-device-v2`.

  - [ ] 9.3 Wire the applied style into the edit controller
    - Modify `mobile/lib/features/edit/edit_controller.dart`: `_plan` reads `appliedStyle.structure` to pass `leadSegmentIds` and synthesize `cut.trim`/`zoom.step` items; re-apply the style when new analysis, AI results or priorities arrive without a new undo step; restore the same state after reopening a project; single undo step for Apply, dimension toggles and Remove.
    - _Requirements: 14.2, 14.3, 14.7, 14.9, 14.10, 14.11, 16.1, 16.2_
    - Commit on `feat/on-device-v2`.

  - [ ] 9.4 Implement StyleController
    - Create `mobile/lib/features/style/style_controller.dart` (Notifier family by projectId): single in-flight analysis, queue behind a running export, keep running when the user leaves the screen, "stopped, try again" after app restart, cancel, retry, apply, save, remove, replace, waiting-for-analysis and waiting-for-connection states.
    - _Requirements: 14.3, 14.11, 15.3, 15.7, 16.1, 16.4, 18.2, 18.3, 18.4, 18.6, 18.7, 18.8, 18.9, 18.10, 18.11_
    - Commit on `feat/on-device-v2`.

  - [ ]* 9.5 Write controller integration tests
    - Create `mobile/test/style/style_summary_integration_test.dart` (ProviderContainer pattern from `test/enhance_test.dart`): one undo step for Apply, new suggestions re-applied without an undo step, switch defaults, dimension on/off undo steps, Remove, replace, single-flight, export queueing.
    - _Requirements: 14.3, 14.9, 15.3, 15.5, 15.6, 16.1, 16.2, 16.3, 16.4, 18.10, 18.11_
    - Commit on `feat/on-device-v2`.

  - [ ]* 9.6 Write saved-style and match-or-explain tests
    - Create `mobile/test/style/saved_styles_test.dart` (save/list/rename/delete, 50 cap, deletion on `removeAllProjects`) and `mobile/test/style/match_or_explain_test.dart`.
    - **Property 19: Every switched-on dimension matches within tolerance or is explained**
    - **Property 20: Styled duration equals the Automatic_Edit duration minus only the switched-on trims**
    - **Validates: Requirements 17.1, 17.6, 17.7, 22.1, 22.3**
    - Commit on `feat/on-device-v2`.

- [ ] 10. UI
  - [ ] 10.1 Build the reference picker flow
    - Create `mobile/lib/features/style/reference_picker_flow.dart`: length/rights note, saved styles list, `file_picker` (video), probe-based length checks (5 to 180 s), free-storage check (100 MB), Rights_Confirmation, progress with stage and percentage, Cancel, Try again, all Problem_Messages from the design's error table.
    - _Requirements: 1.2, 1.3, 1.4, 1.5, 2.1, 2.2, 2.3, 2.4, 2.5, 2.11, 3.1, 3.2, 17.3, 18.1, 18.2, 18.3, 18.4, 19.4_
    - Commit on `feat/on-device-v2`.

  - [ ] 10.2 Build the Style_Summary sheet
    - Create `mobile/lib/features/style/style_summary_sheet.dart`: one Plain_Language_Line per dimension with status, reference and applied values, colour swatches, per-dimension switches (measured on, Not_Measured off and disabled), Not_Matched list, fixed note, duration comparison, copy-nothing statement, opening-habit statement, Apply, Save style (name field), Remove style, Choose music action, Try again for Structure.
    - _Requirements: 2.9, 3.5, 11.6, 11.7, 12.14, 13.8, 13.9, 13.10, 13.11, 14.11, 15.1, 15.2, 15.3, 15.8, 17.1, 19.15_
    - Commit on `feat/on-device-v2`.

  - [ ] 10.3 Add the editor entry point and new controls
    - Modify `mobile/lib/features/edit/editor_v2_screen.dart`: "Match a reference" chip (shown when the project has a video clip) with Beta badge via `const bool kReferenceStyleBeta = true`, replaced by an applied-style chip that opens the summary in one tap. Add controls in the existing sheets for subtitle colours, Uppercase, words per chunk, punch-in strength, ducking depth, colour adjustment strength, plus Hook_Line move and per-trim switches.
    - _Requirements: 1.1, 12.11, 14.7, 14.8, 15.4, 23.8_
    - Commit on `feat/on-device-v2`.

  - [ ]* 10.4 Write widget tests
    - Create `mobile/test/style/reference_picker_flow_test.dart` and `mobile/test/style/style_summary_sheet_test.dart` with the fake engine: every Problem_Message branch, rights decline starts no analysis, summary switches and statuses, entry point visibility, Beta badge.
    - _Requirements: 1.1, 2.1, 2.2, 2.3, 2.4, 2.5, 3.2, 15.2, 15.3, 18.2_
    - Commit on `feat/on-device-v2`.

- [ ] 11. Checkpoint - full app
  - Mobile: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --set-exit-if-changed lib test`, `D:\flutter\bin\flutter.bat analyze`.
  - Backend: `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `ruff format --check .`, `ruff check .`.
  - Build: `D:\flutter\bin\flutter.bat build apk --debug --dart-define=SF_API_BASE_URL=http://127.0.0.1:8000`.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

- [ ] 12. Device accuracy tests, timing and docs
  - [ ] 12.1 Create the synthetic reference fixture script
    - Create `scripts/make-style-fixtures.ps1` (ffmpeg): synthetic references with known cuts per second, punch-in zoom steps, drawtext subtitles (each style category, Uppercase, English and Hindi), headline, pictures, music bed with ducked and steady variants, known colour grades, Vertical and Landscape shapes, plus transition, animated text, camera-move and sound-effect variants. Write a `known.json` per fixture with the expected values.
    - _Requirements: 21.1, 21.13_
    - Commit on `feat/on-device-v2`.

  - [ ] 12.2 Create the device accuracy test and run script
    - Create `mobile/integration_test/style_accuracy_test.dart` (or the existing on-device test location) that calls `analyzeReference` on each fixture and compares with `known.json` using the Requirement 21 tolerances; add the apply-and-export check (at least 5 references on 2 clip sets, export then re-measure, Matched dimensions within tolerance, export checks of 20.4). Create `scripts/run-style-accuracy.ps1` following the `scripts\run-*.ps1` pattern: install the debug APK on the Samsung Z Flip 4 (adb serial `R3CW30GYB4E`), push fixtures, run the test, pull results. Run it on the device and record the results.
    - _Requirements: 21.2, 21.3, 21.4, 21.5, 21.6, 21.7, 21.8, 21.9, 21.10, 21.11, 21.12, 21.13, 20.4, 22.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 12.3 Create the timing and memory script
    - Create `scripts/run-style-analysis-timing.ps1` (modelled on `scripts\run-enhance-timing.ps1`): run `analyzeReference` on the Z Flip 4 (`R3CW30GYB4E`) with measurement inside the `sf-bench` container, report seconds per second of reference (target at most 1.5), peak memory over baseline (at most 150 MB), temp storage (at most 50 MB) and frame rate. Document how to repeat on the 3 GB Reference_Low_End_Phone.
    - _Requirements: 19.1, 19.2, 19.3, 19.5, 14.4, 15.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 12.4 Update project documentation
    - Update `docs/ARCHITECTURE_V2.md` (Style_Analyzer as an on-device native responsibility), `API_CONTRACT.md` (confirm `/line-priorities-jobs`), `backend/.env.example` (spend cap and cost settings), and the root `ARCHITECTURE.md` if it lists on-device modules. Record the new settings, quota bucket and `AI_DAILY_CAP` error.
    - _Requirements: 19.11, 19.12, 20.3_
    - Commit on `feat/on-device-v2`.

  - [ ] 12.5 Add the Requirement 23 evaluation protocol
    - Create the Style evaluation section in `docs/AI_EVALUATION.md`: Evaluation_Set composition table (at least 20 videos), label template, result tables for the 80% / 85% / 75% / 80% / 80% targets, reviewer instructions (at least 3 reviewers), and fields for date, phones, app version. Document that the human evaluation is run by the team and that the Beta flag `kReferenceStyleBeta` is removed only after all targets pass.
    - _Requirements: 23.1, 23.2, 23.3, 23.4, 23.5, 23.6, 23.7, 23.8_
    - Commit on `feat/on-device-v2`.

- [ ] 13. Final checkpoint - everything green
  - Mobile: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --set-exit-if-changed lib test`, `D:\flutter\bin\flutter.bat analyze`.
  - Backend: `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `ruff format --check .`, `ruff check .`.
  - Build: `D:\flutter\bin\flutter.bat build apk --debug --dart-define=SF_API_BASE_URL=http://127.0.0.1:8000`.
  - Confirm the device accuracy and timing runs from tasks 12.2 and 12.3 are recorded.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster MVP. Parent tasks are never optional.
- Commit rule: stay on branch `feat/on-device-v2`, stage only the files the task touched, and commit with author and committer "Mradul Tripathi" <mradul1900@gmail.com>. In PowerShell set `$env:GIT_AUTHOR_NAME='Mradul Tripathi'; $env:GIT_AUTHOR_EMAIL='mradul1900@gmail.com'; $env:GIT_COMMITTER_NAME='Mradul Tripathi'; $env:GIT_COMMITTER_EMAIL='mradul1900@gmail.com'` before `git commit`. Do not change git config.
- Tasks that run in the same wave of the dependency graph must stage their own files separately to avoid mixed commits.
- Requirement 23's human evaluation is a team process, documented in task 12.5. It is not automated and gates removal of the Beta label.
- Property numbers refer to the Correctness Properties section of `design.md`.

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1"] },
    { "id": 1, "tasks": ["1.2", "1.3"] },
    { "id": 2, "tasks": ["1.4", "2.1"] },
    { "id": 3, "tasks": ["2.2"] },
    { "id": 4, "tasks": ["2.3"] },
    { "id": 5, "tasks": ["2.4"] },
    { "id": 6, "tasks": ["2.5"] },
    { "id": 7, "tasks": ["2.6"] },
    { "id": 8, "tasks": ["2.7"] },
    { "id": 9, "tasks": ["2.8", "3.1"] },
    { "id": 10, "tasks": ["3.2", "3.3"] },
    { "id": 11, "tasks": ["4.1"] },
    { "id": 12, "tasks": ["3.4", "4.2"] },
    { "id": 13, "tasks": ["5"] },
    { "id": 14, "tasks": ["6.1", "7.1"] },
    { "id": 15, "tasks": ["6.2", "6.3", "7.2"] },
    { "id": 16, "tasks": ["6.4", "6.5", "7.3"] },
    { "id": 17, "tasks": ["6.6", "6.7", "7.4"] },
    { "id": 18, "tasks": ["6.8", "6.9"] },
    { "id": 19, "tasks": ["6.10"] },
    { "id": 20, "tasks": ["8"] },
    { "id": 21, "tasks": ["9.1", "9.2"] },
    { "id": 22, "tasks": ["9.3"] },
    { "id": 23, "tasks": ["9.4"] },
    { "id": 24, "tasks": ["9.5", "9.6"] },
    { "id": 25, "tasks": ["10.1", "10.2"] },
    { "id": 26, "tasks": ["10.3"] },
    { "id": 27, "tasks": ["10.4"] },
    { "id": 28, "tasks": ["11"] },
    { "id": 29, "tasks": ["12.1", "12.3", "12.4", "12.5"] },
    { "id": 30, "tasks": ["12.2"] },
    { "id": 31, "tasks": ["13"] }
  ]
}
```
