# Design Document

## Overview

"Match a reference" adds one new flow to the existing editor: pick a video file, measure it on
the phone, show a summary with per-dimension switches, and apply the result as ordinary
`EditSettings` plus a small set of engine extensions. Nothing about the Automatic_Edit changes
for a project that never opens this flow.

The feature is four pieces of new code plus two incremental changes to code that exists today:

1. **Style_Analyzer** (new, on-device, Kotlin in `media_engine`): measures a Reference_Video and
   returns a `StyleProfile` to Dart. No network, no upload.
2. **Style_Applier** (new, Dart in `mobile/lib/features/style/`): turns a `StyleProfile` plus the
   project's own analysis/AI results into `EditSettings` changes, structure changes (hook move,
   length trims) and a `Style_Summary` view model.
3. **Line_Priorities** (new, one backend endpoint + Celery task, reusing the editorial AI
   pipeline's provider/quota/validation machinery): ranks transcript lines for the Structure
   dimension's trims.
4. **Saved styles** (new, Dart + Drift table): a named `StyleProfile` kept on the phone.

Incremental changes to existing code:

- `render_plan.dart` / `Plan.kt`: `OutputTimeline.segments` may now be a reordered permutation of
  clip time (today it is always clip-recording order), to place the Hook_Line first. Every
  function that maps clip time to output time (`timeOf`, `mapRange`, music ducking, speech
  ranges) already iterates `segments` as a list and does not assume monotonic clip order, so this
  is additive, not a rewrite — verified by reading `render_plan.dart` and `Plan.kt`/
  `PlanComposition.kt` (see Architecture decision 1 below).
- `edit_settings.dart`: new fields for the values the Style_Applier sets that have no control
  today (Req 14.8): subtitle text/highlight/box colour, Uppercase, punch-in strength, ducking
  depth, colour adjustment strength, plus `appliedStyle` (the undo-tracked applied-style record)
  and `lengthTrims`.

## Architecture

```mermaid
flowchart TD
    A[Editor: "Match a reference"] --> B{Saved style or new reference?}
    B -->|new reference| C[File picker, length/rights checks]
    C --> D[Style_Analyzer: on-device analysis]
    D --> E[StyleProfile]
    B -->|saved style| E
    E --> F[Style_Applier: map to EditSettings + structure plan]
    F --> G[Style_Summary sheet: per-dimension switches]
    G -->|Apply| H[EditorController.update: one undo step]
    G -->|Save style| I[SavedStylesStore: Drift table]
    H --> J[RenderPlan: same pipeline as Automatic_Edit]
    F -.needs ranks.-> K[Line_Priorities: POST /line-priorities-jobs]
    K --> L[Celery: run_line_priorities, reuses edit_brain provider+quota]
```

### Decision 1: reordering, not duplicating, segments for the hook move

`OutputTimeline` (`render_plan.dart`) is a flat `List<PlanSegment>`, each with `clipId`,
`srcStart/srcEnd`, `outStart`. `buildRenderPlan` builds this list by iterating `clips` in project
order and appending kept ranges in source order. Nothing downstream assumes the list is sorted by
`clipId` then `srcStart` — `timeOf`, `mapRange`, and `usedRanges` all do a linear scan matching on
`clipId`, and the Kotlin side (`PlanComposition.build`) builds its Media3 `EditedMediaItemSequence`
by walking `plan.segments` in list order, each with its own explicit `srcStartMs/srcEndMs`
clipping configuration — there is no code that re-derives order from `clipId`/`srcStart`.

This means the Structure dimension's Hook_Line move is implemented as: build the normal
kept-ranges segment list first (exactly as today), then **move the one segment (or run of
segments) that covers the Hook_Line's `Transcript_Line` span to the front of the list**, and
recompute each segment's `outStart` by re-walking the (now reordered) list accumulating duration.
Everything else — crop/zoom computation, `_toJson`, the native `Plan.kt` parser, `PlanComposition`
— is unchanged. This satisfies Req 12.3 ("moving the Hook_Line leaves duration unchanged") for
free: it is a pure permutation, so `sum(segment.length)` is invariant.

Overlays (subtitles, captions, images, music ducking) are positioned by `tl.timeOf`/`tl.mapRange`
against `clipId`+source-seconds, which still works correctly after reordering because those
functions look up segments by `clipId`, not by list position (Req 12.2).

### Decision 2: where Style_Analyzer code lives

All reference-video measurement is native Kotlin in `mobile/packages/media_engine`, alongside
`FaceFinder.kt`/`Probe.kt`, not Dart. Reasons: frame decoding, ML Kit face/text detection and PCM
audio analysis are already done there for the same reasons (bounded memory, hardware decoders,
cancellable coroutines); duplicating a decode pipeline in Dart would cost more memory on exactly
the 3 GB phones Req 19 budgets for. A new Pigeon method `analyzeReference(uri, options) ->
StyleMeasurement` is added; Dart (`StyleAnalyzer` in `features/style/`) calls it once, then builds
the `StyleProfile` (adding `Dimension_Status`, confidence-based Partly_Matched/Not_Measured
reasoning, and `Not_Matched_Item`s) in Dart, because that logic is policy (thresholds, Plain
Language text) that belongs with the rest of the editor's Dart business logic per the
architecture steering ("Edit logic lives in Dart").

### Decision 3: Line_Priorities reuses the editorial AI pipeline, not a new pipeline

`run_project_ai` / `edit_brain.py` already has the provider abstraction (Gemini/Ollama/mock),
quota enforcement (`app.services.quota.enforce`), retry/backoff, and line-grounding validation
patterns this needs. Line_Priorities is implemented as a sibling: a new `LinePriorityJob` model
(mirrors `ProjectAiJob`), a new small prompt/schema in `edit_brain.py` (`rank_lines`), and a new
`run_line_priorities` Celery task that takes the same `clip_job_ids` input as `run_project_ai`.
It is **not** folded into the existing `run_project_ai` response, because Line_Priorities is
requested only when the Structure dimension actually needs it (Req 19.10: "at most once per set
of clip analyses"), while `run_project_ai` always runs as part of the Automatic_Edit — coupling
them would mean every project pays the Line_Priorities cost even when "Match a reference" is
never opened.

## Components and Interfaces

### Native: `ReferenceAnalyzer.kt` (new)

```kotlin
// mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine/ReferenceAnalyzer.kt
internal object ReferenceAnalyzer {
    suspend fun run(context: Context, uri: Uri, taskId: String, tasks: TaskRegistry,
                     onProgress: (stage: String, Double) -> Unit): StyleMeasurement
}
```

Pigeon additions to `pigeon/messages.dart` (regenerate with the documented `dart run pigeon`
command):

```dart
class StyleMeasurement {
  StyleMeasurement({required this.durationS, required this.shapeClass, ...});
  double durationS;
  String shapeClass;          // vertical | portrait | square | landscape | other
  int shotCount;
  double avgShotLengthS;
  double? medianKeptPauseS;     // null: Not_Measured (no speech)
  double? punchInRate;          // null: no speaker found
  double? punchInStrength;
  String framingClass;          // fill | fit
  double? faceX, faceY;
  bool hasSubtitles;
  String? subtitleStyleCategory; // highlight | bold_white | boxed | minimal
  int? subtitleWordsPerChunk;
  int? subtitleTextColor, subtitleHighlightColor, subtitleBoxColor; // ARGB ints
  double? subtitleCentreX, subtitleCentreY, subtitleTextHeightFrac;
  bool? subtitleUppercase;
  String? subtitleScript;        // latin | devanagari | other | null (none found)
  bool hasHeadline;
  double? headlineDurationS;
  bool hasKeyPointText;
  double pictureRatePerMin;
  double? medianPictureOnScreenS;
  String? pictureLayout;         // full | card
  bool hasMusic;
  double? musicLevelDb;          // relative to speech
  String? musicDuckClass;        // ducked | steady
  double? musicDuckDepthDb;
  double brightness, contrast, saturation, warmth; // Look_Measures
  List<String> notMatchedKinds;  // transition | animated_text | camera_move | split_screen | sound_effect
  bool noFaceFound;
  bool noSpeechFound;
  bool noAudioTrack;
}

@HostApi()
abstract class MediaEngineHostApi {
  // ...existing methods...
  /// Measures a Reference_Video on the phone. Cancellable via [cancel] with [taskId].
  /// Throws FlutterError("REF_UNREADABLE"|"REF_NO_VIDEO_TRACK"|"REF_OUT_OF_MEMORY", ...).
  @async
  StyleMeasurement analyzeReference(String uri, String taskId);
}
```

Internally `ReferenceAnalyzer.run` composes four existing-pattern sub-measurers, each bounded and
cancellable like `AudioExtractor`/`FaceFinder`:

- **Shots** (`ShotDetector.kt`, new): decode at a fixed low frame rate (sample every ~0.2s via
  `MediaMetadataRetriever.getScaledFrameAtTime` at 320px long side, mirroring `FaceFinder`'s
  frame-sampling approach) and compute per-sample histogram distance; a jump above threshold is a
  Shot_Boundary. This single pass also classifies Fill vs Fit (bars: >5% uniform near-black/white
  margin along two opposite edges of the sampled frame) and detects split screens/camera moves
  (sustained partial-frame motion without a cut) for the Not_Matched list.
- **Faces** (`FaceFinder.kt`, reused as-is): already returns median face centre/size; reused
  across more samples (clip length / 0.5s, capped) to additionally compute Punch_In_Rate/Strength
  by comparing consecutive Speaker_Shots' face heights.
- **Audio** (`AudioExtractor.kt` pipeline extended): decode PCM, run the same speech/pause energy
  heuristic used server-side conceptually but locally and coarsely (RMS envelope + a fixed
  silence threshold) to get Kept_Pause median, and a simple band-energy heuristic to detect
  background music presence/ducking (speech-band energy vs. non-speech-band energy correlation
  with the speech envelope).
- **On-screen text** (`TextRegionDetector.kt`, new, ML Kit Text Recognition v2, already a
  candidate dependency family alongside the existing ML Kit face model): per sampled frame, find
  text blocks; classify as subtitle-like (changes every ≤2s, lower-frame region) vs headline-like
  (static ≥1.5s, upper two-thirds, within first 3s). Colour sampled from the bitmap pixels under
  detected text glyphs (median of non-background pixels) using the same bitmap already decoded
  for shot sampling, so no extra decode pass.

All sub-measurers share one decode pass over shot-sampled frames where possible (shots, framing,
on-screen text all read the same low-res frame stream); the audio pass is a second, independent
stream. This keeps peak memory low: one video decoder + one audio decoder at a time, frames
recycled immediately (mirrors `FaceFinder.frame()` discipline of `bmp.recycle()`).

### Dart: `features/style/` (new module, modelled on `features/enhance/`)

```
mobile/lib/features/style/
  style_profile.dart        // StyleProfile, DimensionStatus, NotMatchedItem, JSON codec v1
  style_analyzer.dart       // calls mediaEngine.analyzeReference, builds StyleProfile + thresholds
  style_applier.dart        // StyleProfile + EditorState -> EditSettings diff, pure functions
  structure_planner.dart    // hook move + length trims -> segment reorder/removal instructions
  line_priorities_api.dart  // POST/GET /line-priorities-jobs (mirrors clip_jobs_api.dart)
  saved_styles.dart         // SavedStylesStore (Drift table SavedStyles)
  style_controller.dart     // Notifier family by projectId: orchestrates the whole flow, undo
  style_summary_sheet.dart  // UI: per-dimension switches, Not_Matched list, Apply/Save/Remove
  reference_picker_flow.dart // UI: length/rights checks, file picker, progress, cancel/retry
```

**`StyleProfile`** (`style_profile.dart`): one record per dimension (`PacingStyle`,
`ZoomFramingStyle`, `SubtitleLookStyle`, `HeadlineStyle`, `PicturesStyle`, `MusicStyle`,
`ColourLookStyle`, `FormatStyle`, `StructureStyle`), each carrying its measured values and a
`DimensionStatus status` (`matched | partlyMatched(reason) | notMeasured(reason)`), plus
top-level `List<NotMatchedItem>`, `schemaVersion`, `analyzedAt`, `name`. Mirrors the
`EditSettings` pattern: `fromJson`/`toJson` with per-field fallbacks to the schema's defaults so
older/missing fields degrade to `notMeasured` (Req 20.9), `==`/`hashCode` via the same
stringify-map trick `EditSettings` uses (needed for the round-trip and idempotence property
tests), and a `StyleProfile.fromMeasurement(StyleMeasurement, {required bool hasOwnMusic, ...})`
factory containing all the Req 4-11 thresholds (see Data Models below) as named constants.

**`style_applier.dart`** exposes pure functions, one per dimension, each `EditSettings
old) -> EditSettings`, composed by `applyStyle(StyleProfile p, EditSettings old, {required
Set<String> onDimensions}) -> EditSettings` — a pure function with no Riverpod/IO dependency, so
it is directly property-testable (Req 16.5-16.7). Each per-dimension function is independently
testable and independently switchable, matching the Style_Summary's per-dimension switches
(Req 15.2, 15.5, 15.6): toggling one dimension off calls only that dimension's inverse (restore
from `PreStyleSettings`), not a full re-derivation, which is what makes Req 16.7's round-trip
property true by construction rather than by coincidence.

**`structure_planner.dart`** is the one dimension that cannot be expressed as an `EditSettings`
field alone, because it changes segment order and removes whole `Transcript_Line`s. It computes:

```dart
class StructurePlan {
  const StructurePlan({required this.hookMoveOn, required this.trims});
  final bool hookMoveOn;
  final List<LengthTrim> trims; // each: lineIndices, clipId+span, switchable on/off
}
```

stored inside `EditSettings.appliedStyle` (see Data Models) so it survives undo/redo and
persistence like every other setting, and consumed by `edit_controller.dart`'s `_plan` method,
which is extended to reorder/drop segments per the `StructurePlan` *before* calling
`buildRenderPlan` — concretely, by reordering the `clips` list's effective suggestion set: cut.*
items are synthesized for each trimmed `Transcript_Line` span (same shape as existing AI
`cut.offtopic` items, so no new engine-side concept is needed — Length_Trims are implemented as
ordinary switchable cut suggestions with `kind: 'cut.trim'`), and the Hook_Line move is implemented
as a new `buildRenderPlan` parameter `List<String>? leadSegmentIds` consumed by a small
post-processing step that moves matching segments to the front and recomputes `outStart` (see
Decision 1).

### Mapping table: StyleProfile dimension → EditSettings / plan effect

| Dimension | Applier target | Notes |
|---|---|---|
| Pacing | `pace` | nearest `Pace.keepS` to measured median Kept_Pause (Req 4.3) |
| Pacing+Zoom (punch-in rate) | synthesizes extra `cut.*`-adjacent `zoom.step` suggestions at word boundaries | new item kind `zoom.step`, placed by `structure_planner` word-boundary search (Req 4.4-4.6) |
| Zoom_And_Framing | `autoZoom`, new `punchInStrength` (zoom clamp 1.05-1.40), `reframe`, project output preset (`keepsOriginalFrame`), `faces` override | Req 5.5-5.9 |
| Subtitle_Look | `subtitles`, `subtitleStyle`, new `subtitleWordsPerChunk`, new `subtitleTextColor/highlightColor/boxColor`, new `subtitleUppercase`, `subtitleX/Y/Scale` | Req 6.9-6.14 |
| Headline | `captions` (key-point on/off), hook caption duration (new `hookCaptionDurationS` on the synthesized hook caption item), via existing `caption` item with `hook: true` | Req 7.4-7.6 |
| Pictures | `images`, per-item `overrides` to switch on N moments spaced for max min-gap, `imagePicks[...].layout` | Req 8.4-8.7 |
| Music | `music`, `musicVolume`, new `musicDuckDepthDb` | Req 9.4-9.7 |
| Colour_Look | `light`, `lightStrength`, new `colourAdjustStrength` (feeds a new native `warmth/contrast/saturation` triple — see Data Models) | Req 10.2-10.4 |
| Format | project `outputPreset` | Req 11.3-11.4 (project-level, not EditSettings; handled by `StyleApplier` calling the existing `localProjectsRepo.setPreset`) |
| Structure | `appliedStyle.structure` (`StructurePlan`) | Req 12 |

### Backend: Line_Priorities

New files, mirroring `project_ai.py` / `clip_tasks.py::run_project_ai`:

- `backend/app/api/v1/line_priorities.py`: `POST /line-priorities-jobs` (same body shape as
  `ProjectAiCreate`: `client_project_id`, `clip_job_ids`), `GET /line-priorities-jobs/{id}`.
  Calls `enforce(db, LinePriorityJob, user.id, max_active=settings.max_active_line_priorities,
  max_per_day=settings.max_line_priorities_per_day, what="style match rankings")` — a **separate**
  quota bucket from `max_project_ai_per_day` so Structure-dimension usage cannot crowd out normal
  editorial AI, but both still roll up into the daily spend cap check described below.
- `backend/app/db/models.py`: `LinePriorityJob` table, identical shape to `ProjectAiJob`
  (`id, owner_id, client_project_id, clip_job_ids, status, stage, progress, message, error_code,
  result, provenance, created_at, updated_at, completed_at, expires_at`). Migration `0009`.
- `backend/app/ai/edit_brain.py`: add `rank_lines(lines: list[Line]) -> dict` to each provider
  (Gemini/Ollama/mock) with its own short schema (`{"priorities": [{"line": int, "priority":
  float 0..1}]}`) and a `validate_priorities(raw, lines)` that **requires exactly one priority
  per line** (Req 19.13) — lines missing from the model's output get priority `0.5` (safe
  default: no line is specially protected or specially targeted by omission) and the validator
  reports if the whole response is unusable (triggers `AI_INVALID_OUTPUT`).
- `backend/app/workers/clip_tasks.py`: add `run_line_priorities` Celery task, same control flow
  as `run_project_ai` (read lines from the same `clip_job_ids`' transcripts, call the brain,
  validate, store `result = {"version": 1, "priorities": {"<line>": 0.0..1.0, ...}}`).
- **Daily spend cap** (Req 19.12, decision 4 in requirements): `app/config.py` gets
  `ai_daily_spend_cap_usd: float` and a per-provider-call cost estimate constant
  (`gemini_cost_per_call_usd`). A new `app/services/spend.py::check_daily_cap(db)` sums today's
  completed `ProjectAiJob` + `LinePriorityJob` rows' estimated cost (count × per-call estimate;
  exact token-based costing is out of scope for v1 per the "first-version targets" note in
  requirements decision 12) and raises `429 AI_DAILY_CAP` before enqueueing either job type. Both
  `project_ai.py` and `line_priorities.py` call it.
- **Reuse, not fork, of quota accounting**: `enforce()` is unchanged; `check_daily_cap` is an
  additional, independent check layered in front of both endpoints, so existing `project_ai`
  behavior and its tests (`test_ai_providers.py` etc.) are unaffected unless the cap is hit.

### UI

- **Entry point**: a new chip/button in `editor_v2_screen.dart`'s existing top action row
  (alongside Undo/Redo, `_ChipRow`), "Match a reference", enabled `WHERE a project has at least
  one video clip` (Req 1.1) — reuses the existing `analysed`/`clips.isNotEmpty` state already on
  `EditorState`.
- **`reference_picker_flow.dart`**: length/rights note screen → `file_picker` (video type filter,
  same package already used elsewhere) → upload-free local read via `MediaEngine.probe`-style
  duration check → Rights_Confirmation dialog → progress screen (stage text + percentage from
  `analyzeReference`'s progress callback, mirroring `EnhancedClip`'s progress pattern in
  `enhance_controller.dart`) with Cancel (maps to `tasks.cancel(taskId)`, same mechanism as
  `AudioExtractor`/`Exporter`) and Try again.
- **`style_summary_sheet.dart`**: a `showModalBottomSheet` sheet (same idiom as
  `sheets.dart`'s `_CutsSheet` et al.), one row per Style_Dimension with its Plain_Language_Line,
  reference/applied values, a switch, a Not_Matched list section, a fixed note, and Apply / Save
  style / Remove style actions. Reachable with one tap from the editor once a style is applied
  (Req 15.4) via a persistent chip replacing "Match a reference" while `appliedStyle != null`.
- **Saved styles list**: shown in `reference_picker_flow.dart`'s first screen, newest first,
  above "Pick a new reference video" (Req 17.3).
- **Beta label**: a static `Beta` badge on the entry-point chip, driven by a compile-time/remote
  config flag (not per-measurement) since Req 23.8's exit criterion is evaluated by the team, not
  computed at runtime; implemented as a single `const bool kReferenceStyleBeta = true;` flipped
  manually when Req 23 passes, documented in `docs/AI_EVALUATION.md` per Req 23.7.

## Data Models

### `StyleProfile` JSON (schema v1), written by `StyleProfilePrinter`, read by `StyleProfileParser`

```jsonc
{
  "schema_version": 1,
  "name": "My reference style",
  "analyzed_at": "2026-01-15T10:00:00Z",
  "pacing": {"status": "matched", "avg_shot_length_s": 2.1, "median_kept_pause_s": 0.18, "pace": "tight"},
  "zoom_framing": {"status": "matched", "punch_in_rate": 0.6, "punch_in_strength": 1.18,
                    "framing_class": "fill", "face_x": 0.5, "face_y": 0.38},
  "subtitle_look": {"status": "matched", "has_subtitles": true, "style_category": "highlight",
                     "words_per_chunk": 2, "text_color": 4294967295, "highlight_color": 4294956875,
                     "box_color": 0, "centre_x": 0.5, "centre_y": 0.72, "text_height_frac": 0.045,
                     "uppercase": false, "script": "latin"},
  "headline": {"status": "matched", "has_headline": true, "duration_s": 2.4, "has_key_point_text": true},
  "pictures": {"status": "matched", "rate_per_min": 3.0, "median_on_screen_s": 3.2, "layout": "full"},
  "music": {"status": "partly_matched", "reason": "No music track in this project",
             "has_music": true, "level_db": -14.0, "duck_class": "ducked", "duck_depth_db": 12.0},
  "colour_look": {"status": "matched", "brightness": 0.52, "contrast": 0.21, "saturation": 0.4, "warmth": 0.03},
  "format": {"status": "matched", "shape_class": "vertical", "duration_s": 42.0},
  "structure": {"status": "matched", "has_hook_line": true},
  "not_matched": [{"kind": "transition", "count": 3, "reason": "3 transitions other than hard cuts were found"}],
  "schema_notes": []
}
```

Printer writes keys in this fixed order (Req 20.6). Parser rules (Req 20.7-20.10):
- Unknown/missing keys → that dimension's status becomes `not_measured` with reason "added in a
  later app version" (forward migration path, Req 20.9), rather than failing the whole parse.
- A value outside its documented range (e.g. `words_per_chunk` outside 1-6) → `ParseError` naming
  the field (Req 20.8); this is enforced once, in the parser, not re-validated by callers.
- `schema_version` greater than the app's known version (`1`) → `ParseError("NEWER_APP_REQUIRED",
  ...)` (Req 20.10).
- `StyleProfile == StyleProfile` compares every field (same stringify-map approach as
  `EditSettings`), which is what the round-trip property (Req 20.11) tests against.

### `EditSettings` additions (new fields, all with defaults that reproduce today's behaviour,
satisfying Req 20.2)

```dart
// New fields on EditSettings:
final int subtitleWordsPerChunk;      // default 3 (today's maxWords in subtitleChunks)
final bool subtitleUppercase;         // default false
final int? subtitleTextColor;         // default null -> white (today's hardcoded white)
final int? subtitleHighlightColor;    // default null -> yellow 0xFFFFD43B
final int? subtitleBoxColor;          // default null -> black box
final double punchInStrength;         // default 1.12 (today's PlanSettings.zoomIn default)
final double musicDuckDepthDb;        // default 18 (today's MusicChoice.duckDb default)
final double colourAdjustStrength;    // default 0 (no warmth/contrast/saturation change)
final AppliedStyle? appliedStyle;     // null = no style applied
```

`AppliedStyle` (new class in `style_profile.dart`, nested in `EditSettings` JSON under
`applied_style`):

```dart
@immutable
class AppliedStyle {
  const AppliedStyle({
    required this.profileName,
    required this.onDimensions,       // Set<String> of switched-on dimension keys
    required this.preStyleSettings,   // Map<String, dynamic> - the EditSettings.toJson() snapshot
                                       // from just before this style was applied (Req "Pre_Style_Settings")
    required this.structure,          // StructurePlan
  });
}

class LengthTrim {
  const LengthTrim({required this.id, required this.clipId, required this.lineIndices,
                     required this.start, required this.end, this.on = true});
  // Rendered as a synthesized EditItem(kind: 'cut.trim', ...) by structure_planner,
  // switchable through the existing `overrides` map exactly like any other cut item (Req 12.11).
}
```

Storing the full `preStyleSettings` JSON snapshot (rather than a diff) makes "Remove style" (Req
16.2) and the undo/redo round-trip (Req 16.5) trivial and exactly correct: removing a style is
`EditSettings.fromJson(appliedStyle!.preStyleSettings).copyWith(<fields the user changed since>)`
— the "keep changes made after applying to settings the style didn't change" requirement (Req
16.3) is satisfied by computing a 3-way merge: for every top-level field, if `current == asAppliedByStyle`,
revert to `preStyleSettings`'s value; otherwise keep `current`'s value (the user touched it since).
This is implemented once in `style_applier.dart::removeStyle` and is the function the round-trip
and idempotence property tests target directly.

### `SavedStyles` Drift table (new, migration to `schemaVersion = 4`)

```dart
@DataClassName('SavedStyleRow')
class SavedStyles extends Table {
  TextColumn get id => text()();
  TextColumn get name => text().withLength(min: 1, max: 40)();
  TextColumn get profileJson => text()();   // StyleProfile.toJson(), schema-versioned
  DateTimeColumn get createdAt => dateTime()();
  @override
  Set<Column> get primaryKey => {id};
}
```

No foreign key to `Projects` (Saved_Styles are reusable across projects, per Req 17.4). Deleted
in `DeviceStorage.removeAllProjects()` (Req 17.7) — one extra `await db.delete(db.savedStyles).go()`
line. The 50-style cap (Req 17.6) is enforced in `SavedStylesStore.save()` before insert, mirroring
`enforce()`'s style of check (count query, then a user-facing message) but purely local (no HTTP).

### `LinePriorityJob` (backend, mirrors `ProjectAiJob` exactly except `result` shape):
`result: {"version": 1, "priorities": {"<line_index>": <float 0..1>}}`.

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of
a system — essentially, a formal statement about what the system should do. Properties serve as
the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Prework

<details><summary>Acceptance criteria testability prework (used to derive the properties below)</summary>

Requirements 1-3, 13, 15, 17-19, 23 are almost entirely UI/flow/infra (file picking, dialogs,
progress text, evaluation-set human review, server quota wiring) — classified EXAMPLE, SMOKE or
INTEGRATION, not PROPERTY, per the workflow's PBT-applicability rules. Requirements 4-12, 14, 16,
20-22 contain the pure-function logic (measurement-to-settings mapping, JSON codecs, timeline
reordering, undo semantics) that is genuinely property-testable. Full criterion-by-criterion
classification:

- 4.3 Pace nearest to measured pause → PROPERTY (pure function of a float).
- 4.4-4.6 Framing changes added until shot-length ratio or no boundary remains; invariant that
  removing them restores duration → PROPERTY (4.6 is explicitly an invariant in the requirement
  text) + EDGE_CASE (no valid word boundary exists).
- 5.5-5.9 Punch-in rate/strength/framing/face-centre mapping → PROPERTY, each a pure numeric
  mapping with documented clamps.
- 6.9-6.14, 16 Subtitle mapping (on/off, category, words-per-chunk clamp, colours, uppercase,
  position/scale clamp, applies to dubbed subtitles too) → PROPERTY (clamps are the interesting
  part — EDGE_CASE for out-of-range inputs).
- 7.4-7.6 Headline duration clamp, on/off, key-point on/off → PROPERTY.
- 8.4-8.8 Picture count/spacing/layout/duration mapping → PROPERTY (the "longest shortest gap"
  spacing rule is the kind of combinatorial logic 100 random inputs will stress well).
- 9.4-9.7 Music volume/ducking mapping and on/off → PROPERTY.
- 10.2-10.4 Colour adjustment: 10.3 is explicitly "metamorphic property" in the requirement text →
  PROPERTY. 10.4's clamps → PROPERTY.
- 11.3-11.4 Format mapping → EXAMPLE (small, enumerable set: 5 shape classes × 2 preset states);
  not worth 100 random iterations over a 5-value enum, but the mapping table is still unit-tested.
- 12.1-12.8 Hook move + length trims → PROPERTY. 12.3 ("moving the Hook_Line leaves duration
  unchanged") and 12.6-12.8 (whole-line trims only, hook excluded, 60% cap) are explicit
  invariants in the requirement text.
- 14.1, 14.5-14.9 Style_Applier purity, override preservation, Not_Measured passthrough → PROPERTY.
- 16.5-16.7 Apply/remove round trip, idempotence, dimension on/off round trip → PROPERTY (all
  three are explicitly named as properties/invariants in the requirement text).
- 20.1, 20.2, 20.11, 20.12 Render-plan-unchanged-without-style, old-settings-defaults, StyleProfile
  JSON round trip, EditSettings JSON round trip → PROPERTY (20.11/20.12 explicitly named).
- 21.2-21.12 Measurement accuracy against known synthetic values → PROPERTY (this is the
  textbook "optimized implementation vs. known ground truth" / model-based-testing pattern), but
  requires building Synthetic_References with ffmpeg — more an integration/accuracy-harness test
  than a pure in-process PBT; still expressed as "for all synthetic references, measured value
  within tolerance of known value", so it is written as a property but run against a small,
  checked-in corpus of generated videos rather than 100 purely-random in-memory inputs (cost:
  video decoding is not free — see the Testing Strategy's hybrid note).
- 22.1-22.5 "Match or explain" over the applied Render_Plan/EditSettings → PROPERTY, composing
  the per-dimension properties above plus new invariants (every subtitle/headline word traceable
  to the transcript or Hook_Caption; duration equals Automatic_Edit minus trimmed time; trims
  land on line boundaries and exclude the hook).

</details>

### Reflection on redundant properties

Several prework candidates collapse:

- 12.3 (hook move preserves duration) is subsumed by the general reordering invariant proved by
  Decision 1: reordering a list never changes the sum of its elements' lengths. Stated once
  below (segment-reordering property), it is not restated per-trim.
- 6.11 (words-per-chunk clamp) and 6.14 (position/scale clamp) and 7.4 (headline duration clamp)
  and 5.6 (punch-in strength clamp) and 10.4 (colour clamp) are all instances of the same shape
  ("applied value is always within the documented range regardless of measured input") — kept as
  five separate properties below (the clamp properties) because they validate different
  requirements and different fields, but implemented with one shared property-test helper
  (`expectClamped(applyFn, field, min, max)`) to avoid five near-duplicate test bodies.
- 16.5 (apply-then-remove round trip) and 16.6 (idempotence) and 16.7 (dimension on/off round
  trip) are kept distinct: round-trip and idempotence are different algebraic properties (one is
  "f⁻¹(f(x)) = x", the other is "f(f(x)) = f(x)") even though both exercise `applyStyle`/
  `removeStyle`, and 16.7 exercises per-dimension toggling rather than whole-profile apply/remove.
- 14.5 (keep user-set overrides) and 14.6 (leave Not_Measured dimensions unchanged) are kept
  separate: they are different inputs (an override map vs. a dimension status) to the same
  function, each independently falsifiable.
- 20.11 and 20.12 (StyleProfile and EditSettings JSON round trips) are kept separate because they
  are different types with independent codecs; a bug in one does not imply a bug in the other.

### Property 1: Pacing maps to the nearest Pace

*For any* measured median Kept_Pause length (0 to 5 seconds), applying the Pacing dimension sets
`pace` to the `Pace` enum value whose `keepS` is closest to the measured length, with ties broken
toward the tighter pace.

**Validates: Requirements 4.3**

### Property 2: Added framing changes never shrink the duration

*For any* `StyleProfile` with `punchInRate > 0` and any clip set, applying the Zoom_And_Framing
and Pacing dimensions together adds zero or more `zoom.step` items such that (a) every added item
sits at least 0.8s from every other Shot_Boundary and (b) removing every added item from the
resulting `EditSettings` reproduces exactly the duration of the edit before they were added.

**Validates: Requirements 4.4, 4.5, 4.6**

### Property 3: Punch-in strength is always clamped to 1.05-1.40

*For any* measured `punchInStrength` value, however far outside 1.05-1.40, the applied
`punchInStrength` field is within `[1.05, 1.40]`, and equals the measured value when it already
falls in that range.

**Validates: Requirements 5.6**

### Property 4: Subtitle words-per-chunk is always clamped to 1-6

*For any* measured `wordsPerChunk` value, the applied `subtitleWordsPerChunk` is within `[1, 6]`
and matches the measured value when already in range, and it is applied identically to original
and dubbed subtitle chunk lists.

**Validates: Requirements 6.11, 6.16**

### Property 5: Subtitle position and scale are always clamped

*For any* measured subtitle centre and text height, the applied `subtitleX` is within `[0.2,
0.8]`, `subtitleY` within `[0.1, 0.95]`, and `subtitleScale` within `[0.6, 1.8]`.

**Validates: Requirements 6.14**

### Property 6: Headline duration is always clamped to 1.5-6 seconds

*For any* measured Headline duration, the applied hook caption's on-screen duration is within
`[1.5, 6]` seconds.

**Validates: Requirements 7.4**

### Property 7: Colour adjustments are always within bounds and never move away from the reference

*For any* `Raw_Clip` and `StyleProfile`, applying the Colour_Look dimension produces a brightness
adjustment within ±0.15, a contrast adjustment within ±25%, a saturation adjustment within ±30%
and a warmth adjustment within ±0.10, and — for every one of those four measures — the clip's
value after adjustment is no farther from the Reference_Video's measured value than the clip's
value was before adjustment (metamorphic property).

**Validates: Requirements 10.3, 10.4**

### Property 8: Picture spacing maximizes the minimum gap

*For any* set of candidate picture moments and any target count N (0 ≤ N ≤ candidate count),
switching on N of them via the Pictures dimension never produces a smaller minimum gap between
consecutive switched-on moments than any other choice of N candidates — and exactly N moments
(or all candidates, if fewer exist) end up switched on.

**Validates: Requirements 8.4, 8.5**

### Property 9: Reordering segments for the hook never changes total duration

*For any* list of kept segments and any choice of a contiguous sub-run to move to the front, the
sum of segment lengths before and after the move is identical, and every segment's `clipId` and
`length` is unchanged (only `outStart` changes).

**Validates: Requirements 12.3**

### Property 10: Length trims only remove whole transcript lines, never the hook, and stop at the 60% cap

*For any* set of `Transcript_Line`s with priorities and a target reduction, the trims chosen by
the Structure dimension (a) each start and end exactly at a `Transcript_Line` boundary, (b) never
include the Hook_Line's line index, (c) are chosen in ascending priority order, and (d) stop
being added once the trims chosen so far would remove more than 60% of the speech duration the
edit kept before trimming.

**Validates: Requirements 12.5, 12.6, 12.7, 12.8**

### Property 11: Applying a style preserves every override the user set before applying

*For any* `EditSettings` with a non-empty `overrides` map and any `StyleProfile`, applying the
style yields `EditSettings` whose `overrides` map is unchanged (same keys, same values) unless
the applied dimension explicitly recomputes that exact item id.

**Validates: Requirements 14.5**

### Property 12: A Not_Measured dimension never changes settings

*For any* `EditSettings` and any `StyleProfile` dimension whose status is `notMeasured`, applying
that dimension (whether alone or as part of applying the whole profile) returns `EditSettings`
identical to the input for every field that dimension would otherwise touch.

**Validates: Requirements 14.6**

### Property 13: Apply then remove with no change in between restores the original settings exactly

*For any* `EditSettings` and any `StyleProfile`, calling `applyStyle` and then immediately
`removeStyle` with no other change in between produces `EditSettings` equal to the original
(round-trip property).

**Validates: Requirements 16.5**

### Property 14: Applying the same style profile twice is the same as applying it once

*For any* `EditSettings` and any `StyleProfile`, applying the profile to the result of already
having applied it produces `EditSettings` equal to applying it once (idempotence).

**Validates: Requirements 16.6**

### Property 15: Switching a dimension off then on again restores that dimension's settings

*For any* applied `StyleProfile` and any one of its dimensions, switching that dimension off and
then on again (with no other change in between) produces `EditSettings` equal to the state before
the toggle (round-trip property).

**Validates: Requirements 16.7**

### Property 16: A project without an applied style builds the same render plan as before this feature

*For any* clips, analysis results and `EditSettings` with `appliedStyle == null`, the `RenderPlan`
JSON produced is byte-for-byte identical to the plan produced by the pre-feature `buildRenderPlan`
call with the same inputs (no new fields leak into the JSON when no style is applied).

**Validates: Requirements 20.1**

### Property 17: StyleProfile JSON round-trips through the printer and parser

*For any* valid `StyleProfile`, parsing the JSON written by the printer yields a `StyleProfile`
equal to the original.

**Validates: Requirements 20.11**

### Property 18: EditSettings JSON round-trips including every new field

*For any* `EditSettings` that uses the new fields (subtitle colours, uppercase, punch-in
strength, ducking depth, colour strength, applied style with length trims), reading the saved
JSON back gives an `EditSettings` equal to the original.

**Validates: Requirements 20.12**

### Property 19: Every switched-on dimension matches within tolerance or is explained

*For any* `StyleProfile` and `Raw_Clips`, after applying every switched-on dimension, each
dimension's effect measured back out of the resulting `RenderPlan`/`EditSettings` is within the
Requirement 21 tolerance of the `StyleProfile`'s measured value, or that dimension's
`DimensionStatus` is `partlyMatched` with a non-empty reason ("match or explain" property).

**Validates: Requirements 22.1**

### Property 20: Styled duration equals the Automatic_Edit duration minus only the switched-on trims

*For any* `StyleProfile` and `Raw_Clips`, the Styled_Edit's duration equals the duration of the
Automatic_Edit built with the same Pace and cut switches, minus exactly the speech time removed
by the Length_Trims that are switched on.

**Validates: Requirements 22.3**

## Error Handling

Every check in Requirements 1-3 maps to one `Problem_Message`-producing branch in
`reference_picker_flow.dart`, implemented as a sealed result type rather than exceptions (so the
UI layer never needs a try/catch around the analysis call):

```dart
sealed class ReferenceCheckResult {}
class ReferenceOk extends ReferenceCheckResult { final Uri file; }
class ReferenceProblem extends ReferenceCheckResult {
  final String code; // UNREADABLE | NO_VIDEO_TRACK | TOO_LONG | TOO_SHORT | NO_ACCESS | NO_SPACE
  final String message; // Plain_Language_Line, built with the actual length/limit interpolated
}
```

| Requirement | Trigger | Handling |
|---|---|---|
| 2.1 | `MediaEngineHostApi.probe`/`analyzeReference` throws `REF_UNREADABLE` | Problem_Message + "pick another video" |
| 2.2 | Probe reports no video track | Problem_Message "this file has no picture" |
| 2.3/2.4 | Duration outside 5-180s (checked from `probe` before `analyzeReference` ever runs, so no analysis starts) | Problem_Message with actual length + limit |
| 2.5 | `SecurityException`/permission denial on read | Problem_Message "pick the file again" |
| 2.6 | `StyleMeasurement.noAudioTrack` | `PacingStyle`/`MusicStyle` → `notMeasured("no sound")` |
| 2.7 | `StyleMeasurement.noSpeechFound` | Kept_Pause + ducking → `notMeasured("no speech found")` |
| 2.8 | `StyleMeasurement.noFaceFound` | `ZoomFramingStyle` → `notMeasured("no speaker's face found")` |
| 2.9 | reference shape ≠ project output shape | `FormatStyle` names both shapes; Style_Summary shows the handling rule from the Format mapping table |
| 2.10 | HDR reference | `ReferenceAnalyzer` tone-maps sampled frames to SDR before colour measurement (same `Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL` concept already used in `PlanComposition`, applied to the sampling decoder) |
| 2.11 | every dimension ends up `notMeasured` | Problem_Message "this video cannot be used as a reference" + reasons; `StyleController` never writes an `AppliedStyle` |
| 3.2 | user declines Rights_Confirmation | flow closes, no `analyzeReference` call is ever made |
| 3.6 | analysis finishes/fails/cancels | `ReferenceAnalyzer.run`'s `finally` block deletes its temp dir (mirrors `EnhanceController`'s upload-cut cleanup pattern) |
| 18.2 | user taps Cancel | `tasks.cancel(taskId)` (existing `TaskRegistry` mechanism); coroutine cancellation is cooperative and checked between frame samples, matching `AudioExtractor`'s existing cancellation granularity |
| 18.3/18.4 | analysis throws | Problem_Message with reason + "Try again" re-runs `analyzeReference` from scratch (no partial state is resumed, since the native call is a single bounded suspend function, not a resumable job like clip analysis) |
| 18.9 | app closed mid-analysis | nothing persisted mid-flight by design (no DB row is written until the profile is fully built), so on reopen the flow simply isn't resumed and the entry point shows its normal state — equivalent to "shown as stopped" since there is nothing to show as running |
| 18.10/18.11 | analysis requested during export, or a second analysis requested | `StyleController` serializes with a single in-flight `Future?` guard, matching `EditorController`'s single-flight patterns elsewhere (e.g. `_measure`) |
| 19.4/19.6 | low storage / OOM during analysis | `freeBytes` checked before starting (existing Pigeon method); native side wraps the analysis in bounded buffers and surfaces `REF_OUT_OF_MEMORY` on `OutOfMemoryError`, caught and rethrown as `FlutterError` like other native calls |

Backend errors for Line_Priorities reuse `app/api/errors.py`'s existing envelope and the
`RETRYABLE` set pattern from `project_ai.py` (`AI_UNAVAILABLE`, `AI_TIMEOUT`, `AI_FAILED`,
`AI_INVALID_OUTPUT`, plus new `AI_DAILY_CAP` which is **not** retryable until the next UTC day —
Req 19.12, 19.14, 19.15).

## Testing Strategy

**Dual approach.** Unit/example tests cover specific scenarios, UI flows, and the Format mapping
table's small enumerable cases. Property-based tests cover the pure functions in `style_applier.dart`,
`structure_planner.dart`, `render_plan.dart`'s reordering addition, and the JSON codecs — anywhere
"for all inputs X, property P(X) holds" is meaningful and the input space is large. The measurement
accuracy requirements (21.2-21.12) are expressed as properties but exercised against a small,
checked-in corpus of ffmpeg-generated Synthetic_References (not purely in-memory randomized
inputs), because each iteration costs real video decoding — this hybrid is called out explicitly
per dimension in `test/style/measurement_accuracy_test.dart`.

**Property-testing approach for this repo.** The repo's `pubspec.yaml` has no property-testing
library (`glados`/`fast_check` family absent); adding one is unnecessary for Dart's `flutter_test`
needs here. All properties are implemented as plain `flutter_test` tests using a small
hand-rolled seeded generator helper, `test/style/prop.dart`:

```dart
/// Runs [check] 100+ times with inputs from [gen], seeded for reproducibility; on failure
/// prints the seed and the shrunk-by-halving failing input (simple shrink: retry with
/// smaller random ranges once a failure is found, keep the smallest that still fails).
void forAll<T>(String description, T Function(Random) gen, void Function(T) check,
    {int iterations = 100, int? seed}) { ... }
```

Each property test is tagged in a comment immediately above it:
`// Feature: reference-style-edit, Property N: <property text>` and calls `forAll` with
`iterations: 100` or more. This keeps the dependency surface at zero and matches the project's
existing `flutter_test`-only dev-dependency set; if property volume grows significantly in a
later feature, revisit adding `glados` then.

Backend Python properties (Line_Priorities validator: "every line gets exactly one priority",
mirroring `validate()`'s existing test style in `test_ai_providers.py`) use the same
hand-rolled-generator approach in plain `pytest`, consistent with there being no `hypothesis`
dependency in `backend/pyproject.toml` today — confirmed absent; not adding it for one validator
function, following the same zero-new-dependency reasoning as the Dart side.

**Test files (new):**

- `mobile/test/style/style_profile_codec_test.dart` — Properties 17 (round trip), plus
  `ParseError` field-naming example tests (Req 20.8) and the older/newer schema version example
  tests (Req 20.9/20.10).
- `mobile/test/style/style_applier_test.dart` — Properties 1, 3, 4, 5, 6, 7, 8, 11, 12, 13, 14, 15.
- `mobile/test/style/structure_planner_test.dart` — Properties 2, 9, 10.
- `mobile/test/style/render_plan_reorder_test.dart` — Property 16 (no-style-applied plan is
  byte-identical to pre-feature output — this is a regression property run against the *existing*
  `render_plan_test.dart` fixtures, if present, or new equivalent fixtures), plus example tests
  for the reordering itself (one hook-move example with subtitle/caption/image overlays present,
  asserting their output times shift correctly — a concrete instance of Decision 1's reasoning).
- `mobile/test/style/edit_settings_codec_test.dart` — Property 18, plus Req 20.2's "old file
  loads with reproduce-old-behaviour defaults" example test (a fixture JSON missing every new
  field).
- `mobile/test/style/style_summary_integration_test.dart` — ProviderContainer-based tests
  (pattern from `test/enhance_test.dart`) for Req 14.3 (one undo step for Apply), 14.9 (new
  suggestions re-applied without a new undo step), 15.3/15.5/15.6 (switch defaults, on/off undo
  steps), 16.1-16.4 (undo, Remove style, replace an existing style).
- `mobile/test/style/reference_picker_flow_test.dart` — widget tests for every Problem_Message
  branch in the Error Handling table (Req 2.1-2.11, 18.2-18.11), using a `FakeMediaEngine`
  extending the existing fake-based test pattern (`test/fakes.dart`).
- `mobile/test/style/saved_styles_test.dart` — Req 17.1-17.7 example tests including the 50-style
  cap and deletion on `removeAllProjects()`.
- `mobile/test/style/measurement_accuracy_test.dart` — Properties 19, 20 against the synthetic
  corpus; Req 21.2-21.13 as per-dimension checks against `ffmpeg`-generated fixtures (new
  `scripts/make-style-fixtures.ps1`, following the existing `scripts/run-*.ps1` convention,
  generates cuts-every-N-seconds / zoom-step / drawtext-subtitle / music-bed videos with known
  parameters into a fixtures dir consumed by both the Dart test, via a thin native test harness
  invoking `analyzeReference`, and documented for device/CI execution since it requires running
  the Android native code — this test class is tagged to run only on-device like the existing
  `scripts/run-enhance-timing.ps1`-class tests, not in plain `flutter test`).
- `backend/tests/test_line_priorities.py` — mirrors `test_ai_providers.py`'s structure: provider
  success/failure paths, quota (separate bucket from `max_project_ai_per_day`), the daily spend
  cap (`test_spend_cap.py`, new), and the "exactly one priority per line, missing lines default to
  0.5" validator property.
- `backend/tests/test_spend.py` — `check_daily_cap` unit tests (under/at/over cap, across the
  UTC-day boundary).

**Device/manual verification (Req 19, 21, 22, 23; not automatable in CI):** the existing Z Flip 4
+ `sf-bench` container workflow is reused: a new `scripts/run-style-analysis-timing.ps1`
(modelled on `scripts/run-enhance-timing.ps1`) measures `analyzeReference` wall time and peak
memory against the 1.5s-per-second-of-reference and 150MB budgets (Req 19.1, 19.2) on the
Reference_Low_End_Phone profile. The human-review evaluation (Req 23) and `AI_EVALUATION.md`
logging are process steps, not automated tests, and are out of scope for this design's automated
test suite — they gate removal of the Beta label, tracked as a follow-up task once the feature
ships.

## File-by-file change list

**New — Mobile (Dart):**
- `mobile/lib/features/style/style_profile.dart`
- `mobile/lib/features/style/style_analyzer.dart`
- `mobile/lib/features/style/style_applier.dart`
- `mobile/lib/features/style/structure_planner.dart`
- `mobile/lib/features/style/line_priorities_api.dart`
- `mobile/lib/features/style/saved_styles.dart`
- `mobile/lib/features/style/style_controller.dart`
- `mobile/lib/features/style/style_summary_sheet.dart`
- `mobile/lib/features/style/reference_picker_flow.dart`

**New — Mobile (native, `media_engine`):**
- `mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine/ReferenceAnalyzer.kt`
- `.../ShotDetector.kt`
- `.../TextRegionDetector.kt`
- `.../StyleMeasurement` additions in `Messages.g.kt` (generated)

**Modified — Mobile (Dart):**
- `mobile/lib/features/editor/render_plan.dart` — `buildRenderPlan` gains an optional
  `leadSegmentIds` parameter; segment-list post-processing step for reordering.
- `mobile/lib/features/edit/edit_settings.dart` — new fields listed in Data Models;
  `fromJson`/`toJson`/`copyWith` extended.
- `mobile/lib/features/edit/edit_controller.dart` — `_plan`/`_planWith` consume
  `settings.appliedStyle.structure` to build `leadSegmentIds` and synthesize `cut.trim`/
  `zoom.step` items alongside existing `allItems(...)` output.
- `mobile/lib/features/edit/suggestions.dart` — new item kinds `cut.trim`, `zoom.step` recognized
  by `itemOn`/`categoryOn` (both fold into the existing `cuts` category, consistent with how
  `cut.retake`/`cut.offtopic` already work).
- `mobile/lib/features/edit/editor_v2_screen.dart` — new "Match a reference" / applied-style chip
  in the top action row.
- `mobile/lib/core/db/app_database.dart` — `SavedStyles` table, `schemaVersion = 4`, migration
  step `if (from < 4) await m.createTable(savedStyles);`.
- `mobile/lib/core/device_storage.dart` — `removeAllProjects()` deletes `savedStyles` rows too.
- `mobile/packages/media_engine/pigeon/messages.dart` — `StyleMeasurement` class,
  `analyzeReference` host method (regenerate via documented `dart run pigeon` command).

**Modified — Mobile (native):**
- `mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine/MediaEnginePlugin.kt`
  — wire `analyzeReference` to `ReferenceAnalyzer.run`, using the existing `TaskRegistry`/
  cancellation pattern.
- `.../Plan.kt`, `.../PlanComposition.kt` — no change needed (verified in Decision 1); listed
  here only to record that they were checked, not modified.

**New — Backend:**
- `backend/app/api/v1/line_priorities.py`
- `backend/app/services/spend.py`
- `backend/migrations/versions/0009_line_priority_jobs.py`
- `backend/tests/test_line_priorities.py`
- `backend/tests/test_spend.py`

**Modified — Backend:**
- `backend/app/db/models.py` — `LinePriorityJob` table.
- `backend/app/ai/edit_brain.py` — `rank_lines`, `validate_priorities`, schema/prompt constants.
- `backend/app/workers/clip_tasks.py` — `run_line_priorities` task.
- `backend/app/workers/celery_app.py` — route the new task to the `clips` queue (same as
  `run_project_ai`).
- `backend/app/config.py` — `max_active_line_priorities`, `max_line_priorities_per_day`,
  `ai_daily_spend_cap_usd`, `gemini_cost_per_call_usd`.
- `backend/app/api/errors.py` — no change needed; `AI_DAILY_CAP` fits the existing `_CODES`/
  `_RETRYABLE` mechanism via a plain `HTTPException(429, ...)`, consistent with how `quota.py`
  already raises.

**New — test fixtures / scripts:**
- `scripts/make-style-fixtures.ps1`
- `scripts/run-style-analysis-timing.ps1`
- `mobile/test/style/*_test.dart` (listed in Testing Strategy)
- `mobile/test/style/prop.dart`

**Docs to update per engineering steering ("update docs whenever behaviour/config/API changes"):**
- `storyforge-ai-studio/API_CONTRACT.md` — new `/line-priorities-jobs` endpoints.
- `storyforge-ai-studio/docs/ARCHITECTURE_V2.md` — note the Style_Analyzer as a fifth on-device
  native responsibility alongside probe/thumbnails/face-detection/preview-export.
- `storyforge-ai-studio/backend/.env.example` — `AI_DAILY_SPEND_CAP_USD`, cost-per-call constants.
- `storyforge-ai-studio/docs/AI_EVALUATION.md` — placeholder section for the Req 23 evaluation run.
