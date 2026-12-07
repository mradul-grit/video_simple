# Implementation Plan: Match a Reference (reference-style-edit)

## Overview

The plan builds the feature bottom-up so the app keeps working after every task. Order: data models and JSON codecs (ten dimensions, including Transitions), native reference analysis through Pigeon (one measurer at a time), the Dart analyzer and the nearest-subtitle-style matcher, render-plan and native engine changes (new settings, out-of-order hook segments, transitions drawn by one `TransitionOverlay` for preview and export), the style applier per dimension, the backend Line_Priorities endpoint, the share intent, app integration (API client, saved styles, controllers), UI, deployment to AWS Lightsail and a release APK, the load test, device accuracy/timing/battery/thermal tests on the Z Flip 4, the Release_Gate and docs.

Languages follow the design: Dart (Flutter, `storyforge-ai-studio/mobile`), Kotlin (`mobile/packages/media_engine/android` and `mobile/android/app`), Python (`storyforge-ai-studio/backend`). Paths are relative to `storyforge-ai-studio/` unless they start with `.kiro`. The `scripts/` folder is `storyforge-ai-studio/scripts/`. Dart property tests use the hand-rolled `forAll` helper in `mobile/test/style/prop.dart` (design: Testing Strategy), tagged `// Feature: reference-style-edit, Property N: ...`.

Property numbers follow design.md's Correctness Properties. The design numbers two properties "7" (headline duration clamp, and colour adjustments). This plan calls them "Property 7 (headline)" and "Property 7 (colour)".

Tasks that need the owner (the Reference_Low_End_Phone, the owner's 20 real videos, a real Gemini key, server access) are marked "Needs owner". They must not block other tasks: if the owner input is missing, record the item as "not run" in `docs/AI_EVALUATION.md` and move on.

## Tasks

- [ ] 1. Data models and JSON round trips
  - [~] 1.1 Create StyleProfile model and JSON codec
    - Create `mobile/lib/features/style/style_profile.dart`: `StyleProfile` with one record per Style_Dimension (Pacing, Zoom_And_Framing, Transitions, Subtitle_Look, Headline, Pictures, Music, Colour_Look, Format, Structure), `DimensionStatus` (matched, partlyMatched(reason), notMeasured(reason)), `NotMatchedItem`, `TransitionKind`, `PlanTransition`, `LengthTrim`, `StructurePlan`, `AppliedStyle`, `ParseError`.
    - Printer writes keys in the fixed order from design.md with `schema_version: 1`. Parser names the field on out-of-range values, maps missing or older-version fields to `notMeasured`, and returns `NEWER_APP_REQUIRED` for a newer schema.
    - Implement `==`/`hashCode` with the same stringify-map approach `EditSettings` uses. The profile holds numbers and categories only.
    - _Requirements: 3.5, 22.6, 22.7, 22.8, 22.9, 22.10_
    - Commit on `feat/on-device-v2` (see Notes).

  - [ ]* 1.2 Add property-test helper and StyleProfile codec tests
    - Create `mobile/test/style/prop.dart` (`forAll` with seed, 100+ iterations, halving shrink) and `mobile/test/style/style_profile_codec_test.dart`.
    - **Property 20: StyleProfile JSON round-trips through the printer and parser**
    - Example tests: field-naming `ParseError`, older schema, newer schema, a profile with a non-empty transitions dimension.
    - **Validates: Requirements 22.11, 22.8, 22.9, 22.10**
    - Commit on `feat/on-device-v2`.

  - [ ] 1.3 Extend EditSettings with the new fields
    - Modify `mobile/lib/features/edit/edit_settings.dart`: `subtitleWordsPerChunk` (3), `subtitleUppercase` (false), `subtitleTextColor/HighlightColor/BoxColor` (null), `punchInStrength` (1.12), `musicDuckDepthDb` (18), `colourAdjustStrength` (0), `transitionsOn` (false), `appliedStyle` (null). Extend `fromJson`, `toJson`, `copyWith`, equality.
    - Defaults must reproduce today's behaviour when keys are missing from saved JSON.
    - _Requirements: 15.8, 22.2, 22.12_
    - Commit on `feat/on-device-v2`.

  - [ ]* 1.4 Write EditSettings codec tests
    - Create `mobile/test/style/edit_settings_codec_test.dart`.
    - **Property 21: EditSettings JSON round-trips including every new field**
    - Example test: a fixture JSON without any new field loads with the old-behaviour defaults (hard cuts, 1.12 zoom, 18 dB ducking, no colour adjustment).
    - **Validates: Requirements 22.12, 22.2**
    - Commit on `feat/on-device-v2`.

- [ ] 2. Native reference analysis (Pigeon + Kotlin)
  - [ ] 2.1 Add the Pigeon API and plugin wiring
    - Modify `mobile/packages/media_engine/pigeon/messages.dart`: `StyleMeasurement`, `TransitionMeasurement` and `analyzeReference(String uri, String taskId)` (`@async`) as in design.md. Regenerate with the documented `dart run pigeon` command (updates generated Dart and `Messages.g.kt`).
    - Modify `MediaEnginePlugin.kt` to call `ReferenceAnalyzer.run` with the existing `TaskRegistry` cancellation. Create `ReferenceAnalyzer.kt` returning probe-only fields (duration, shape class) and throwing `REF_UNREADABLE` / `REF_NO_VIDEO_TRACK`.
    - Add `analyzeReference` to the fake engine in `mobile/test/fakes.dart`.
    - _Requirements: 1.8, 2.1, 2.2, 11.1, 11.2, 20.11_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.2 Implement ShotDetector (shots, framing, not-matched shot features)
    - Create `ShotDetector.kt`: sample about every 0.2 s via `getScaledFrameAtTime` at 320 px, histogram distance for Shot_Boundaries, shot count, average shot length, Fill/Fit classification, split-screen and camera-move detection. Set `tooFewShotBoundaries` when fewer than 4 boundaries are found.
    - Keep the sampled frames available to later measurers in one decode pass. Recycle bitmaps after each sample. Wire into `ReferenceAnalyzer.kt`.
    - _Requirements: 4.1, 5.3, 2.14, 14.5, 14.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.3 Implement TransitionDetector
    - Create `TransitionDetector.kt` that consumes ShotDetector's sampled frames (no second decode). Per Shot_Boundary classify Hard_Cut, Cross_Dissolve (alpha-blend residual fit), Fade_Through_Colour (fit through near-black/white), Flash (luma spike), Zoom_Transition (multi-scale match), Slide_Push (projection-profile split moving). Anything else is `kind = other` and adds a `transition` entry to `notMatchedKinds` with a count.
    - Measure each transition's duration. Fill `transitions` in `ReferenceAnalyzer.kt`. Skip when `tooFewShotBoundaries`.
    - _Requirements: 12.1, 12.2, 12.3, 12.18, 14.1, 2.14_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.4 Measure faces, punch-in rate/strength and face centre
    - Reuse `FaceFinder.kt` in `ReferenceAnalyzer.kt` across sampled frames (capped). Compute Punch_In_Rate, Punch_In_Strength (median larger/smaller face height), median face centre. Set `noFaceFound` when none is found.
    - _Requirements: 5.1, 5.2, 5.4, 2.8_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.5 Measure audio: kept pauses, music presence, level and ducking
    - Extend the audio pipeline (`AudioExtractor.kt` or a new `AudioStyleMeter.kt`): RMS envelope, median Kept_Pause (0.05 to 2 s), music presence and level relative to speech in dB, Ducked vs Steady and ducking depth, sound-effect hits at Shot_Boundaries.
    - Set `noAudioTrack` / `noSpeechFound` and null fields accordingly.
    - _Requirements: 4.2, 9.1, 9.2, 9.3, 2.6, 2.7, 14.7_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.6 Detect on-screen text and measure subtitle features for the 19-style matcher
    - Create `TextRegionDetector.kt` (ML Kit Text Recognition v2, Latin and Devanagari). Classify subtitle-like vs headline-like text. Measure the Subtitle_Features: box (none/block/bubble), outline, highlight mode, median words at once, word-by-word reveal (pop/bounce/typewriter), gradient, 3D depth, Uppercase (80% of Latin letters), speaker-name, emoji and two-language-line flags, coarse font class, text/highlight/back colours from glyph pixels, centre, text height fraction, script (`other` for scripts outside Latin and Devanagari).
    - Measure headline presence, duration and later key-point text. Detect animated or moving text for the Not matched list. Discard recognised text after measurement and never log it.
    - _Requirements: 6.1, 6.2, 6.3, 6.5, 6.6, 6.7, 6.8, 6.9, 6.10, 7.1, 7.2, 7.3, 14.2, 14.3, 3.4, 3.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.7 Measure pictures, Look_Measures and HDR handling
    - In `ReferenceAnalyzer.kt` (shared frame stream): Picture_Rate per minute, median picture time on screen, full vs card layout, moving non-speaker footage for the Not matched list; brightness, contrast, saturation and warmth over Speaker_Shots, with HDR frames tone-mapped to SDR.
    - _Requirements: 8.1, 8.2, 8.3, 10.1, 2.10, 14.4_
    - Commit on `feat/on-device-v2`.

  - [ ] 2.8 Add cancellation, cleanup, thermal and resource guards
    - In `ReferenceAnalyzer.kt`: cooperative cancel checked between samples (stop within 2 s); `finally` deletes all temp files; temp use at most 50 MB; catch `OutOfMemoryError` and throw `REF_OUT_OF_MEMORY`; poll `DeviceInfo.thermalStatus()` (new, `PowerManager.getCurrentThermalStatus()`) every 2 s and throw `REF_TOO_WARM` at severe or worse; progress callbacks at least once per second with stage names; strip the reference URI and name from any log output.
    - _Requirements: 3.6, 3.9, 19.1, 19.2, 19.3, 20.4, 20.7, 20.9_
    - Commit on `feat/on-device-v2`.

  - [ ]* 2.9 Write Kotlin unit tests for the measurers
    - Add tests under `mobile/packages/media_engine/android/src/test/kotlin/...` for ShotDetector histogram logic, TransitionDetector classification on generated frame sequences (each of the five kinds plus a hard cut), Kept_Pause median and Uppercase classification.
    - _Requirements: 4.1, 4.2, 6.8, 12.1, 23.15_
    - Commit on `feat/on-device-v2`.

- [ ] 3. Dart analyzer and subtitle matcher
  - [ ] 3.1 Implement StyleAnalyzer (measurement to StyleProfile)
    - Create `mobile/lib/features/style/style_analyzer.dart`: call `analyzeReference`, build `StyleProfile.fromMeasurement` with named threshold constants, Dimension_Status and Plain_Language_Line reasons, Not_Matched_Items with reasons (including other transitions with the count), shape class, and the all-Not_Measured problem result (leave the project unchanged). Map native error codes (`REF_*`) to a sealed `ReferenceCheckResult`.
    - Ensure no log or report path includes the reference URI or name.
    - _Requirements: 2.1, 2.2, 2.6, 2.7, 2.8, 2.11, 2.14, 3.5, 3.9, 4.7, 5.10, 5.11, 6.18, 14.1, 14.2, 14.3, 14.4, 14.5, 14.6, 14.7, 14.8, 14.9_
    - Commit on `feat/on-device-v2`.

  - [ ]* 3.2 Write StyleAnalyzer unit tests
    - Create `mobile/test/style/style_analyzer_test.dart` with the fake engine: every Not_Measured branch (no sound, no speech, no face, too few cuts, unsupported script), Partly_Matched reasons, error-code mapping, fixed ordering of Not_Matched_Items.
    - _Requirements: 2.6, 2.7, 2.8, 2.11, 2.14, 6.10, 14.8, 14.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 3.3 Implement the nearest Subtitle_Style matcher
    - Create `mobile/lib/features/style/subtitle_matcher.dart`: score each of the 19 `SubtitleStyle` values via the existing `presetLook(style)` by counting mismatching features (box, outline, highlight mode, effect, gradient, depth, uppercase). Exclude `speakerBased`, `emoji`, `bilingual` unless their gate flag is set. Break ties toward the style listed first in `SubtitleStyle` declaration order. Return the style plus the Not_Matched font item when the measured font class clearly differs from the preset's font.
    - Do not change `subtitle_look.dart`.
    - _Requirements: 6.4, 6.5, 6.12, 6.18, 14.3_
    - Commit on `feat/on-device-v2`.

  - [ ]* 3.4 Write property test for the matcher
    - Create `mobile/test/style/subtitle_matcher_test.dart`.
    - **Property 4: The nearest Subtitle_Style is chosen by fewest differing features, gated styles only when their signal is present**
    - Example tests: each of the 19 presets' own features map back to that preset (or an earlier one with identical features); each gate excludes its style when the flag is off.
    - **Validates: Requirements 6.4, 6.5**
    - Commit on `feat/on-device-v2`.

- [ ] 4. Render plan and native engine changes
  - [ ] 4.1 Make the render plan and engine honour the new settings
    - Modify `mobile/lib/features/editor/render_plan.dart` and the subtitle chunk code: words per chunk (original and dubbed), Uppercase for Latin letters only, text/highlight/box colours, punch-in strength, music ducking depth, colour adjustment (warmth/contrast/saturation). Emit new JSON keys only when they differ from defaults.
    - Modify `Plan.kt` and `PlanComposition.kt` to parse and apply the colour adjustment, ducking depth and punch-in values.
    - _Requirements: 5.6, 6.12, 6.13, 6.14, 6.15, 6.16, 6.17, 9.5, 9.6, 10.2, 15.8, 22.1_
    - Commit on `feat/on-device-v2`.

  - [ ]* 4.2 Write no-style regression test for the render plan
    - Create `mobile/test/style/plan_regression_test.dart`.
    - **Property 19: A project without an applied style builds the same render plan as before this feature**
    - Example test: a Render_Plan JSON without a `transitions` key draws every boundary as a hard cut.
    - **Validates: Requirements 22.1, 22.5, 22.13**
    - Commit on `feat/on-device-v2`.

  - [ ] 4.3 Add leadSegmentIds reordering to buildRenderPlan
    - Modify `render_plan.dart`: optional `leadSegmentIds`; after the normal kept-range list is built, move the matching segment run to the front and recompute `outStart`. Verify `timeOf`, `mapRange`, subtitles, captions, images and music ducking map correctly; fix any place that assumes clip order. Verify `Plan.kt`/`PlanComposition.kt` walk segments in list order and add a Kotlin test if a gap is found.
    - _Requirements: 13.1, 13.2, 13.3, 22.4_
    - Commit on `feat/on-device-v2`.

  - [ ]* 4.4 Write reordering tests
    - Create `mobile/test/style/render_plan_reorder_test.dart`.
    - **Property 9: Reordering segments for the hook never changes total duration**
    - Example test: hook moved with subtitle, caption, image and ducking overlays; output times shift with the line.
    - **Validates: Requirements 13.2, 13.3, 24.4**
    - Commit on `feat/on-device-v2`.

  - [ ] 4.5 Add transitions to the Render_Plan and the native plan parser
    - Modify `render_plan.dart`: optional `transitions` parameter (`Map<String, PlanTransitionSpec>` keyed by boundary id); attach kind, boundary time and duration to each segment join in the manifest JSON (new `transitions` array, omitted when empty).
    - Modify `Plan.kt`: `PlanSegment.transitionOut: PlanTransitionSpec?` parsed from the manifest, default `null`. A plan without transitions parses and plays as before.
    - _Requirements: 12.12, 12.13, 22.13_
    - Commit on `feat/on-device-v2`.

  - [ ] 4.6 Implement TransitionOverlay and wire it into preview and export
    - Create `TransitionOverlay.kt` (`BitmapOverlay`, modelled on `VideoOverlay.kt`'s frame player): two frame sources seeked inside the outgoing and incoming shots' own source ranges; composite for each kind (dissolve alpha blend, fade through black/white, flash, zoom via `Matrix`, slide/push via `Canvas.translate`) for `presentationTimeUs` inside the window centred on the boundary.
    - Modify `PlanComposition.kt` to add it to the shared `OverlayEffect` list unconditionally (preview and export), so one renderer draws both. Frames come only from the edit's own clips.
    - _Requirements: 12.7, 12.9, 12.11, 12.13, 15.2_
    - Commit on `feat/on-device-v2`.

  - [ ]* 4.7 Write Kotlin unit tests for transition compositing
    - Add tests under the media_engine `src/test` folder: blend maths per kind at progress 0, 0.5 and 1; window centred on the boundary; no output outside the window; outgoing and incoming sources stay inside their shot ranges.
    - _Requirements: 12.7, 12.9, 12.13_
    - Commit on `feat/on-device-v2`.

- [ ] 5. Checkpoint - mobile foundations
  - Run in `mobile`: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --output=none --set-exit-if-changed lib test integration_test test_driver`, `D:\flutter\bin\flutter.bat analyze` (must report no issues, infos count).
  - Run Kotlin unit tests: `.\gradlew.bat testDebugUnitTest` in `mobile/android` and for the `media_engine` module.
  - Build: `D:\flutter\bin\flutter.bat build apk --debug --dart-define=SF_API_BASE_URL=http://127.0.0.1:8000`.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

- [ ] 6. Style applier (pure Dart mapping)
  - [ ] 6.1 Implement applier core: Pacing, Zoom_And_Framing, Format
    - Create `mobile/lib/features/style/style_applier.dart` with per-dimension pure functions `EditSettings -> EditSettings`: nearest Pace (ties go tighter), `punchInStrength` clamp 1.05 to 1.40, auto-zoom off without punch-ins, Fill/Fit, face-centre target, Video-format Partly_Matched, Format mapping and the "which switches shorten the edit" note. Not_Measured dimensions return the input unchanged.
    - _Requirements: 4.3, 5.5, 5.6, 5.7, 5.8, 5.9, 5.10, 5.11, 11.3, 11.4, 11.5, 11.6, 11.7, 11.8_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.2 Write property tests for Pacing and punch-in clamp
    - Create `mobile/test/style/style_applier_test.dart`.
    - **Property 1: Pacing maps to the nearest Pace**
    - **Property 3: Punch-in strength is always clamped to 1.05-1.40**
    - Unit tests for the Format mapping table (five shapes by preset state).
    - **Validates: Requirements 4.3, 5.6, 11.3, 11.4**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.3 Add Subtitle_Look, Headline and Pictures mapping
    - Extend `style_applier.dart`: subtitles on/off, style from the matcher (3.3), words per chunk clamp 1 to 6, three colour slots (via `SubtitleLook.backSlot`), Uppercase, position (x 0.2 to 0.8, y 0.1 to 0.95) and scale (0.6 to 1.8), Partly_Matched when clamped; Hook_Caption duration clamp 1.5 to 6 s, off without a headline, key-point captions, missing Hook_Caption reason; picture count nearest to rate times minutes, moment selection that maximises the minimum gap, layout, on-screen time clamps (2.5 to 3.5 full, 3 to 5 card), off at zero rate, shortfall reason.
    - _Requirements: 6.11, 6.12, 6.13, 6.14, 6.15, 6.16, 6.17, 6.19, 7.4, 7.5, 7.6, 7.7, 8.4, 8.5, 8.6, 8.7, 8.8, 8.9_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.4 Write property tests for subtitle, headline and picture mapping
    - Extend `mobile/test/style/style_applier_test.dart`.
    - **Property 5: Subtitle words-per-chunk is always clamped to 1-6**
    - **Property 6: Subtitle position and scale are always clamped**
    - **Property 7 (headline): Headline duration is always clamped to 1.5-6 seconds**
    - **Property 8: Picture spacing maximizes the minimum gap**
    - **Validates: Requirements 6.13, 6.15, 6.17, 7.4, 8.4, 8.5**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.5 Add Music and Colour_Look mapping
    - Extend `style_applier.dart`: music on/off, volume so level relative to speech is within 4 dB, ducking depth clamp 3 to 30 dB (0 for Steady), "choose a track" Partly_Matched; per-clip light preset, strength and brightness ±0.15, contrast ±25%, saturation ±30%, warmth ±0.10, never moving a measure away from the reference, Partly_Matched when tolerance is not reached.
    - _Requirements: 9.4, 9.5, 9.6, 9.7, 9.8, 10.2, 10.3, 10.4, 10.5_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.6 Write property test for colour adjustment
    - Extend `mobile/test/style/style_applier_test.dart`.
    - **Property 7 (colour): Colour adjustments are always within bounds and never move away from the reference**
    - Unit tests for music mapping cases (on/off, steady, ducked, no track).
    - **Validates: Requirements 10.3, 10.4, 9.4, 9.5**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.7 Implement the transition planner
    - Create `mobile/lib/features/style/transition_planner.dart`: `assignTransitions(boundaries, targetRates, medianDurations)` walks boundaries in a fixed order (segment joins, then Framing_Changes) and assigns kinds so each kind's share is within 0.15 of the target when enough boundaries exist. Duration is the kind's median clamped to 0.1 to 0.6 s and to the shorter adjoining shot. Each transition is centred on its boundary. Switch transitions off when every reference boundary is a Hard_Cut. Report Partly_Matched with both shares when boundaries are too few.
    - Wire the result into `StructurePlan.transitions` and `EditSettings.transitionsOn`.
    - _Requirements: 12.4, 12.5, 12.6, 12.7, 12.8, 12.9, 12.15, 12.16, 12.17_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.8 Write property tests for the transition planner
    - Create `mobile/test/style/transition_planner_test.dart`.
    - **Property 11: Transition kinds are assigned within tolerance of the reference's rates, deterministically**
    - **Property 12: Each transition's duration is clamped and never exceeds the shorter adjoining shot**
    - **Property 13: Switching transitions on or off never changes duration, audio or word timing** (build the Render_Plan with `transitionsOn` true and false and compare duration, audio and word times)
    - Example tests: all hard cuts turns transitions off; an "other" kind adds a Not_Matched_Item.
    - **Validates: Requirements 12.4, 12.5, 12.6, 12.7, 12.8, 12.10, 12.15, 12.18, 24.6**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.9 Implement StructurePlanner
    - Create `mobile/lib/features/style/structure_planner.dart`: Framing_Changes (`zoom.step` items) at Word_Boundaries at least 0.8 s from other Shot_Boundaries until average shot length is at most 1.2 times the reference; Hook_Line move via `leadSegmentIds`; switch on retake/off-topic cuts when over 1.15 times the reference length; `cut.trim` items for whole Transcript_Lines by ascending priority, excluding the hook, stopping at 60% of kept speech; Partly_Matched reasons for length, missing hook, missing priorities.
    - Modify `mobile/lib/features/edit/suggestions.dart` so `cut.trim` and `zoom.step` fold into the existing cuts category and per-item switches.
    - _Requirements: 4.4, 4.5, 4.6, 13.1, 13.2, 13.4, 13.5, 13.6, 13.7, 13.8, 13.9, 13.10, 13.11, 13.12, 13.13, 13.14_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.10 Write property tests for structure planning
    - Create `mobile/test/style/structure_planner_test.dart`.
    - **Property 2: Added framing changes never shrink the duration**
    - **Property 10: Length trims only remove whole transcript lines, never the hook, and stop at the 60% cap**
    - **Validates: Requirements 4.4, 4.5, 4.6, 13.5, 13.6, 13.7, 13.8, 24.5**
    - Commit on `feat/on-device-v2`.

  - [ ] 6.11 Compose applyStyle and removeStyle
    - Extend `style_applier.dart`: `applyStyle(profile, old, onDimensions)` covering all ten dimensions and storing `AppliedStyle` with the `preStyleSettings` snapshot; replace an earlier style starting from its snapshot; keep user overrides; `removeStyle` as a field-wise 3-way merge; per-dimension off/on restores from the snapshot or re-derives from the profile; project output format changes go through the existing preset setter.
    - _Requirements: 15.1, 15.5, 15.6, 16.2, 16.3, 16.5, 16.6, 17.2, 17.3, 17.4_
    - Commit on `feat/on-device-v2`.

  - [ ]* 6.12 Write property tests for apply/remove semantics
    - Extend `mobile/test/style/style_applier_test.dart`.
    - **Property 14: Applying a style preserves every override the user set before applying**
    - **Property 15: A Not_Measured dimension never changes settings**
    - **Property 16: Apply then remove with no change in between restores the original settings exactly**
    - **Property 17: Applying the same style profile twice is the same as applying it once**
    - **Property 18: Switching a dimension off then on again restores that dimension's settings** (all ten dimensions, including Transitions)
    - **Validates: Requirements 15.5, 15.6, 17.5, 17.6, 17.7**
    - Commit on `feat/on-device-v2`.

- [ ] 7. Backend Line_Priorities
  - [ ] 7.1 Add config, model and migration 0009
    - Modify `backend/app/config.py` (`max_active_line_priorities` = 2, `max_line_priorities_per_day` = 5 with a floor of 3, `ai_daily_spend_cap_usd`, `gemini_cost_per_call_usd`) and `backend/.env.example`. Add `LinePriorityJob` to `backend/app/db/models.py` (same shape as `ProjectAiJob`). Create `backend/migrations/versions/0009_line_priority_jobs.py` and run the migration against the test database.
    - _Requirements: 21.2, 20.13, 20.14, 20.20_
    - Commit on `feat/on-device-v2`.

  - [ ] 7.2 Add the daily spend cap service
    - Create `backend/app/services/spend.py::check_daily_cap(db)` summing today's completed `ProjectAiJob` and `LinePriorityJob` rows times the per-call estimate, raising 429 `AI_DAILY_CAP` (not retryable until 00:00 UTC, response carries the reset time). Call it from `backend/app/api/v1/project_ai.py` too.
    - _Requirements: 20.15, 20.16, 20.20, 21.10_
    - Commit on `feat/on-device-v2`.

  - [ ] 7.3 Add rank_lines, validate_priorities and the stand-in brain
    - Modify `backend/app/ai/edit_brain.py`: `rank_lines` for Gemini, Ollama and mock providers with the short schema; `validate_priorities` giving every line exactly one priority and accepting only existing line numbers (missing lines default to 0.5, unusable output raises `AI_INVALID_OUTPUT`); `StandInEditBrain` (`EDIT_LLM_PROVIDER=stand_in`) that sleeps for a latency sampled from a configured list, for the load test only.
    - _Requirements: 20.13, 20.17, 20.18, 21.5_
    - Commit on `feat/on-device-v2`.

  - [ ] 7.4 Add the Celery task, endpoints and AI_BUSY back-pressure
    - Modify `backend/app/workers/clip_tasks.py` (`run_line_priorities`, updates the rolling p95 duration in Redis in `finally`) and `celery_app.py` (route to the `clips` queue). Create `backend/app/api/v1/line_priorities.py` with `POST /line-priorities-jobs` and `GET /line-priorities-jobs/{id}`: `check_daily_cap`, then `enforce` with its own per-user bucket (5/day), then the queue estimate (`queued_ahead * p95`); over 60 s returns 429 `AI_BUSY` with `retry_after_seconds`. Limit errors carry the limit and the 00:00 UTC reset time. Failures carry a retryable flag. Record per-day counts, refusals, waits and spend (log line or table) for Requirement 21.10. Register the router and update `API_CONTRACT.md`.
    - _Requirements: 20.13, 20.14, 20.15, 20.16, 20.18, 21.2, 21.3, 21.9, 21.10_
    - Commit on `feat/on-device-v2`.

  - [ ]* 7.5 Write backend tests
    - Create `backend/tests/test_line_priorities.py` (provider success/failure, separate quota bucket with the boundary at exactly 5/day, retryable flag, `AI_BUSY` at the 60 s estimate boundary, generated line sets for the exactly-one-priority validator) and `backend/tests/test_spend.py` (under, at, over cap; UTC day boundary).
    - _Requirements: 20.15, 20.16, 20.17, 20.18, 21.2, 21.3, 21.9_
    - Commit on `feat/on-device-v2`.

- [ ] 8. Checkpoint - mobile logic and backend
  - Mobile in `mobile`: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --output=none --set-exit-if-changed lib test integration_test test_driver`, `D:\flutter\bin\flutter.bat analyze` (no issues, infos count).
  - Backend in `backend` (venv `backend\.venv`): `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `.venv\Scripts\ruff.exe format --check .`, `.venv\Scripts\ruff.exe check .`, `.venv\Scripts\python.exe -m mypy app`.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

- [ ] 9. Share into StoryForge
  - [ ] 9.1 Add the manifest filters, ShareIntentParser and MainActivity channel
    - Modify `mobile/android/app/src/main/AndroidManifest.xml`: `ACTION_SEND` and `ACTION_SEND_MULTIPLE` intent filters on `MainActivity` for `video/*` and `text/plain`.
    - Create `mobile/android/app/src/main/kotlin/dev/storyforge/storyforge_mobile/ShareIntentParser.kt`: pure parser from an `Intent` to `ShareResult(videoUris, text)`.
    - Modify `MainActivity.kt`: read the launch intent in `configureFlutterEngine`, override `onNewIntent`, forward the result over `MethodChannel("dev.storyforge/share")`. Read the Uri in place with no full copy; try `Uris.persist` but continue if it fails.
    - _Requirements: 1.5, 1.9, 1.11, 1.12, 2.12_
    - Commit on `feat/on-device-v2`.

  - [ ]* 9.2 Write ShareIntentParser Kotlin tests
    - Create `mobile/android/app/src/test/kotlin/dev/storyforge/storyforge_mobile/ShareIntentParserTest.kt`: one video, many videos, text only, no extras.
    - _Requirements: 1.9, 1.12, 2.12_
    - Commit on `feat/on-device-v2`.

  - [ ] 9.3 Add share_intent.dart and routing
    - Create `mobile/lib/features/style/share_intent.dart`: `StreamProvider<ShareResult>` over the channel, started once at app bootstrap (modify `mobile/lib/app/router.dart` or the bootstrap file) so cold-start and `onNewIntent` shares route the same way.
    - Routing rules: one video leads to the project picker (projects with at least one video clip, newest first) then the normal length/rights flow; several videos show the "one reference at a time" Problem_Message with an action to open the file picker; a video with no eligible project shows the "needs a project with a video clip" message; text with no video (Link_Share) shows the "links cannot be used" Problem_Message with the save-to-phone/screen-recording steps and makes no network request. The project picker and message screens are built in 11.2.
    - _Requirements: 1.9, 1.10, 1.12, 1.13, 2.12, 2.13_
    - Commit on `feat/on-device-v2`.

  - [ ]* 9.4 Write share routing tests
    - Create `mobile/test/style/share_intent_test.dart`: the four routing branches, and a recording HTTP client that shows zero requests on a Link_Share.
    - _Requirements: 1.9, 1.10, 1.12, 1.13, 2.12, 2.13_
    - Commit on `feat/on-device-v2`.

- [ ] 10. App integration: API client, storage, controllers
  - [ ] 10.1 Implement the Line_Priorities client
    - Create `mobile/lib/features/style/line_priorities_api.dart` (mirrors `clip_jobs_api.dart`): POST, poll, cache per set of clip analyses so it is requested at most once; map `AI_DAILY_CAP` (limit and reset time), `AI_BUSY` (retry seconds) and retryable errors to Structure reasons and a "Try again" flag.
    - _Requirements: 13.13, 20.14, 20.19, 21.3, 21.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 10.2 Implement saved styles and the Drift table
    - Create `mobile/lib/features/style/saved_styles.dart` (`SavedStylesStore`: save with name 1 to 40 chars, list newest first, rename, delete, 50 cap; no server calls). Modify `mobile/lib/core/db/app_database.dart` (`SavedStyles` table, `schemaVersion = 4`, `if (from < 4) createTable`) and regenerate Drift code. Modify `mobile/lib/core/device_storage.dart` so `removeAllProjects()` deletes saved styles.
    - _Requirements: 18.1, 18.2, 18.3, 18.4, 18.5, 18.6, 18.7, 20.12_
    - Commit on `feat/on-device-v2`.

  - [ ] 10.3 Wire the applied style into the edit controller
    - Modify `mobile/lib/features/edit/edit_controller.dart`: `_plan` reads `appliedStyle.structure` to pass `leadSegmentIds` and `transitions` (when `transitionsOn`), and synthesizes `cut.trim`/`zoom.step` items; re-apply the style when new analysis, AI results or priorities arrive without a new undo step; restore the same state after reopening a project; single undo step for Apply, dimension toggles and Remove.
    - _Requirements: 15.2, 15.3, 15.7, 15.9, 15.10, 15.11, 16.5, 16.6, 17.1_
    - Commit on `feat/on-device-v2`.

  - [ ] 10.4 Implement StyleController
    - Create `mobile/lib/features/style/style_controller.dart` (Notifier family by projectId): single in-flight analysis, queue behind a running export, keep running when the user leaves the screen, "stopped, try again" after app restart, battery-below-15% and low-storage checks, cancel, retry, apply, save, remove, replace, waiting-for-analysis and waiting-for-connection states.
    - _Requirements: 15.3, 15.11, 16.1, 16.4, 17.4, 19.1, 19.2, 19.3, 19.4, 19.7, 19.8, 19.9, 19.10, 19.11, 20.5, 20.10_
    - Commit on `feat/on-device-v2`.

  - [ ]* 10.5 Write controller integration tests
    - Create `mobile/test/style/style_summary_integration_test.dart` (ProviderContainer pattern from `test/enhance_test.dart`): one undo step for Apply, new suggestions re-applied without an undo step, switch defaults, dimension on/off undo steps, Remove, replace, single-flight, export queueing, reopen restores the same Styled_Edit.
    - _Requirements: 15.3, 15.5, 15.6, 15.9, 15.10, 16.3, 16.5, 16.6, 17.1, 17.2, 17.4, 19.10, 19.11_
    - Commit on `feat/on-device-v2`.

  - [ ]* 10.6 Write saved-style and match-or-explain tests
    - Create `mobile/test/style/saved_styles_test.dart` (save/list/rename/delete, 50 cap, deletion on `removeAllProjects`, no server call) and `mobile/test/style/match_or_explain_test.dart`.
    - **Property 22: Every switched-on dimension matches within tolerance or is explained**
    - **Property 23: Styled duration equals the Automatic_Edit duration minus only the switched-on trims**
    - Example test: every subtitle and headline word of a Styled_Edit comes from the transcript or Hook_Caption.
    - **Validates: Requirements 18.1, 18.6, 18.7, 24.1, 24.2, 24.3**
    - Commit on `feat/on-device-v2`.

- [ ] 11. UI
  - [ ] 11.1 Build the reference picker flow
    - Create `mobile/lib/features/style/reference_picker_flow.dart`: length/file/no-links note, saved styles list above "Pick a new reference video", `file_picker` (video), probe-based length checks (5 to 180 s), free-storage check (100 MB), Rights_Confirmation, progress with stage and percentage updated each second, Cancel, Try again, and every Problem_Message from the design's error table (including battery below 15% and phone too warm).
    - _Requirements: 1.2, 1.3, 1.4, 2.1, 2.2, 2.3, 2.4, 2.5, 2.11, 3.1, 3.2, 18.3, 18.4, 19.1, 19.2, 19.3, 19.4, 20.5, 20.9, 20.10_
    - Commit on `feat/on-device-v2`.

  - [ ] 11.2 Build the shared-video entry screens
    - Create `mobile/lib/features/style/share_project_picker.dart` (projects with at least one video clip, newest first) and the Problem_Message screens for several videos, no eligible project and Link_Share, hooked to the routing from 9.3. After a project is chosen, continue in the picker flow from the length/file note, then the Rights_Confirmation.
    - _Requirements: 1.9, 1.10, 1.12, 1.13, 2.12_
    - Commit on `feat/on-device-v2`.

  - [ ] 11.3 Build the Style_Summary sheet
    - Create `mobile/lib/features/style/style_summary_sheet.dart`: one Plain_Language_Line per dimension (all ten) with status, reference and applied values, colour swatches, per-dimension switches (measured on, Not_Measured off and disabled), Not matched list, fixed note, duration comparison, copy-nothing statement, opening-habit statement, Beta label, Apply, Save style (name field), Remove style, Choose music action, Try again for Structure, waiting states (clip analysis, connection, busy with seconds, daily limit with reset time), transition kind shares.
    - _Requirements: 2.9, 3.5, 11.6, 11.7, 12.17, 13.9, 13.10, 13.13, 13.14, 14.8, 14.9, 14.10, 14.11, 15.3, 15.11, 16.1, 16.2, 16.3, 16.8, 16.9, 17.2, 19.7, 20.19, 21.3, 21.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 11.4 Add the editor entry point and new controls
    - Modify `mobile/lib/features/edit/editor_v2_screen.dart`: "Match a reference" chip (shown when the project has a video clip) with a Beta badge via `const bool kReferenceStyleBeta = true`, replaced by an applied-style chip that opens the summary in one tap. Add controls in the existing sheets for subtitle colours, Uppercase, words per chunk, punch-in strength, ducking depth, colour adjustment strength, transition mix and duration, a per-transition switch at each Shot_Boundary, the Hook_Line move switch and per-trim switches with the trimmed words.
    - _Requirements: 1.1, 12.16, 13.11, 15.4, 15.8, 16.4, 16.9, 26.3_
    - Commit on `feat/on-device-v2`.

  - [ ]* 11.5 Write widget tests
    - Create `mobile/test/style/reference_picker_flow_test.dart` and `mobile/test/style/style_summary_sheet_test.dart` with the fake engine: every Problem_Message branch, rights decline starts no analysis, summary switches and statuses for ten dimensions, Not matched list, entry point visibility, Beta badge.
    - _Requirements: 1.1, 2.1, 2.2, 2.3, 2.4, 2.5, 3.2, 14.8, 16.2, 16.3, 16.9_
    - Commit on `feat/on-device-v2`.

- [ ] 12. Checkpoint - full app
  - Mobile: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --output=none --set-exit-if-changed lib test integration_test test_driver`, `D:\flutter\bin\flutter.bat analyze` (no issues, infos count).
  - Backend: `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `.venv\Scripts\ruff.exe format --check .`, `.venv\Scripts\ruff.exe check .`, `.venv\Scripts\python.exe -m mypy app` in `backend`.
  - Build: `D:\flutter\bin\flutter.bat build apk --debug --dart-define=SF_API_BASE_URL=http://127.0.0.1:8000`.
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

- [ ] 13. Deployment
  - [ ] 13.1 Deploy the server code and migration to AWS Lightsail
    - Read `scripts/deploy-aws.ps1` and `docs` for the AWS deployment. Add `MAX_LINE_PRIORITIES_PER_DAY=5`, `AI_DAILY_SPEND_CAP_USD` and the Gemini cost setting to the server `.env` (owner sets the cap value before testers start). Run `scripts\deploy-aws.ps1` to ship the backend and apply migration `0009`. Verify `https://13-235-199-65.sslip.io/health/ready` answers and `POST /line-priorities-jobs` is reachable with a test user.
    - Needs owner: the owner's server access and the spend-cap value. If the script cannot run from this machine, record the exact command the owner must run and mark this task as handed off. Do not block other tasks.
    - _Requirements: 20.16, 20.20, 21.1, 21.2_
    - Commit any script or docs fixes on `feat/on-device-v2`.

  - [ ] 13.2 Build the release APK for the production server
    - Build: `D:\flutter\bin\flutter.bat build apk --release --dart-define=SF_API_BASE_URL=https://13-235-199-65.sslip.io` in `mobile`. Confirm the APK path and size, and that `kReferenceStyleBeta` is still `true`. Install on the Z Flip 4 with `adb -s R3CW30GYB4E install -r` when the phone is connected.
    - _Requirements: 26.1, 26.3_
    - Commit any fixes on `feat/on-device-v2`.

- [ ] 14. Load test, device accuracy, timing, battery and thermal
  - [ ] 14.1 Create the load test harness
    - Create `scripts/run-line-priorities-load-test.py` (modelled on `scripts/smoke_project_ai.py`): 100 dev-login test users with seeded finished clip jobs, 300 `POST /line-priorities-jobs` requests over one simulated day including a burst of 30 within 60 s, at least 30 real-Gemini requests and the rest on the stand-in provider with the measured latencies, polling for completion, sampling `docker stats` memory and `/health/ready` latency every 5 s. Output a JSON result and a markdown block for `docs/AI_EVALUATION.md`. It must refuse to run against the production host.
    - _Requirements: 21.4, 21.5, 21.6, 21.7, 21.8, 21.11_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.2 Run the load test against a staging server
    - Run the harness against a staging deployment of production size (one 2 GB instance with the API and Celery workers). Check: at least 95% of requests within 60 s, every request within 120 s or a retryable failure flag, no lost request, memory at most 1.6 GB, health check within 1 s. Write results, date and server size into `docs/AI_EVALUATION.md`.
    - Needs owner: a staging instance and a real Gemini key. If either is missing, record "load test not run" in `docs/AI_EVALUATION.md` and do not block other tasks.
    - _Requirements: 21.4, 21.5, 21.6, 21.7, 21.8, 21.11, 26.1_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.3 Create the synthetic reference fixture script
    - Create `scripts/make-style-fixtures.ps1` (ffmpeg): synthetic references with known cuts per second, punch-in zoom steps, drawtext subtitles for each of the 19 style categories (Uppercase, English and Hindi), headline, pictures, music bed (ducked and steady), known colour grades, Vertical and Landscape shapes, one fixture per Transition_Kind (dissolve, fade through black/white, zoom, slide/push, flash), a mixed-transition fixture, a hard-cuts-only fixture, and variants with another transition kind, animated text, a camera move and a sound effect. Write a `known.json` per fixture with the expected values.
    - _Requirements: 23.1, 23.2, 23.3, 23.17_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.4 Create the device accuracy test and run script
    - Create `mobile/integration_test/style_accuracy_test.dart` that calls `analyzeReference` on each fixture and compares with `known.json` using the Requirement 23 tolerances (shot length ±20%, Pace equal, punch-in ±0.15/±0.05, framing and face centre, every Subtitle_Feature and chosen style, subtitle position/size/colours, headline, picture rate and layout, music class and level, look measures, shape and duration, transition kind at least 90% and at most 5% of hard cuts misread, transition rates ±0.15 and durations ±0.1 s, Not_Matched_Items). Add the apply-and-export check: at least 5 references on 2 clip sets, export, re-measure, Matched dimensions within tolerance, existing export checks pass.
    - Create `scripts/run-style-accuracy.ps1` following the `scripts\run-*.ps1` pattern: install the debug APK on the Z Flip 4 (`adb -s R3CW30GYB4E`), push fixtures, run the test, pull results. Run it and record results in `docs/AI_EVALUATION.md`. Phone not connected: record "not run".
    - _Requirements: 23.4, 23.5, 23.6, 23.7, 23.8, 23.9, 23.10, 23.11, 23.12, 23.13, 23.14, 23.15, 23.16, 23.17, 24.7, 22.4_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.5 Add and run the transition preview-vs-export parity check
    - Create `mobile/integration_test/transition_parity_test.dart` (device-run): for each Transition_Kind build one Render_Plan, take the frame at each transition's midpoint from the preview path and from the export MP4, and assert at most 5% mean pixel difference. Create `scripts/run-transition-parity.ps1` (same pattern as the other run scripts), run it on the Z Flip 4 and record results in `docs/AI_EVALUATION.md`.
    - _Requirements: 12.13, 12.14, 24.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.6 Create and run the timing, memory, battery and thermal script on the Z Flip 4
    - Create `scripts/run-style-analysis-timing.ps1` (modelled on `scripts\run-enhance-timing.ps1`): run `analyzeReference` on a 60 s and a 180 s fixture on the Z Flip 4, three runs each from at least 50% battery. Report wall time (targets 45 s and 135 s), peak memory over baseline, temp storage (at most 50 MB), frame rate while analysing (at least 30 fps, via `FrameTiming`), battery drop from `dumpsys batterystats` (at most 3% and 8%) and the thermal status trace. Run it and record results in `docs/AI_EVALUATION.md`. Phone not connected: record "not run".
    - _Requirements: 20.1, 20.3, 20.4, 20.6, 20.8, 20.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.7 Repeat timing, memory and battery on the Reference_Low_End_Phone
    - Run `scripts\run-style-analysis-timing.ps1` on the 3 GB phone (targets 90 s and 270 s, memory at most 150 MB over baseline, at least 30 fps, battery limits as above), also check that Apply and each dimension switch update the preview within 1 second. Record the phone model and results in `docs/AI_EVALUATION.md`.
    - Needs owner: the owner names and connects the Reference_Low_End_Phone. Until then record "not run" and do not block other tasks; the Release_Gate stays blocked for that item.
    - _Requirements: 20.2, 20.3, 20.6, 15.4, 16.7, 26.1_
    - Commit on `feat/on-device-v2`.

  - [ ] 14.8 Run the human evaluation on the Evaluation_Set
    - Follow `docs/AI_EVALUATION.md`: run the analyzer on the owner's 20 real videos, compare with human labels (80% of values within tolerance, 80% subtitle style, 80% transition kind), run the 3-reviewer comparison (75% closer to the reference), the not-matched coverage check (80%) and the trims-make-sense check (80%). Record results, date, phones and app version.
    - Needs owner: the owner supplies or approves the 20 videos and the reviewers. Until then record the evaluation as "not run". The Beta label stays on and no other task is blocked.
    - _Requirements: 25.1, 25.2, 25.3, 25.4, 25.5, 25.6, 25.7, 25.8, 26.5, 26.6_
    - Commit results on `feat/on-device-v2`.

- [ ] 15. Release_Gate and docs
  - [ ] 15.1 Add the Release_Gate decision function and tests
    - Create `backend/app/services/release_gate.py::decide(checks)` over flags: all automated tests, Requirement 23 accuracy, Requirement 20 device targets on both phones, Requirement 21 load test, Requirement 25 evaluation passed, Evaluation_Set supplied. Returns gate-to-testers (with Beta) and gate-to-remove-Beta decisions. Create `backend/tests/test_release_gate.py` with each flag false in turn and the all-true case. It is not wired to flip anything.
    - _Requirements: 26.1, 26.2, 26.4, 26.5, 26.6_
    - Commit on `feat/on-device-v2`.

  - [ ] 15.2 Update architecture and API docs
    - Update `docs/ARCHITECTURE_V2.md` (Style_Analyzer as an on-device native responsibility, TransitionOverlay in the shared overlay effect, share entry point), `API_CONTRACT.md` (confirm `/line-priorities-jobs`, `AI_BUSY` with `retry_after_seconds`, `AI_DAILY_CAP`), `backend/.env.example` and the root `ARCHITECTURE.md` if it lists on-device modules.
    - _Requirements: 20.15, 21.2, 21.9_
    - Commit on `feat/on-device-v2`.

  - [ ] 15.3 Add the evaluation protocol and Release_Gate checklist
    - Add the "Match a reference" section to `docs/AI_EVALUATION.md`: Evaluation_Set coverage table (each Subtitle_Style, Transition_Kind, language, shape), label template, result tables for the Requirement 25 targets, reviewer instructions (at least 3 reviewers), sections for the load test, device timing/battery/thermal, synthetic accuracy and transition parity results, and the decision log (date, app version, results relied on). Add the Release_Gate items to `docs/RELEASE_CHECKLIST.md`, and state that `kReferenceStyleBeta` flips to `false` only after every Requirement 25 target passes.
    - _Requirements: 25.8, 26.1, 26.4, 26.5, 26.6, 26.7_
    - Commit on `feat/on-device-v2`.

- [ ] 16. Final checkpoint - everything green
  - Mobile: `D:\flutter\bin\flutter.bat test --timeout 120s`, `dart format --output=none --set-exit-if-changed lib test integration_test test_driver`, `D:\flutter\bin\flutter.bat analyze` (no issues, infos count).
  - Backend: `cmd /c ".venv\Scripts\python.exe -m pytest -q --no-header -p no:warnings"`, `.venv\Scripts\ruff.exe format --check .`, `.venv\Scripts\ruff.exe check .`, `.venv\Scripts\python.exe -m mypy app` in `backend`.
  - Build: `D:\flutter\bin\flutter.bat build apk --debug --dart-define=SF_API_BASE_URL=http://127.0.0.1:8000` and the release APK from 13.2.
  - Confirm the device and load results from section 14 are recorded, and list every "Needs owner" item still marked "not run".
  - Ensure all tests pass, ask the user if questions arise.
  - Commit any fixes on `feat/on-device-v2`.

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster MVP. Parent tasks are never optional.
- Commit rule: stay on branch `feat/on-device-v2`, stage only the files the task touched, and commit with author and committer "Mradul Tripathi" <mradul1900@gmail.com>. In PowerShell set `$env:GIT_AUTHOR_NAME='Mradul Tripathi'; $env:GIT_AUTHOR_EMAIL='mradul1900@gmail.com'; $env:GIT_COMMITTER_NAME='Mradul Tripathi'; $env:GIT_COMMITTER_EMAIL='mradul1900@gmail.com'` before `git commit`. Never change git config.
- Tooling on this machine: Flutter is `D:\flutter\bin\flutter.bat`; run tests with `--timeout 120s`; the CI format check is `dart format --output=none --set-exit-if-changed lib test integration_test test_driver`; `flutter analyze` must report no issues (infos count as issues). Backend commands use the venv at `backend\.venv` (ruff, `mypy app`, pytest).
- Dart edits must not add a UTF-8 BOM. The app SDK constraint is `^3.7.2`, so do not use null-aware map elements (`?key: value`).
- Tasks in the same wave of the dependency graph must stage their own files separately to avoid mixed commits.
- The Z Flip 4 is adb device `R3CW30GYB4E`. The production server is `https://13-235-199-65.sslip.io`.
- Property numbers refer to the Correctness Properties section of `design.md`. The design uses number 7 twice; this plan labels them "7 (headline)" and "7 (colour)".
- The human evaluation (14.8), the Reference_Low_End_Phone run (14.7), the staging load test (14.2) and the server deployment (13.1) need the owner. Missing owner input never blocks other tasks; record "not run" and keep the Beta label.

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
    { "id": 9, "tasks": ["2.8"] },
    { "id": 10, "tasks": ["2.9", "3.1"] },
    { "id": 11, "tasks": ["3.2", "3.3"] },
    { "id": 12, "tasks": ["3.4", "4.1"] },
    { "id": 13, "tasks": ["4.2", "4.3"] },
    { "id": 14, "tasks": ["4.4", "4.5"] },
    { "id": 15, "tasks": ["4.6"] },
    { "id": 16, "tasks": ["4.7"] },
    { "id": 17, "tasks": ["5"] },
    { "id": 18, "tasks": ["6.1", "7.1"] },
    { "id": 19, "tasks": ["6.2", "6.3", "7.2"] },
    { "id": 20, "tasks": ["6.4", "6.5", "7.3"] },
    { "id": 21, "tasks": ["6.6", "6.7", "7.4"] },
    { "id": 22, "tasks": ["6.8", "6.9", "7.5"] },
    { "id": 23, "tasks": ["6.10", "6.11"] },
    { "id": 24, "tasks": ["6.12"] },
    { "id": 25, "tasks": ["8"] },
    { "id": 26, "tasks": ["9.1"] },
    { "id": 27, "tasks": ["9.2", "9.3"] },
    { "id": 28, "tasks": ["9.4", "10.1", "10.2"] },
    { "id": 29, "tasks": ["10.3"] },
    { "id": 30, "tasks": ["10.4"] },
    { "id": 31, "tasks": ["10.5", "10.6"] },
    { "id": 32, "tasks": ["11.1", "11.3"] },
    { "id": 33, "tasks": ["11.2", "11.4"] },
    { "id": 34, "tasks": ["11.5"] },
    { "id": 35, "tasks": ["12"] },
    { "id": 36, "tasks": ["13.1"] },
    { "id": 37, "tasks": ["13.2", "14.1", "14.3"] },
    { "id": 38, "tasks": ["14.2", "14.4"] },
    { "id": 39, "tasks": ["14.5"] },
    { "id": 40, "tasks": ["14.6"] },
    { "id": 41, "tasks": ["14.7"] },
    { "id": 42, "tasks": ["14.8"] },
    { "id": 43, "tasks": ["15.1", "15.2", "15.3"] },
    { "id": 44, "tasks": ["16"] }
  ]
}
```
