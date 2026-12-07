# Design Document

## Overview

"Match a reference" adds one new flow to the existing editor: pick or share a video file, measure
it on the phone, show a summary with per-dimension switches, and apply the result as ordinary
`EditSettings` plus a small set of engine extensions. Nothing about the Automatic_Edit changes
for a project that never opens this flow.

The feature is five pieces of new code plus three incremental changes to code that exists today:

1. **Style_Analyzer** (new, on-device, Kotlin in `media_engine`): measures a Reference_Video,
   including its ten Style_Dimensions (Pacing, Zoom and framing, Transitions, Subtitles,
   Headline, Pictures, Music, Colour, Format, Structure), and returns a `StyleProfile` to Dart.
   No network, no upload.
2. **Share_Intent handling** (new, a few lines of Kotlin in `MainActivity`/a small
   `ReferenceShareChannel` plus Dart routing): receives a video file shared from another app and
   hands it to the same reference flow a picked file uses.
3. **Style_Applier** (new, Dart in `mobile/lib/features/style/`): turns a `StyleProfile` plus the
   project's own analysis/AI results into `EditSettings` changes, structure changes (hook move,
   length trims), transition assignments and a `Style_Summary` view model.
4. **Line_Priorities** (new, one backend endpoint + Celery task, reusing the editorial AI
   pipeline's provider/quota/validation machinery): ranks transcript lines for the Structure
   dimension's trims, under its own daily limit and a shared daily spend cap.
5. **Saved styles** (new, Dart + Drift table): a named `StyleProfile` kept on the phone.

Incremental changes to existing code:

- `render_plan.dart` / `Plan.kt`: `OutputTimeline.segments` may now be a reordered permutation of
  clip time (today it is always clip-recording order), to place the Hook_Line first, and each
  segment join may carry a `Transition` (kind + duration). Every function that maps clip time to
  output time (`timeOf`, `mapRange`, music ducking, speech ranges) already iterates `segments` as
  a list and does not assume monotonic clip order, so the reordering is additive, not a rewrite —
  verified by reading `render_plan.dart` and `Plan.kt`/`PlanComposition.kt` (see Architecture
  decision 1). Transitions are a new, additive field on each segment join (see Decision 4).
- `edit_settings.dart`: new fields for the values the Style_Applier sets that have no control
  today (Req 15.8): subtitle text/highlight/box colour, Uppercase, punch-in strength, ducking
  depth, colour adjustment strength, per-boundary transition kind/duration, plus `appliedStyle`
  (the undo-tracked applied-style record) and `lengthTrims`.
- `subtitle_look.dart`: no field changes — the Style_Applier reuses `SubtitleStyle`,
  `presetLook`, `SubtitleLook.backSlot` and the existing `subtitleTextColor` /
  `subtitleHighlightColor` / `subtitleBoxColor` / `subtitleX/Y/Scale` controls on `EditSettings`
  as its mapping targets (see Components: Subtitle matching below). No new subtitle controls are
  added; the Style_Summary simply drives the controls that already exist.

## Architecture

```mermaid
flowchart TD
    S[Another app: Android Share Sheet] --> S1[MainActivity ACTION_SEND video/*]
    S1 --> S2[Project picker: which project gets this reference]
    S2 --> C
    A[Editor: "Match a reference"] --> B{Saved style or new reference?}
    B -->|new reference| C[File picker or share: length/rights checks]
    C --> D[Style_Analyzer: on-device analysis]
    D --> E[StyleProfile]
    B -->|saved style| E
    E --> F[Style_Applier: map to EditSettings + structure plan + transition plan]
    F --> G[Style_Summary sheet: per-dimension switches]
    G -->|Apply| H[EditorController.update: one undo step]
    G -->|Save style| I[SavedStylesStore: Drift table]
    H --> J[RenderPlan: same pipeline as Automatic_Edit, now with per-boundary transitions]
    F -.needs ranks.-> K[Line_Priorities: POST /line-priorities-jobs]
    K --> L[Celery: run_line_priorities, reuses edit_brain provider+quota, own daily limit + shared spend cap]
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
requested only when the Structure dimension actually needs it (Req 20.14: "at most once per set
of clip analyses"), while `run_project_ai` always runs as part of the Automatic_Edit — coupling
them would mean every project pays the Line_Priorities cost even when "Match a reference" is
never opened.

### Decision 4: transitions are drawn by one new per-boundary GL overlay, shared by preview and export

Media3 1.11's `Transformer`/`CompositionPlayer` have no built-in cross-fade-between-sequences
primitive that works identically in both a live `CompositionPlayer` and an offline `Transformer`
export (the closest built-in, `Composition`'s sequence gap handling, composites *sequences*, not
*adjoining segments of one sequence*, and is export-oriented). Reusing the already-proven pattern
in this codebase — `VideoOverlay`/`SubtitleOverlay`/`ImageOverlay`, each a `BitmapOverlay`/
`TextureOverlay` added to the single `OverlayEffect` in `PlanComposition.build` — gives a renderer
that (a) already runs in both the live preview and the export (today only subtitles are
preview-side-only and images/subtitles are export-only; `OverlayEffect` itself runs in both), and
(b) reads "what to draw" purely from `presentationTimeUs`, exactly like the transition problem
needs ("for the N transition-duration window around each Shot_Boundary, blend in the next/previous
shot's frame").

**`TransitionOverlay.kt` (new, `BitmapOverlay`, modelled directly on `VideoOverlay.kt`'s
`FramePlayer`):** for each `PlanTransition` (boundary time, kind, duration), it keeps two small
`MediaMetadataRetriever` frame sources — one seeked into the *outgoing* shot's source range, one
into the *incoming* shot's — and, for `presentationTimeUs` inside the transition window, returns
a composited bitmap:

- **Cross_Dissolve**: `Bitmap` alpha-blend of the two frames (`Canvas.drawBitmap` with a
  `Paint.setAlpha` proportional to progress through the window) — identical maths in both
  renderers because both go through this same Kotlin code path (there is only one renderer for
  this effect, not two to keep in sync).
- **Fade_Through_Colour**: two sequential alpha blends against a solid black/white bitmap (first
  half fades the outgoing frame to the colour, second half fades the colour to the incoming
  frame) — same code path.
- **Flash**: the outgoing/incoming blend plus one or two frames alpha-blended toward solid white
  at the boundary itself — same code path.
- **Zoom_Transition**: the two frames each scaled via `Matrix` (outgoing scaling up/fading out,
  incoming scaling up/fading in from a smaller size) and composited — same code path.
- **Slide_Push**: the two frames drawn at a horizontal (or vertical, matching the measured
  direction) offset that animates linearly across the window, via `Canvas.translate` — same code
  path.

Because `TransitionOverlay` is one `BitmapOverlay` added to the same `OverlayEffect` list that
`VideoOverlay` and `SubtitleOverlay` already join in `PlanComposition.build` (both for
`forExport` and for the live preview — unlike `SubtitleOverlay`/`ImageOverlay`, which are
`forExport`-only, `TransitionOverlay` is added unconditionally, mirroring `VideoOverlay`, because
Req 12.13 requires the preview to draw transitions too), the *same Kotlin bitmap-compositing code*
produces the frame shown live and the frame written to the export. This is what makes Property 9
below ("mid-transition frame difference ≤ 5%") true by construction rather than by chance: there
are not two renderers to keep in sync, there is one, called twice (once by `CompositionPlayer`,
once by `Transformer`) with the same `presentationTimeUs` values. The residual ≤5% tolerance
exists only for video-decoder-level nondeterminism (hardware decoder frame-exact seeking can
differ by a frame between the two call sites, same as `PlanComposition`'s existing
`aiMediaItem`/`AI_SLACK_US` comment documents for cuts), not for any difference in blend logic.

This satisfies Req 12.9 ("draw only from frames the edit already shows") because
`TransitionOverlay`'s two frame sources are seeked into exactly the outgoing/incoming shot's own
source range — never the Reference_Video, never a frame outside the two adjoining shots — and Req
12.8 ("duration limited to the shorter adjoining shot") and 12.7 ("centred on the boundary") are
enforced once, in `structure_planner.dart`/`style_applier.dart`, when it builds each
`PlanTransition` (see Data Models), not duplicated in Kotlin.

**Scope limit, stated plainly:** this gives a close visual approximation of each named kind
(especially Slide_Push and Zoom_Transition, which real editing apps often implement with GPU
transform easing curves this bitmap approach approximates with a linear or simple-eased
`Matrix`/`Canvas.translate`), not a frame-perfect reproduction of any specific app's exact
transition. That is consistent with Requirement 23's accuracy tolerances (kind classification
≥90% correct, not pixel-identical) and with the existing `VideoOverlay` precedent of approximating
rather than replicating a second video pipeline.

**Detection side (Style_Analyzer, same decode pass as `ShotDetector`):** a new
`TransitionDetector.kt` runs on the same low-frame-rate sampled frame stream `ShotDetector`
already decodes (see Components below) and, for each detected Shot_Boundary, looks at the few
samples immediately before/after it:

- A **Hard_Cut** is a single-frame luma/histogram jump with no intermediate blended frame.
- **Cross_Dissolve** / **Fade_Through_Colour**: consecutive samples around the boundary show a
  monotonic alpha ramp between the two shots' content (or through near-uniform black/white) —
  detected by checking that each intermediate sampled frame is well-approximated by a linear
  blend of the frame just before the ramp and the frame just after it (least-squares alpha fit;
  low residual ⇒ dissolve; residual frame near-black/white ⇒ fade-through-colour).
- **Flash**: one sampled frame at the boundary has mean luma far above both neighbours.
- **Zoom_Transition**: intermediate frames show increasing scale of one side's content (detected
  via a coarse multi-scale template match of a downsampled frame against itself across samples).
- **Slide_Push**: intermediate frames show a horizontal/vertical band of one shot's content
  shrinking while the other grows (detected via a coarse horizontal/vertical projection profile
  split point moving across samples).
- Anything else that is not a Hard_Cut and does not fit one of the five patterns (shape wipes,
  glitch, spin, 3D, light-leak) becomes a `Not_Matched_Item` of kind `transition` (Req 14.1)
  rather than being forced into one of the five buckets — avoiding the false-positive risk Req
  23.15 explicitly tests for ("classify at most 5% of Hard_Cuts as a transition").

This reuses the exact frame stream `ShotDetector` samples (no second decode pass), keeping the
Req 20.1-20.2 timing/memory budgets intact.

### Decision 5: Share_Intent is a minimal in-repo Kotlin channel, not a new plugin dependency

The app needs exactly one thing a share brings: a single video `content://` Uri and, if present,
plain text (to detect a Link_Share). `MainActivity` is currently a one-line `FlutterActivity`
subclass with no custom intent handling (`mobile/android/app/src/main/kotlin/dev/storyforge/
storyforge_mobile/MainActivity.kt`); the `android/app/src/main/AndroidManifest.xml` has no
`ACTION_SEND` intent filter today. Candidate third-party packages (`receive_sharing_intent` and
similar) pull in their own Kotlin/Swift plugin surface, their own background-channel caching
semantics (most of them cache the shared Uri for the next cold start, which this feature does not
need — Req 1.10's flow starts the moment the app is opened by the share, there is no "pending
share" state to persist across a cold start beyond what `ACTION_SEND`'s own Intent already is),
and a dependency this codebase would need to audit and keep current. Because the surface needed
is tiny (parse one `ACTION_SEND`/`ACTION_SEND_MULTIPLE` Intent, extract `EXTRA_STREAM`/
`EXTRA_TEXT`, grant read permission, hand the Uri to Dart), this is built as a small in-repo
Pigeon-free MethodChannel, following the same "native work in Kotlin, policy in Dart" split as
the rest of `media_engine`, but it lives with the app shell (`mobile/android/app/...`), not
`media_engine`, because it is about *app launch intents*, not media decoding:

- `AndroidManifest.xml` gains one more `<intent-filter>` on `MainActivity` for
  `ACTION_SEND`/`ACTION_SEND_MULTIPLE` with `<data android:mimeType="video/*"/>` and one for
  `text/plain` (to produce the Link_Share Problem_Message rather than silently ignoring a shared
  link) — `MainActivity` keeps `launchMode="singleTop"`, so a share while the app is already
  running delivers via `onNewIntent`, not a fresh process.
- `MainActivity.kt` overrides `onNewIntent` and (for the cold-start case) reads `intent` in
  `onCreate`-equivalent (Flutter's `configureFlutterEngine`), and forwards the parsed result
  (`ShareResult(videoUris: List<String>, text: String?)`) over a small `MethodChannel("dev.
  storyforge/share")` to Dart — `EXTRA_STREAM` for a single video, the list from
  `ACTION_SEND_MULTIPLE` for Req 1.12's "more than one video" case, `EXTRA_TEXT` for the
  Link_Share case (Req 2.12). `Intent.FLAG_GRANT_READ_URI_PERMISSION` is already set by the
  sharing app for `ACTION_SEND`; `Uris.persist` (existing helper in `media_engine/Uris.kt`) is
  reused to attempt a persistable grant, but reading proceeds even if persisting fails, since the
  read only needs to survive this one flow, not a cold restart (Req 1.11's "without making a full
  copy" is satisfied by handing the `content://` Uri straight to `MediaEngineHostApi.probe`/
  `analyzeReference`, which already read arbitrary Uris via `Uris.parse` — no new copy step).
- Dart side: `reference_picker_flow.dart` listens on this channel (a `StreamProvider` set up once
  at app start, alongside the existing router) instead of only being entered from the "Match a
  reference" chip; receiving a `ShareResult` routes to the project-picker screen (Req 1.9) before
  falling into the same length/rights/analysis flow a picked file uses (Req 1.10).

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
  int? subtitleWordsPerChunk;
  bool? subtitleUppercase;
  String? subtitleBox;            // none | block | bubble
  bool? subtitleHasOutline;
  String? subtitleHighlightMode;  // none | spoken | karaoke | keywords
  String? subtitleEffect;         // none | pop | bounce | typewriter (word-by-word reveal)
  bool? subtitleHasGradient;
  bool? subtitleHas3dDepth;
  bool? subtitleHasSpeakerName;   // gates the Speaker-Based preset (Req 6.5)
  bool? subtitleHasEmoji;         // gates the Emoji-Enhanced preset (Req 6.5)
  bool? subtitleTwoLanguageLines; // gates the Bilingual preset (Req 6.5)
  String? subtitleFontClass;      // coarse bundled-font-family match: system|montserratBlack|luckiestGuy|bebasNeue|courierPrime
  int? subtitleTextColor, subtitleHighlightColor, subtitleBackColor; // ARGB ints; "back" = outline/box/depth colour, whichever the nearest preset has
  double? subtitleCentreX, subtitleCentreY, subtitleTextHeightFrac;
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
  bool tooFewShotBoundaries;     // < 4: Transitions dimension -> Not_Measured (Req 2.14)
  List<TransitionMeasurement> transitions; // one per detected Shot_Boundary (hard cut or a kind)
}

class TransitionMeasurement {
  TransitionMeasurement({required this.boundaryTimeS, required this.kind, this.durationS});
  double boundaryTimeS;
  String kind; // hard_cut | cross_dissolve | fade_colour | zoom | slide_push | flash | other
  double? durationS; // null for hard_cut; seconds for a measured transition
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
  (sustained partial-frame motion without a cut) for the Not_Matched list. If fewer than 4
  Shot_Boundaries are found, `tooFewShotBoundaries = true` and no transition detection runs
  (Req 2.14).
- **Transitions** (`TransitionDetector.kt`, new, consumes `ShotDetector`'s sampled frames — no
  extra decode pass): for each Shot_Boundary, classifies it as a Hard_Cut or one of the five
  Transition_Kinds using the heuristics in Architecture Decision 4 (alpha-blend residual fit for
  dissolve/fade, luma spike for flash, scale-template match for zoom, projection-profile split
  for slide/push), and measures each transition's duration as the span of sampled frames that fit
  the matched pattern. A boundary that fits none of the five patterns is recorded with
  `kind = "other"` and rolled into the `notMatchedKinds` count for `transition` (Req 14.1).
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
  for shot sampling, so no extra decode pass. For subtitle-like text, also measures the
  `Subtitle_Features` needed to pick one of the 19 `Subtitle_Style`s (Req 6.2): box presence
  (a uniform-colour rectangle behind the glyph run, classified block vs bubble by corner
  radius), outline (a contrasting 1-2px ring around glyph edges), highlight mode (comparing
  per-word colour across consecutive samples of the same line: a single differently-coloured
  word that moves with speech ⇒ spoken; a growing colour fill ⇒ karaoke; scattered differently
  coloured words that don't move with time ⇒ keywords), median words shown at once (word count
  per detected text block, median across samples), word-by-word reveal (pop: a word's bounding
  box briefly enlarges; bounce: a word's vertical position overshoots then settles; typewriter:
  glyph count within a word increases across samples), gradient fill (vertical colour gradient
  within one glyph run) and 3D depth (repeated offset glyph silhouettes behind the front glyph).
  Script is classified Latin vs Devanagari vs other from the glyph Unicode block ML Kit reports
  (Req 6.9-6.10); font family is classified into the nearest of the five bundled
  `SubtitleFont` values (`system`, `montserratBlack`, `luckiestGuy`, `bebasNeue`,
  `courierPrime`) by a coarse stroke-weight/letter-shape heuristic over the same glyph crops
  (bold+condensed ⇒ montserratBlack/luckiestGuy family, thin+wide-spaced ⇒ bebasNeue,
  monospaced ⇒ courierPrime, none of these clearly ⇒ system).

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

**`StyleProfile`** (`style_profile.dart`): one record per dimension — the ten `Style_Dimension`s
are `PacingStyle`, `ZoomFramingStyle`, `TransitionsStyle`, `SubtitleLookStyle`, `HeadlineStyle`,
`PicturesStyle`, `MusicStyle`, `ColourLookStyle`, `FormatStyle`, `StructureStyle` — each carrying
its measured values and a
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
  const StructurePlan({required this.hookMoveOn, required this.trims, this.transitions = const []});
  final bool hookMoveOn;
  final List<LengthTrim> trims; // each: lineIndices, clipId+span, switchable on/off
  final List<PlanTransition> transitions; // each: boundary id, kind, duration, switchable on/off
}
```

`transitions` is populated by a new `transition_planner.dart` function,
`assignTransitions(List<ShotBoundary> boundaries, Map<TransitionKind, double> targetRates) ->
List<PlanTransition>`, which walks the boundary list once in a fixed order (segment-join order,
then Framing_Change order — Req 13.5, "the same Style_Profile and Raw_Clips always give the same
Render_Plan") and assigns each `Transition_Kind` round-robin-weighted by its target rate, so the
realized share of each kind across all eligible boundaries lands within 0.15 of `targetRates`
(Req 13.4) whenever enough boundaries exist, and is reported `Partly_Matched` otherwise (Req
13.17). Each assigned transition's duration is `min(medianDurationForKind, shorterAdjoiningShot,
0.6).clamp(0.1, shorterAdjoiningShot)` (Req 13.6, 13.8), and it is centred on the boundary (half
of the duration consumed from the end of the outgoing shot, half from the start of the incoming
shot — Req 13.7).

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

### Subtitle matching: scoring the 19 presets and the three colour slots

`style_applier.dart`'s subtitle mapping is a nearest-preset search over the app's own existing
`SubtitleStyle` enum and `presetLook` table (`mobile/lib/features/edit/subtitle_look.dart`), not
a new style vocabulary:

1. Build the measured `Subtitle_Features` record from `StyleMeasurement` (box, outline, highlight
   mode, median words-per-chunk → `window`, word-by-word reveal → `effect`, gradient, 3D depth,
   uppercase).
2. For each of the 19 `SubtitleStyle` values, call `presetLook(style)` (existing function,
   unchanged) and count mismatching features against the measured record — comparable fields
   only: `box`, `outline != null`, `highlightMode`, `effect`, `gradientEnd != null`, `depth > 0`,
   `uppercase`. This mirrors Req 6.4's "fewest differing features" rule exactly over the data the
   app already has, so no new preset table is introduced.
3. Before scoring, Req 6.5's three gated styles are excluded unless their gate holds:
   `speakerBased` only if `subtitleHasSpeakerName`, `emoji` only if `subtitleHasEmoji`,
   `bilingual` only if `subtitleTwoLanguageLines`. The remaining 16 are always eligible.
4. Ties break toward the style listed first in `SubtitleStyle`'s declaration order (the same
   order the style picker UI already shows them in), per Req 6.4.
5. `subtitleWordsPerChunk` is the measured median clamped to `[1, 6]` (Req 6.13) — this is the
   same field `suggestions.dart`'s `subtitleChunks(..., {maxWords})` already reads as its
   chunking window, for both original and dubbed subtitles (Req 6.17), so no new chunker is
   needed, only a new source for the `maxWords` argument.
6. Colour slots reuse `SubtitleLook.backSlot` (existing getter: resolves to `outline`, `box` or
   `depth`, whichever the *chosen* preset actually has) to decide which measured colour
   (`subtitleBackColor`) feeds `EditSettings.subtitleBoxColor` — the single existing "back" colour
   control already routes to outline/box/3D-depth via `SubtitleLook.withColors` depending on the
   resolved preset, so Req 6.14's three colour slots need no new fields, only new values for the
   three fields `EditSettings` already has (`subtitleTextColor`, `subtitleHighlightColor`,
   `subtitleBoxColor`).
7. Position/scale: `subtitleCentreX/Y` clamp into `EditSettings.subtitleX ∈ [0.2, 0.8]`,
   `subtitleY ∈ [0.1, 0.95]`; `subtitleTextHeightFrac` maps to `subtitleScale ∈ [0.6, 1.8]` as a
   ratio against the preset's own default text height (Req 6.15).
8. Font family (Req 6.3, 6.18): `subtitleFontClass` is compared against the *chosen* preset's
   `SubtitleFont`; if they differ, a `Not_Matched_Item` is added (Req 6.18) — the font itself is
   never changed (presets fix their own font), matching "the exact font cannot be measured, so
   the nearest bundled font family is used" (Requirements Decision 17).

No new subtitle rendering controls are introduced on either the Dart (`SubtitleLook`,
`subtitle_overlay.dart`) or the Kotlin (`SubtitleOverlay.kt`) side — the existing 19-preset,
three-colour-slot, `window`-based design already covers everything `Match a reference` needs to
drive.

### Mapping table: StyleProfile dimension → EditSettings / plan effect

| Dimension | Applier target | Notes |
|---|---|---|
| Pacing | `pace` | nearest `Pace.keepS` to measured median Kept_Pause (Req 4.3) |
| Pacing+Zoom (punch-in rate) | synthesizes extra `cut.*`-adjacent `zoom.step` suggestions at word boundaries | new item kind `zoom.step`, placed by `structure_planner` word-boundary search (Req 4.4-4.6) |
| Zoom_And_Framing | `autoZoom`, new `punchInStrength` (zoom clamp 1.05-1.40), `reframe`, project output preset (`keepsOriginalFrame`), `faces` override | Req 5.5-5.9 |
| Subtitle_Look | `subtitles`, `subtitleStyle` (nearest of the 19 existing `SubtitleStyle`s), `subtitleWordsPerChunk`, `subtitleTextColor/highlightColor/boxColor` (via `SubtitleLook.backSlot`), new `subtitleUppercase`, `subtitleX/Y/Scale` | Req 6.4-6.15, 6.17; see Subtitle matching above |
| Headline | `captions` (key-point on/off), hook caption duration (new `hookCaptionDurationS` on the synthesized hook caption item), via existing `caption` item with `hook: true` | Req 7.4-7.6 |
| Pictures | `images`, per-item `overrides` to switch on N moments spaced for max min-gap, `imagePicks[...].layout` | Req 8.4-8.7 |
| Music | `music`, `musicVolume`, new `musicDuckDepthDb` | Req 9.4-9.7 |
| Colour_Look | `light`, `lightStrength`, new `colourAdjustStrength` (feeds a new native `warmth/contrast/saturation` triple — see Data Models) | Req 10.2-10.4 |
| Format | project `outputPreset` | Req 11.3-11.4 (project-level, not EditSettings; handled by `StyleApplier` calling the existing `localProjectsRepo.setPreset`) |
| Transitions | `appliedStyle.structure.transitions` (`List<PlanTransition>`), new per-boundary `overrides` entries (`transition.<boundaryId>`) | assigns a `Transition_Kind` to each eligible Shot_Boundary/Framing_Change so each kind's share is within 0.15 of the reference (Req 12.4-12.8, 12.15); see Decision 4 |
| Structure | `appliedStyle.structure` (`StructurePlan`) | Req 13 |

### Backend: Line_Priorities

New files, mirroring `project_ai.py` / `clip_tasks.py::run_project_ai`:

- `backend/app/api/v1/line_priorities.py`: `POST /line-priorities-jobs` (same body shape as
  `ProjectAiCreate`: `client_project_id`, `clip_job_ids`), `GET /line-priorities-jobs/{id}`.
  Calls `enforce(db, LinePriorityJob, user.id, active_statuses=("queued", "running"),
  max_active=settings.max_active_line_priorities, max_per_day=settings.max_line_priorities_per_day,
  what="style match rankings")` — the same `app/services/quota.py::enforce` function every other
  job type uses, counted in a **separate** table (`LinePriorityJob`, so a separate `func.count`)
  from `ProjectAiJob`, giving Structure-dimension usage its own daily bucket
  (`max_line_priorities_per_day`, at least 3 per Req 20.14/22.2, configured to 5 for the first
  release — see `config.py` below) so it cannot crowd out a user's normal editorial AI quota
  (`max_project_ai_per_day`). Before `enforce()` runs, `check_daily_cap(db)` (below) is checked
  first and independently, since the spend cap is a server-wide budget, not a per-user quota.
  When the cap or the per-user limit is hit, the response carries the limit and the UTC reset
  time (`"reset_at": "<next 00:00 UTC>Z"`), which `line_priorities_api.dart` surfaces verbatim as
  the Structure dimension's `Partly_Matched` reason (Req 21.3).
- **Queue back-pressure** (Req 21.9): before enqueueing, `line_priorities.py` estimates the
  current queue wait as `queued_ahead * p95_recent_duration_seconds`, where `queued_ahead` is
  `func.count` of still-queued `LinePriorityJob` rows and `p95_recent_duration_seconds` is a
  rolling estimate kept in Redis (same mechanism `app/api/ratelimit.py` already uses for a
  sliding counter — reused, not reinvented), updated each time a job completes
  (`run_line_priorities`'s `finally` block). If the estimate exceeds 60 seconds, the endpoint
  returns `429 AI_BUSY` with `{"retry_after_seconds": <estimate>}` instead of enqueueing (Req
  21.9's "busy, try again in N seconds"), and `Style_Summary` shows the Structure dimension as
  waiting with that time. This keeps the one-instance, two-Celery-process deployment (see
  Capacity below) from building an unbounded queue under the Req 21.4 load test's
  30-requests-in-60-seconds burst.
- `backend/app/db/models.py`: `LinePriorityJob` table, identical shape to `ProjectAiJob`
  (`id, owner_id, client_project_id, clip_job_ids, status, stage, progress, message, error_code,
  result, provenance, created_at, updated_at, completed_at, expires_at`). Migration `0009`.
- `backend/app/ai/edit_brain.py`: add `rank_lines(lines: list[Line]) -> dict` to each provider
  (Gemini/Ollama/mock) with its own short schema (`{"priorities": [{"line": int, "priority":
  float 0..1}]}`) and a `validate_priorities(raw, lines)` that **requires exactly one priority
  per line** (Req 20.17) — lines missing from the model's output get priority `0.5` (safe
  default: no line is specially protected or specially targeted by omission) and the validator
  reports if the whole response is unusable (triggers `AI_INVALID_OUTPUT`).
- `backend/app/workers/clip_tasks.py`: add `run_line_priorities` Celery task, same control flow
  as `run_project_ai` (read lines from the same `clip_job_ids`' transcripts, call the brain,
  validate, store `result = {"version": 1, "priorities": {"<line>": 0.0..1.0, ...}}`).
- **Daily spend cap** (Req 20.16, Requirements Decision 4): `app/config.py` gets
  `ai_daily_spend_cap_usd: float` and a per-provider-call cost estimate constant
  (`gemini_cost_per_call_usd`), alongside the existing `max_project_ai_per_day = 60` and the new
  `max_active_line_priorities: int = 2` / `max_line_priorities_per_day: int = 5` (Req 21.2 sets
  the floor at 3; 5 is the first-release value). A new `app/services/spend.py::check_daily_cap(db)`
  sums today's completed `ProjectAiJob` + `LinePriorityJob` rows' estimated cost (count ×
  per-call estimate; exact token-based costing is out of scope for v1 per the "first-version
  targets" note in requirements decision 12) and raises `429 AI_DAILY_CAP` before enqueueing
  either job type. Both `project_ai.py` and `line_priorities.py` call it.
- **Reuse, not fork, of quota accounting**: `enforce()` is unchanged; `check_daily_cap` is an
  additional, independent check layered in front of both endpoints, so existing `project_ai`
  behavior and its tests (`test_ai_providers.py` etc.) are unaffected unless the cap is hit.
- `backend/app/workers/celery_app.py`: `task_routes` gains
  `"app.workers.clip_tasks.run_line_priorities": {"queue": "clips"}` — the same `clips` queue
  `run_clip_analysis`/`run_project_ai` already use, consumed by the same `clips-worker` service
  (`docker compose` `--concurrency=2 -Q clips,voice`), not a new worker process, so the 2 GB
  Lightsail instance (`deploy/aws/docker-compose.aws.yml`) does not need a new container — see
  Capacity below for why this concurrency is sufficient for the Requirement 21 load.

### Capacity: 300 matches/day, Load_Test_Harness, and phone/battery/thermal measurement

**Where the load actually lands.** Per Requirements Decision 16, Style_Analyzer runs entirely on
the phone — the *only* server-side load `Match a reference` adds is one `POST
/line-priorities-jobs` per project per set of clip analyses (Req 20.14: "at most once per set of
clip analyses"), capped per-user at 5/day (`max_line_priorities_per_day`). With 100 testers at up
to 3 matches/day each, the Requirement 21 ceiling of 300 matches/day does **not** imply 300
Line_Priorities calls/day: in the worst case (every match re-triggers new clip analysis, which in
practice is rare — most matches reuse the project's existing analysis per the "reuse the
Line_Priorities for every Style_Profile applied to the project" rule, Req 20.14) it is bounded by
`100 users × 5/day = 500`, and the realistic case is far lower. The Load_Test_Harness is sized to
the worst case the requirement actually specifies (300 requests/day, 30 in a 60-second burst),
which already exceeds the realistic Line_Priorities volume, so passing it covers the true load
with margin.

**`scripts/run-line-priorities-load-test.py`** (new, modelled on `scripts/smoke_project_ai.py`'s
auth/job-polling pattern): the `Load_Test_Harness` from Requirement 21.

1. Creates 100 distinct dev-login users (`POST /api/v1/auth/dev-login`, `APP_ENV=development` on
   the test target only — this script is never run against the production Lightsail instance
   with real users; it targets a same-sized *staging* deployment built from
   `docker-compose.aws.yml` with a disposable Postgres/Redis, per Req 21.4's "server of the
   production size").
2. Each user has 2-3 finished `ClipJob`s seeded directly in the test database (bypassing real
   clip analysis, which is unrelated to this load test) so `POST /line-priorities-jobs` has valid
   `clip_job_ids` to reference.
3. Sends 300 `POST /line-priorities-jobs` requests spread over one simulated day (compressed into
   the test run via `created_at` backdating for the daily-limit counters, so the test does not
   need to run for 24 hours), including one burst of 30 requests fired within a 60-second window
   (Req 21.4).
4. For the real-provider slice (Req 21.5: "at least 30 of the requests" use real Gemini), the
   script runs against a deployment with a real `GEMINI_API_KEY`, records each call's wall time,
   and computes the p50/p95/p99. The remaining ~270 requests run against the same deployment with
   `EDIT_LLM_PROVIDER=mock` swapped to a new `EDIT_LLM_PROVIDER=stand_in` `EditBrain`
   implementation (`backend/app/ai/edit_brain.py::StandInEditBrain`) that returns a valid
   `rank_lines` response after `asyncio.sleep(sample_from(measured_gemini_latencies))` — i.e. the
   stand-in's latency distribution *is* the 30 real-Gemini measurements from step 4, satisfying
   Req 21.5's "a stand-in provider with the Gemini waiting times measured in those requests."
5. Polls each job and records: completion time (Req 21.6: ≥95% within 60s, 100% within 120s or a
   `retryable` failure), whether any request was lost (Req 21.7: none), and the deployment's
   memory usage (`docker stats`, sampled every 5s, Req 21.7: ≤1.6 GB) and `/health/ready` latency
   (`app/api/health.py`, sampled every 5s throughout, Req 21.8: ≤1s).
6. Writes the run's results, date and server size into `docs/AI_EVALUATION.md` (Req 21.11),
   alongside the existing evaluation-protocol content there (this feature adds a new "Load test"
   section rather than replacing the existing AI-quality evaluation protocol).

**Phone timing/battery/thermal targets (Requirement 20).** These are device measurements, not
server load, and reuse the existing on-device benchmarking pattern:

- `scripts/run-style-analysis-timing.ps1` (new, modelled on the existing
  `scripts/run-enhance-timing.ps1`): pushes a 60s and a 180s fixture video to the Reference_Main_
  Phone (Z Flip 4) and the Reference_Low_End_Phone (≤3 GB RAM, named in the test plan per
  Requirements Decision 11) over `adb`, runs `analyzeReference` via a thin instrumented-test
  entry point, and records wall time (Req 20.1-20.2), peak additional memory via
  `adb shell dumpsys meminfo` sampled every second against the pre-analysis baseline (Req 20.3),
  and temp storage used (`adb shell du` on the app's cache dir, Req 20.4).
- Battery (Req 20.8): the same script runs each duration 3 times starting from a charged,
  unplugged phone at ≥50% (`adb shell dumpsys battery`), reading `dumpsys batterystats` before
  and after to get the percentage-point drop, averaged across runs to smooth measurement noise.
- Thermal (Req 20.9): `DeviceInfo.kt` (existing file) gains a `thermalStatus()` read of
  `PowerManager.getCurrentThermalStatus()` (API 29+; below that, this check is skipped and the
  phone-too-warm Problem_Message path is simply never triggered on older phones, which is an
  acceptable gap since the two reference phones both support it), polled every 2s during
  `ReferenceAnalyzer.run` and surfaced as `REF_TOO_WARM` when it reaches
  `THERMAL_STATUS_SEVERE` or worse.
- Screen frame rate while analysis runs (Req 20.6): measured with the existing Flutter
  `FrameTiming` instrumentation already used elsewhere in the app's performance tests, run
  concurrently with the timing script on the Reference_Low_End_Phone.
- These five scripts' results are recorded in `docs/AI_EVALUATION.md` under a new "Device timing,
  memory and battery" section, read by the Release_Gate (Requirement 26, below) before the Beta
  build goes to testers.

### UI

- **Entry point**: a new chip/button in `editor_v2_screen.dart`'s existing top action row
  (alongside Undo/Redo, `_ChipRow`), "Match a reference", enabled `WHERE a project has at least
  one video clip` (Req 1.1) — reuses the existing `analysed`/`clips.isNotEmpty` state already on
  `EditorState`.
- **Share entry point**: the Android Share Sheet entry ("Share to StoryForge") is a second,
  OS-level entry point into the same flow (Decision 5). When a `ShareResult` arrives with exactly
  one video Uri, the app shows the project picker (Req 1.9: projects with at least one video
  clip, newest first) then continues into the normal length/rights/analysis flow (Req 1.10). A
  `ShareResult` with more than one video Uri shows the "only one reference video can be used"
  Problem_Message with an action that opens the normal file picker instead (Req 1.12). A
  `ShareResult` with text and no video Uri (a Link_Share) shows the "links cannot be used as a
  reference" Problem_Message with the save-to-phone/screen-recording explanation (Req 2.12) and
  makes no network request (Req 2.13). If no project has a video clip when a video is shared, the
  Problem_Message from Req 1.13 is shown instead of the project picker.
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
  "transitions": {"status": "matched", "rates": {"cross_dissolve": 0.4, "fade_colour": 0.0,
                   "zoom": 0.1, "slide_push": 0.0, "flash": 0.0, "hard_cut": 0.5},
                   "median_duration_s": {"cross_dissolve": 0.3, "zoom": 0.25}},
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
final bool transitionsOn;             // default false (today's behaviour: every boundary a Hard_Cut, Req 22.2)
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
  // switchable through the existing `overrides` map exactly like any other cut item (Req 13.11).
}

class PlanTransition {
  const PlanTransition({required this.id, required this.boundaryId, required this.kind,
                         required this.durationS, this.on = true});
  final String id;
  final String boundaryId;  // segment-join id or Framing_Change id this transition sits at
  final TransitionKind kind; // crossDissolve | fadeColour | zoom | slidePush | flash
  final double durationS;   // 0.1-0.6, already clamped to the shorter adjoining shot
  final bool on;            // per-item switch shown next to its Shot_Boundary (Req 13.16)
}
```

`PlanTransition`s are carried on `EditSettings.appliedStyle.structure.transitions` (so they are
undo-tracked and survive persistence, same as `LengthTrim`), and rendered by
`edit_controller.dart`'s `_plan` method into the `Plan.segments` join metadata Kotlin's
`Plan.kt`/`PlanComposition.kt` reads (new `PlanSegment.transitionOut: PlanTransitionSpec?` field
— see File-by-file change list), which `TransitionOverlay.kt` (Decision 4) consumes directly: the
same `List<PlanTransition>` values drive both the Editor's preview and the export composition
(Req 13.12-13.13), and switching one off removes only that boundary's `PlanTransitionSpec`
without touching duration, audio or any other boundary (Req 13.10).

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

Requirements 1-3, 14, 16, 18-20, 24 are almost entirely UI/flow/infra (file picking, the Share
Intent project picker, dialogs, progress text, evaluation-set human review, server quota wiring)
— classified EXAMPLE, SMOKE or INTEGRATION, not PROPERTY, per the workflow's PBT-applicability
rules. Requirements 4-13, 15, 17, 21-23, 25-26 split between pure-function logic
(measurement-to-settings mapping, JSON codecs, timeline reordering, transition assignment, undo
semantics — PROPERTY) and device/infra measurement that is explicitly out of pure-PBT scope
(synthetic-reference accuracy, phone timing/battery/thermal, server load, release-gate process —
INTEGRATION/EXAMPLE). Full criterion-by-criterion classification (unchanged criteria keep their
prior classification at their renumbered position; new/changed criteria are called out):

- 1.9-1.13 (new, Share_Intent) → EXAMPLE: finite branches on {one video, many videos, no eligible
  project, text-only share}.
- 2.12-2.14 (2.12-2.13 new: Link_Share message and no network call; 2.14 new: too-few-boundaries
  Not_Measured) → EXAMPLE / EDGE_CASE.
- 4.3 Pace nearest to measured pause → PROPERTY (pure function of a float).
- 4.4-4.6 Framing changes added until shot-length ratio or no boundary remains; invariant that
  removing them restores duration → PROPERTY (4.6 is explicitly an invariant in the requirement
  text) + EDGE_CASE (no valid word boundary exists).
- 5.5-5.9 Punch-in rate/strength/framing/face-centre mapping → PROPERTY, each a pure numeric
  mapping with documented clamps.
- 6.4-6.5 (new numbering of the nearest-preset search and the three gated styles) → PROPERTY:
  pure scoring function over a fixed set of 19 presets, including the tie-break rule and the
  three gates.
- 6.13-6.15, 17 Subtitle mapping (words-per-chunk clamp, colours, position/scale clamp, applies
  to dubbed subtitles too) → PROPERTY (clamps are the interesting part — EDGE_CASE for
  out-of-range inputs).
- 7.4-7.6 Headline duration clamp, on/off, key-point on/off → PROPERTY.
- 8.4-8.8 Picture count/spacing/layout/duration mapping → PROPERTY (the "longest shortest gap"
  spacing rule is the kind of combinatorial logic 100 random inputs will stress well).
- 9.4-9.7 Music volume/ducking mapping and on/off → PROPERTY.
- 10.2-10.4 Colour adjustment: 10.3 is explicitly "metamorphic property" in the requirement text →
  PROPERTY. 10.4's clamps → PROPERTY.
- 11.3-11.4 Format mapping → EXAMPLE (small, enumerable set: 5 shape classes × 2 preset states);
  not worth 100 random iterations over a 5-value enum, but the mapping table is still unit-tested.
- 12.1-12.3 (new, Transitions: classify kind, measure rate, measure duration) → INTEGRATION:
  accuracy against a synthetic corpus with known transition kinds, same reasoning as Requirement
  23's other accuracy criteria.
- 12.4-12.5 (new: assign kinds within 0.15 of reference rate, fixed deterministic order) →
  PROPERTY: pure allocation function over a boundary list and a target-rate vector; determinism
  is directly comparable across two runs.
- 12.6-12.8 (new: duration clamp 0.1-0.6s, centred, limited to the shorter adjoining shot) →
  PROPERTY: pure function of two shot lengths and a measured duration.
- 12.9 (new: drawn only from frames already shown) → EDGE_CASE: enforced by construction in the
  planner (the transition window is derived from, and bounded by, the two adjoining shots), so
  this is checked as a boundary condition on the planner's output rather than a separate
  property.
- 12.10 (new: switching transitions on/off leaves duration, audio, word timing unchanged) →
  PROPERTY: explicit invariant in the requirement text.
- 12.14 (new: mid-transition frame difference ≤5% between preview and export) → INTEGRATION: a
  real-render pixel comparison, not an in-memory pure function.
- 13.1-13.8 (renumbered Structure: hook move + length trims) → PROPERTY. 13.3 ("moving the
  Hook_Line leaves duration unchanged") and 13.6-13.8 (whole-line trims only, hook excluded, 60%
  cap) are explicit invariants in the requirement text.
- 15.1, 15.5-15.9 (renumbered Style_Applier purity, override preservation, Not_Measured
  passthrough) → PROPERTY.
- 17.5-17.7 (renumbered apply/remove round trip, idempotence, dimension on/off round trip) →
  PROPERTY (all three are explicitly named as properties/invariants in the requirement text).
- 21.1, 21.2, 21.11, 21.12 (renumbered render-plan-unchanged-without-style, old-settings-defaults,
  StyleProfile JSON round trip, EditSettings JSON round trip) → PROPERTY (21.11/21.12 explicitly
  named).
- 23.4-23.16 (renumbered measurement accuracy against known synthetic values, now explicitly
  including 23.15-23.16's transition-kind/rate/duration accuracy and false-positive-rate targets)
  → PROPERTY in the "for all synthetic references, measured value within tolerance of known
  value" sense, but run against a small, checked-in ffmpeg-generated corpus rather than 100
  purely in-memory random inputs (video decoding is not free — see the Testing Strategy's hybrid
  note), consistent with the original design's treatment of this requirement.
- 24.1-24.6 (renumbered "match or explain" over the applied Render_Plan/EditSettings, now
  explicitly spanning all ten dimensions including Transitions, 24.6 restates the
  duration/audio/word-timing invariant at the whole-edit level) → PROPERTY, composing the
  per-dimension properties above plus the invariants already named (every subtitle/headline word
  traceable to the transcript or Hook_Caption; duration equals Automatic_Edit minus trimmed time;
  trims land on line boundaries and exclude the hook; transitions leave duration/audio/word
  timing unchanged at the whole-edit level, not just per-boundary).
- 26.1-26.6 (new, Release_Gate/Beta label) → EXAMPLE: a deterministic function of a small,
  enumerable set of pass/fail check results (all tests, Requirement 23 accuracy, Requirement 20
  phone timing/battery/thermal on both reference phones, Requirement 21 load test, Requirement 25
  human evaluation) to a gate decision — a truth table over ≤6 booleans, not worth randomized
  iteration.

</details>

### Reflection on redundant properties

Several prework candidates collapse:

- 13.3 (hook move preserves duration) is subsumed by the general reordering invariant proved by
  Decision 1: reordering a list never changes the sum of its elements' lengths. Stated once
  below (segment-reordering property), it is not restated per-trim.
- 6.13 (words-per-chunk clamp) and 6.15 (position/scale clamp) and 7.4 (headline duration clamp)
  and 5.6 (punch-in strength clamp) and 10.4 (colour clamp) and 12.6 (transition duration clamp)
  are all instances of the same shape ("applied value is always within the documented range
  regardless of measured input") — kept as six separate properties below (the clamp properties)
  because they validate different requirements and different fields, but implemented with one
  shared property-test helper (`expectClamped(applyFn, field, min, max)`) to avoid six
  near-duplicate test bodies.
- 17.5 (apply-then-remove round trip) and 17.6 (idempotence) and 17.7 (dimension on/off round
  trip) are kept distinct: round-trip and idempotence are different algebraic properties (one is
  "f⁻¹(f(x)) = x", the other is "f(f(x)) = f(x)") even though both exercise `applyStyle`/
  `removeStyle`, and 17.7 exercises per-dimension toggling (now including Transitions as a tenth
  toggle target) rather than whole-profile apply/remove.
- 15.5 (keep user-set overrides) and 15.6 (leave Not_Measured dimensions unchanged) are kept
  separate: they are different inputs (an override map vs. a dimension status) to the same
  function, each independently falsifiable.
- 21.11 and 21.12 (StyleProfile and EditSettings JSON round trips) are kept separate because they
  are different types with independent codecs; a bug in one does not imply a bug in the other.
- 12.4 (transition rate assignment within tolerance) and 12.10 (on/off leaves duration/audio/word
  timing unchanged) are kept separate from the general match-or-explain property (Property 22
  below): they are stronger, unconditional invariants (always true, not "true or explained"),
  while Property 22 is the weaker "within tolerance or explained" property that subsumes 12.17's
  Partly_Matched fallback.
- 6.4's nearest-preset search and 6.5's three gates are kept as one property (Property 4 below),
  not split, because the gate check is a precondition of the same scoring function, not an
  independently useful property on its own (a gate with no scoring behind it is meaningless).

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

### Property 4: The nearest Subtitle_Style is chosen by fewest differing features, gated styles only when their signal is present

*For any* measured `Subtitle_Features` record, the chosen `SubtitleStyle` is one of the 19
presets with the fewest feature mismatches against `presetLook(style)` among the styles eligible
for that record (`speakerBased` only if `hasSpeakerName`, `emoji` only if `hasEmoji`, `bilingual`
only if `twoLanguageLines`), ties broken toward the style listed first in `SubtitleStyle`'s
declaration order; and for any feature record exactly equal to one preset's own features, that
preset (or an earlier-listed preset with identical features) is chosen.

**Validates: Requirements 6.4, 6.5**

### Property 5: Subtitle words-per-chunk is always clamped to 1-6

*For any* measured `wordsPerChunk` value, the applied `subtitleWordsPerChunk` is within `[1, 6]`
and matches the measured value when already in range, and it is applied identically to original
and dubbed subtitle chunk lists.

**Validates: Requirements 6.13, 6.17**

### Property 6: Subtitle position and scale are always clamped

*For any* measured subtitle centre and text height, the applied `subtitleX` is within `[0.2,
0.8]`, `subtitleY` within `[0.1, 0.95]`, and `subtitleScale` within `[0.6, 1.8]`.

**Validates: Requirements 6.15**

### Property 7: Headline duration is always clamped to 1.5-6 seconds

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

**Validates: Requirements 13.3**

### Property 10: Length trims only remove whole transcript lines, never the hook, and stop at the 60% cap

*For any* set of `Transcript_Line`s with priorities and a target reduction, the trims chosen by
the Structure dimension (a) each start and end exactly at a `Transcript_Line` boundary, (b) never
include the Hook_Line's line index, (c) are chosen in ascending priority order, and (d) stop
being added once the trims chosen so far would remove more than 60% of the speech duration the
edit kept before trimming.

**Validates: Requirements 13.5, 13.6, 13.7, 13.8**

### Property 11: Transition kinds are assigned within tolerance of the reference's rates, deterministically

*For any* list of eligible Shot_Boundaries/Framing_Changes and any target rate vector over the
five Transition_Kinds, the share of boundaries assigned each kind is within 0.15 of that kind's
target rate whenever enough boundaries exist to make this possible, and running the assignment
twice on the same boundary list and target rates always produces the identical assignment
(determinism).

**Validates: Requirements 12.4, 12.5**

### Property 12: Each transition's duration is clamped and never exceeds the shorter adjoining shot

*For any* pair of adjoining shot lengths and any measured median duration for a Transition_Kind,
the assigned `PlanTransition.durationS` is within `[0.1, 0.6]` and is at most the shorter of the
two adjoining shot lengths, and the transition is centred on the boundary (half its duration
drawn from the end of the outgoing shot, half from the start of the incoming shot).

**Validates: Requirements 12.6, 12.7, 12.8**

### Property 13: Switching transitions on or off never changes duration, audio or word timing

*For any* `Render_Plan` built from a `StructurePlan` with a non-empty `transitions` list, the
plan's total duration, its audio track, and the timestamp of every spoken word are identical
whether `transitionsOn` is `true` or `false` (only which frames are drawn at each boundary
differs).

**Validates: Requirements 12.10**

### Property 14: Applying a style preserves every override the user set before applying

*For any* `EditSettings` with a non-empty `overrides` map and any `StyleProfile`, applying the
style yields `EditSettings` whose `overrides` map is unchanged (same keys, same values) unless
the applied dimension explicitly recomputes that exact item id.

**Validates: Requirements 15.5**

### Property 15: A Not_Measured dimension never changes settings

*For any* `EditSettings` and any `StyleProfile` dimension whose status is `notMeasured`, applying
that dimension (whether alone or as part of applying the whole profile) returns `EditSettings`
identical to the input for every field that dimension would otherwise touch.

**Validates: Requirements 15.6**

### Property 16: Apply then remove with no change in between restores the original settings exactly

*For any* `EditSettings` and any `StyleProfile`, calling `applyStyle` and then immediately
`removeStyle` with no other change in between produces `EditSettings` equal to the original
(round-trip property).

**Validates: Requirements 17.5**

### Property 17: Applying the same style profile twice is the same as applying it once

*For any* `EditSettings` and any `StyleProfile`, applying the profile to the result of already
having applied it produces `EditSettings` equal to applying it once (idempotence).

**Validates: Requirements 17.6**

### Property 18: Switching a dimension off then on again restores that dimension's settings

*For any* applied `StyleProfile` and any one of its ten dimensions (including Transitions),
switching that dimension off and then on again (with no other change in between) produces
`EditSettings` equal to the state before the toggle (round-trip property).

**Validates: Requirements 17.7**

### Property 19: A project without an applied style builds the same render plan as before this feature

*For any* clips, analysis results and `EditSettings` with `appliedStyle == null`, the `RenderPlan`
JSON produced is byte-for-byte identical to the plan produced by the pre-feature `buildRenderPlan`
call with the same inputs (no new fields leak into the JSON when no style is applied).

**Validates: Requirements 21.1**

### Property 20: StyleProfile JSON round-trips through the printer and parser

*For any* valid `StyleProfile`, including one with a non-empty `transitions` dimension, parsing
the JSON written by the printer yields a `StyleProfile` equal to the original.

**Validates: Requirements 21.11**

### Property 21: EditSettings JSON round-trips including every new field

*For any* `EditSettings` that uses the new fields (subtitle colours, uppercase, punch-in
strength, ducking depth, colour strength, `transitionsOn`, applied style with length trims and
transitions), reading the saved JSON back gives an `EditSettings` equal to the original.

**Validates: Requirements 21.12**

### Property 22: Every switched-on dimension matches within tolerance or is explained

*For any* `StyleProfile` and `Raw_Clips`, after applying every switched-on dimension (all ten,
including Transitions and the chosen Subtitle_Style), each dimension's effect measured back out
of the resulting `RenderPlan`/`EditSettings` is within the Requirement 23 tolerance of the
`StyleProfile`'s measured value, or that dimension's `DimensionStatus` is `partlyMatched` with a
non-empty reason ("match or explain" property).

**Validates: Requirements 24.1**

### Property 23: Styled duration equals the Automatic_Edit duration minus only the switched-on trims

*For any* `StyleProfile` and `Raw_Clips`, the Styled_Edit's duration equals the duration of the
Automatic_Edit built with the same Pace and cut switches, minus exactly the speech time removed
by the Length_Trims that are switched on.

**Validates: Requirements 24.3**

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
| 1.9 | Share_Intent carries one video Uri | project picker screen (projects with ≥1 video clip, newest first), then the normal flow |
| 1.12 | Share_Intent (`ACTION_SEND_MULTIPLE`) carries more than one video Uri | Problem_Message "only one reference video can be used at a time" + action to open the file picker instead |
| 1.13 | Share_Intent carries a video while no project has a video clip | Problem_Message "the reference needs a project with at least one video clip" |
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
| 2.12 | a `ShareResult`/`Intent` carries text and no video Uri (Link_Share) | Problem_Message "links cannot be used as a reference" + the save-to-phone/screen-recording explanation; no analysis starts |
| 2.13 | Link_Share received | no HTTP/network call is made anywhere in the handling path (verified by the recording-HTTP-client widget test) |
| 2.14 | `StyleMeasurement.tooFewShotBoundaries` | `TransitionsStyle` → `notMeasured("too few cuts to tell")` |
| 3.2 | user declines Rights_Confirmation | flow closes, no `analyzeReference` call is ever made |
| 3.6 | analysis finishes/fails/cancels | `ReferenceAnalyzer.run`'s `finally` block deletes its temp dir (mirrors `EnhanceController`'s upload-cut cleanup pattern) |
| 19.2 | user taps Cancel | `tasks.cancel(taskId)` (existing `TaskRegistry` mechanism); coroutine cancellation is cooperative and checked between frame samples, matching `AudioExtractor`'s existing cancellation granularity |
| 19.3/19.4 | analysis throws | Problem_Message with reason + "Try again" re-runs `analyzeReference` from scratch (no partial state is resumed, since the native call is a single bounded suspend function, not a resumable job like clip analysis) |
| 19.9 | app closed mid-analysis | nothing persisted mid-flight by design (no DB row is written until the profile is fully built), so on reopen the flow simply isn't resumed and the entry point shows its normal state — equivalent to "shown as stopped" since there is nothing to show as running |
| 19.10/19.11 | analysis requested during export, or a second analysis requested | `StyleController` serializes with a single in-flight `Future?` guard, matching `EditorController`'s single-flight patterns elsewhere (e.g. `_measure`) |
| 20.5/20.7 | low storage / OOM during analysis | `freeBytes` checked before starting (existing Pigeon method); native side wraps the analysis in bounded buffers and surfaces `REF_OUT_OF_MEMORY` on `OutOfMemoryError`, caught and rethrown as `FlutterError` like other native calls |
| 20.9 | phone reports severe thermal status during analysis | `ReferenceAnalyzer` polls `DeviceInfo.thermalStatus()` every 2s and surfaces `REF_TOO_WARM`; Problem_Message "the phone is too warm" + "Try again" once cooled |
| 21.9 | estimated Line_Priorities queue wait exceeds 60s | backend returns `429 AI_BUSY` with `retry_after_seconds`; Style_Summary shows Structure as waiting with that time |

Backend errors for Line_Priorities reuse `app/api/errors.py`'s existing envelope and the
`RETRYABLE` set pattern from `project_ai.py` (`AI_UNAVAILABLE`, `AI_TIMEOUT`, `AI_FAILED`,
`AI_INVALID_OUTPUT`, plus new `AI_DAILY_CAP`, which is **not** retryable until the next UTC day,
and `AI_BUSY`, which **is** retryable after `retry_after_seconds` — Req 20.16, 20.18, 20.19,
21.9).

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

- `mobile/test/style/style_profile_codec_test.dart` — Property 20 (round trip, including the
  `transitions` dimension), plus `ParseError` field-naming example tests (Req 21.8) and the
  older/newer schema version example tests (Req 21.9/21.10).
- `mobile/test/style/style_applier_test.dart` — Properties 1, 3, 4, 5, 6, 7, 8, 14, 15, 16, 17, 18.
- `mobile/test/style/structure_planner_test.dart` — Properties 2, 9, 10.
- `mobile/test/style/transition_planner_test.dart` (new) — Properties 11, 12, 13; plus example
  tests for the "all Hard_Cuts → transitions off" case (Req 13.15) and the Not_Matched "other
  kind" case (Req 13.18).
- `mobile/test/style/render_plan_reorder_test.dart` — Property 16 (no-style-applied plan is
  byte-identical to pre-feature output — this is a regression property run against the *existing*
  `render_plan_test.dart` fixtures, if present, or new equivalent fixtures), plus example tests
  for the reordering itself (one hook-move example with subtitle/caption/image overlays present,
  asserting their output times shift correctly — a concrete instance of Decision 1's reasoning).
- `mobile/test/style/edit_settings_codec_test.dart` — Property 21, plus Req 21.2's "old file
  loads with reproduce-old-behaviour defaults" example test (a fixture JSON missing every new
  field, including `transitionsOn` defaulting to `false`).
- `mobile/test/style/style_summary_integration_test.dart` — ProviderContainer-based tests
  (pattern from `test/enhance_test.dart`) for Req 15.3 (one undo step for Apply), 15.9 (new
  suggestions re-applied without a new undo step), 16.3/16.5/16.6 (switch defaults, on/off undo
  steps), 17.1-17.4 (undo, Remove style, replace an existing style).
- `mobile/test/style/reference_picker_flow_test.dart` — widget tests for every Problem_Message
  branch in the Error Handling table (Req 2.1-2.14, 19.2-19.11), using a `FakeMediaEngine`
  extending the existing fake-based test pattern (`test/fakes.dart`).
- `mobile/test/style/share_intent_test.dart` (new) — widget/controller tests for Req 1.9-1.13 and
  2.12-2.13 (project picker routing, multiple-videos message, no-eligible-project message,
  Link_Share message, zero network calls on a Link_Share — recording-HTTP-client assertion).
- `mobile/android/app/src/test/.../ShareIntentParserTest.kt` (new) — Kotlin unit tests of the
  `ACTION_SEND`/`ACTION_SEND_MULTIPLE`/text-share parsing logic against constructed `Intent`
  fixtures (one video, many videos, text only, no extras), independent of Flutter.
- `mobile/test/style/saved_styles_test.dart` — Req 18.1-18.7 example tests including the 50-style
  cap and deletion on `removeAllProjects()`.
- `mobile/test/style/measurement_accuracy_test.dart` — Properties 22, 23 against the synthetic
  corpus; Req 23.4-23.17 as per-dimension checks against `ffmpeg`-generated fixtures, now
  including one fixture per Transition_Kind plus a Hard_Cuts-only fixture (Req 23.2, 23.15-23.16)
  and one fixture per Subtitle_Style (Req 23.3, 23.8-23.9) (new
  `scripts/make-style-fixtures.ps1`, following the existing `scripts/run-*.ps1` convention,
  generates cuts-every-N-seconds / zoom-step / drawtext-subtitle / cross-dissolve / fade-to-black
  / zoompan / slide-push / flash / music-bed videos with known parameters into a fixtures dir
  consumed by both the Dart test, via a thin native test harness invoking `analyzeReference`, and
  documented for device/CI execution since it requires running the Android native code — this
  test class is tagged to run only on-device like the existing `scripts/run-enhance-timing.ps1`-
  class tests, not in plain `flutter test`).
- `mobile/test/style/transition_render_parity_test.dart` (new, device-tagged) — Req 13.14: for
  each Transition_Kind, renders the same `Composition` through both `CompositionPlayer`-style
  frame extraction and `Transformer` export, and diffs the frame at the transition's midpoint
  (mean pixel difference ≤5%).
- `backend/tests/test_line_priorities.py` — mirrors `test_ai_providers.py`'s structure: provider
  success/failure paths, quota (separate bucket from `max_project_ai_per_day`, limit boundary at
  exactly 5/day), the daily spend cap (`test_spend.py`, new), the queue back-pressure `AI_BUSY`
  branch at the 60-second estimate boundary, and the "exactly one priority per line, missing
  lines default to 0.5" validator property.
- `backend/tests/test_spend.py` — `check_daily_cap` unit tests (under/at/over cap, across the
  UTC-day boundary).
- `scripts/run-line-priorities-load-test.py` (new) — the Load_Test_Harness (Req 21.4-21.11): run
  manually against a staging deployment built from `docker-compose.aws.yml`, not part of the
  `pytest`/`flutter test` CI suites (it needs a live multi-container deployment and, for 30
  requests, a real Gemini key) — results are written to `docs/AI_EVALUATION.md`.
- `backend/tests/test_release_gate.py` (new) — Req 26.1-26.6: a pure function
  `release_gate.decide(checks: GateChecks) -> GateDecision` over the small enumerable set of
  pass/fail flags (automated tests, Req 23 accuracy, Req 20 device targets on both phones, Req 21
  load test, Req 25 evaluation, evaluation-set-supplied), tested with example cases covering each
  flag false in turn and the all-true case; this function is what `docs/RELEASE_CHECKLIST.md`'s
  process and the Beta-label flag (`kReferenceStyleBeta`, see Components: UI) are driven from
  conceptually, even though the actual flip is a manual constant per Req 16.9's "Style_Summary
  shows the Beta label while any Requirement 25 target is unmet" and Req 26.3's "owner evaluates
  and flips a flag" model stated in the original design.

**Device/manual verification (Req 20, 21, 23, 25; not automatable in CI):** the existing Z Flip 4
+ `sf-bench` container workflow is reused: `scripts/run-style-analysis-timing.ps1` (wall time,
memory, temp storage), plus the same script's battery-drop and thermal-status measurements (Req
20.1-20.4, 20.8-20.9), and Flutter's existing `FrameTiming` instrumentation for the 30fps check
(Req 20.6), run on both the Reference_Main_Phone and the Reference_Low_End_Phone.
`scripts/run-line-priorities-load-test.py` (Req 21) runs against the staging Lightsail-sized
deployment. The human-review evaluation (Req 25) and `AI_EVALUATION.md` logging are process
steps, not automated tests, and are out of scope for this design's automated test suite — they
gate removal of the Beta label (Req 26), tracked as a follow-up task once the feature ships and
the owner supplies or approves the 20-video Evaluation_Set.

## File-by-file change list

**New — Mobile (Dart):**
- `mobile/lib/features/style/style_profile.dart`
- `mobile/lib/features/style/style_analyzer.dart`
- `mobile/lib/features/style/style_applier.dart`
- `mobile/lib/features/style/structure_planner.dart`
- `mobile/lib/features/style/transition_planner.dart`
- `mobile/lib/features/style/line_priorities_api.dart`
- `mobile/lib/features/style/saved_styles.dart`
- `mobile/lib/features/style/style_controller.dart`
- `mobile/lib/features/style/style_summary_sheet.dart`
- `mobile/lib/features/style/reference_picker_flow.dart`
- `mobile/lib/features/style/share_intent.dart` — `StreamProvider<ShareResult>` wrapping the
  `MethodChannel("dev.storyforge/share")` listener (Decision 5).

**New — Mobile (native, `media_engine`):**
- `mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine/ReferenceAnalyzer.kt`
- `.../ShotDetector.kt`
- `.../TransitionDetector.kt`
- `.../TransitionOverlay.kt`
- `.../TextRegionDetector.kt`
- `.../StyleMeasurement`/`TransitionMeasurement` additions in `Messages.g.kt` (generated)

**New — Mobile (native, app shell, not `media_engine` — see Decision 5):**
- `mobile/android/app/src/main/kotlin/dev/storyforge/storyforge_mobile/ShareIntentParser.kt` —
  pure parser from an `Intent` to `ShareResult(videoUris, text)`, unit-testable without Flutter.
- `mobile/android/app/src/test/kotlin/dev/storyforge/storyforge_mobile/ShareIntentParserTest.kt`

**Modified — Mobile (Dart):**
- `mobile/lib/features/editor/render_plan.dart` — `buildRenderPlan` gains an optional
  `leadSegmentIds` parameter and an optional `transitions` parameter (`Map<String,
  PlanTransitionSpec>` keyed by boundary id); segment-list post-processing step for reordering
  and transition-metadata attachment.
- `mobile/lib/features/edit/edit_settings.dart` — new fields listed in Data Models, including
  `transitionsOn`; `fromJson`/`toJson`/`copyWith` extended.
- `mobile/lib/features/edit/edit_controller.dart` — `_plan`/`_planWith` consume
  `settings.appliedStyle.structure` to build `leadSegmentIds`, synthesize `cut.trim`/`zoom.step`
  items alongside existing `allItems(...)` output, and attach each `PlanTransition` to its
  boundary when `settings.transitionsOn` is true.
- `mobile/lib/features/edit/suggestions.dart` — new item kinds `cut.trim`, `zoom.step` recognized
  by `itemOn`/`categoryOn` (both fold into the existing `cuts` category, consistent with how
  `cut.retake`/`cut.offtopic` already work); transitions are not a suggestion item (they attach
  to existing segment joins, not to a new timeline item), so no new `categoryOn` entry is needed
  for them — their per-item switch lives in `appliedStyle.structure.transitions[i].on`.
- `mobile/lib/features/edit/editor_v2_screen.dart` — new "Match a reference" / applied-style chip
  in the top action row.
- `mobile/lib/app/router.dart` or app bootstrap — wires the `share_intent.dart` listener once at
  startup so a share received while the app is already open (`onNewIntent`, `singleTop`) is
  routed the same as a cold-start share.
- `mobile/lib/core/db/app_database.dart` — `SavedStyles` table, `schemaVersion = 4`, migration
  step `if (from < 4) await m.createTable(savedStyles);`.
- `mobile/lib/core/device_storage.dart` — `removeAllProjects()` deletes `savedStyles` rows too.
- `mobile/packages/media_engine/pigeon/messages.dart` — `StyleMeasurement`/
  `TransitionMeasurement` classes, `analyzeReference` host method (regenerate via documented
  `dart run pigeon` command).

**Modified — Mobile (native):**
- `mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine/MediaEnginePlugin.kt`
  — wire `analyzeReference` to `ReferenceAnalyzer.run`, using the existing `TaskRegistry`/
  cancellation pattern.
- `mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine/Plan.kt` —
  `PlanSegment` gains an optional `transitionOut: PlanTransitionSpec?` field (kind + duration);
  parsed from the manifest's new `transitions` array, additive and defaulted to `null`.
- `mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine/PlanComposition.kt`
  — adds `TransitionOverlay` to the shared `OverlayEffect` list (unconditionally, like
  `VideoOverlay`, not `forExport`-gated like `SubtitleOverlay`/`ImageOverlay` — see Decision 4).
- `mobile/android/app/src/main/AndroidManifest.xml` — new `ACTION_SEND`/`ACTION_SEND_MULTIPLE`
  intent filters on `MainActivity` for `video/*` and `text/plain` (Decision 5).
- `mobile/android/app/src/main/kotlin/dev/storyforge/storyforge_mobile/MainActivity.kt` —
  overrides `onNewIntent`, reads the launch `Intent` in `configureFlutterEngine`, forwards parsed
  `ShareResult`s over the new `MethodChannel`.

**New — Backend:**
- `backend/app/api/v1/line_priorities.py`
- `backend/app/services/spend.py`
- `backend/migrations/versions/0009_line_priority_jobs.py`
- `backend/tests/test_line_priorities.py`
- `backend/tests/test_spend.py`
- `backend/tests/test_release_gate.py`

**Modified — Backend:**
- `backend/app/db/models.py` — `LinePriorityJob` table.
- `backend/app/ai/edit_brain.py` — `rank_lines`, `validate_priorities`, `StandInEditBrain` (load
  test only), schema/prompt constants.
- `backend/app/workers/clip_tasks.py` — `run_line_priorities` task.
- `backend/app/workers/celery_app.py` — route the new task to the `clips` queue (same
  `clips-worker` service and `--concurrency=2 -Q clips,voice` as `run_project_ai`; no new worker
  container).
- `backend/app/config.py` — `max_active_line_priorities`, `max_line_priorities_per_day` (default
  5, floor 3 per Req 21.2), `ai_daily_spend_cap_usd`, `gemini_cost_per_call_usd`.
- `backend/app/api/errors.py` — no change needed; `AI_DAILY_CAP` and `AI_BUSY` fit the existing
  `_CODES`/`_RETRYABLE` mechanism via a plain `HTTPException(429, ...)`, consistent with how
  `quota.py` already raises.

**New — test fixtures / scripts:**
- `scripts/make-style-fixtures.ps1` — generates synthetic references for all ten dimensions,
  including one fixture per Transition_Kind and one per Subtitle_Style.
- `scripts/run-style-analysis-timing.ps1`
- `scripts/run-line-priorities-load-test.py`
- `mobile/test/style/*_test.dart` (listed in Testing Strategy)
- `mobile/test/style/prop.dart`

**Docs to update per engineering steering ("update docs whenever behaviour/config/API changes"):**
- `storyforge-ai-studio/API_CONTRACT.md` — new `/line-priorities-jobs` endpoints, including the
  `AI_BUSY`/`retry_after_seconds` response shape and the separate daily-limit bucket.
- `storyforge-ai-studio/docs/ARCHITECTURE_V2.md` — note the Style_Analyzer as a fifth on-device
  native responsibility alongside probe/thumbnails/face-detection/preview-export, and the new
  Share_Intent entry point into the app.
- `storyforge-ai-studio/backend/.env.example` — `AI_DAILY_SPEND_CAP_USD`, cost-per-call constants,
  `MAX_LINE_PRIORITIES_PER_DAY`.
- `storyforge-ai-studio/docs/AI_EVALUATION.md` — new sections for the Requirement 23 synthetic
  accuracy run (including transitions and subtitle styles), the Requirement 22 load test results,
  the Requirement 20 device timing/battery/thermal results, and the Requirement 25 human
  evaluation on the owner-supplied Evaluation_Set — each dated, with app version and server size,
  per Requirement 26's Release_Gate record-keeping rule.
- `storyforge-ai-studio/docs/RELEASE_CHECKLIST.md` — add the Release_Gate checklist items from
  Requirement 26 (all automated tests, Requirement 23 accuracy including transitions, Requirement
  20 device targets on both reference phones, Requirement 22 load test, Requirement 25 human
  evaluation) and the rule that the Beta label stays on `kReferenceStyleBeta = true` until every
  item passes and the owner has supplied or approved the 20-video Evaluation_Set.

## Release_Gate and the Beta label (Requirement 26)

The Release_Gate is not a running service — it is a checklist plus one compile-time flag,
consistent with Requirement 26's framing ("clear rules for when the feature goes to the 100
testers and when the Beta label comes off") and with how the original design already treats the
Beta badge (`kReferenceStyleBeta`, Components: UI). Two gates, two different thresholds:

1. **Gate to testers** (Req 26.1-26.2): every existing and new automated test passes (CI), every
   Synthetic_Reference accuracy test of Requirement 23 passes — including the five
   Transition_Kinds and the 19 Subtitle_Styles added by this revision — the Requirement 20
   device timing/memory/temp-storage/battery/thermal/frame-rate targets are met on both the
   Reference_Main_Phone and the Reference_Low_End_Phone, and the Requirement 22 load test passes.
   `docs/RELEASE_CHECKLIST.md` gets one checklist item per bullet above; a build only goes to the
   100 testers once every item is checked, each with a link to its evidence (test run, script
   output) recorded in `docs/AI_EVALUATION.md`.
2. **Gate to remove Beta** (Req 26.3-26.6): additionally requires the Requirement 25 human
   evaluation to pass against the owner-supplied or owner-approved 20-video Evaluation_Set. Until
   the owner has supplied or approved that set, the evaluation is recorded as "not run" in
   `docs/AI_EVALUATION.md` and the Beta label stays on regardless of how well the automated gate
   above did (Req 26.6) — `kReferenceStyleBeta` is a single manually-flipped `const bool`
   (Components: UI), flipped only after a human (the owner or whoever runs the Requirement 25
   review) confirms every Requirement 25 target in `docs/AI_EVALUATION.md`, not by any automated
   process, since the evaluation itself is a human-review process (reviewer judgments, Req 25.5-
   25.7) that cannot be computed. `backend/tests/test_release_gate.py`'s pure `decide()` function
   documents the gate's boolean logic precisely (useful for code review and for the checklist's
   wording) but is not wired to actually flip anything — the owner's sign-off is.
3. **Record-keeping** (Req 26.7): every gate decision — pass or block — is appended to
   `docs/AI_EVALUATION.md` with its date, the app version, and which checks it relied on, so the
   gate's history is auditable even though the gate itself has no runtime component.

## Owner-supplied Evaluation_Set (Requirement 25)

The 20-video Evaluation_Set (Req 25.1: talking-head videos spanning the 19 Subtitle_Styles, with
and without music, with and without pictures, each of the five Transition_Kinds, Vertical and
Landscape shapes, English/Hindi/Hinglish speech) is supplied or approved by the owner — this
design does not source or license reference videos itself, consistent with Requirements Decision
13 ("needs the owner to supply or approve 20 real reference videos"). What this design provides
is the harness that consumes that set once it exists:

- `docs/AI_EVALUATION.md` gains a checklist of the Evaluation_Set's required coverage (one row
  per Subtitle_Style, per Transition_Kind, per language, per shape) so the owner can verify
  coverage before human review starts, rather than discovering a gap after reviewers have spent
  time on it.
- The human labelling and the ≥3-reviewer comparison process (Req 25.2-25.7) are manual steps
  documented in `docs/AI_EVALUATION.md` following the same structure the existing AI-quality
  evaluation protocol already uses (human-corrected labels, per-slice metrics, a stated release
  gate) — this feature adds a dedicated "Match a reference evaluation" section rather than
  replacing that existing protocol.
- Nothing in the automated test suite depends on the Evaluation_Set existing; the suite is green
  with it absent, and the Release_Gate simply records the Beta label as unremovable until it is
  supplied (Req 26.6).
