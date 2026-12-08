import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../analysis/analysis_runner.dart';
import '../analysis/clip_result.dart';
import '../dub/dub_controller.dart';
import '../enhance/enhance_controller.dart';
import '../enhance/enhance_models.dart';
import '../projects/clip_importer.dart';
import '../projects/output_format.dart';
import '../editor/render_plan.dart';
import '../style/structure_planner.dart';
import '../style/style_applier.dart' as applier;
import '../style/style_profile.dart';
import '../style/transition_planner.dart';
import 'clip_stats.dart';
import 'edit_settings.dart';
import 'subtitle_extras.dart';
import 'subtitle_look.dart';
import 'subtitle_translation.dart';
import 'image_library.dart';
import 'suggestions.dart';
import 'user_media.dart';

/// Everything the editor screen draws.
@immutable
class EditorState {
  const EditorState({
    required this.loaded,
    required this.clips,
    required this.settings,
    required this.items,
    required this.plan,
    required this.results,
    required this.canUndo,
    required this.canRedo,
    this.cleanVoice = const {},
    this.studioVoice = const {},
  });

  static const empty = EditorState(
    loaded: false,
    clips: [],
    settings: EditSettings(),
    items: [],
    plan: null,
    results: {},
    canUndo: false,
    canRedo: false,
  );

  final bool loaded;
  final List<ClipRow> clips;
  final EditSettings settings;
  final List<EditItem> items;
  final RenderPlan? plan;
  final Map<String, ClipResult> results;
  final bool canUndo;
  final bool canRedo;
  final Map<String, String> cleanVoice;
  final Map<String, String> studioVoice;

  /// Every video has its analysis (photos have none).
  bool get analysed => clips.isNotEmpty && clips.every((c) => c.isImage || results.containsKey(c.id));
  double get sourceSeconds => clips.fold<double>(0, (a, c) => a + c.durationMs / 1000);
  double get outputSeconds => plan?.durationS ?? sourceSeconds;

  Iterable<EditItem> ofKind(String kind) => items.where((i) => i.kind == kind);
  bool isOn(EditItem i) => itemOn(i, settings);

  /// Seconds removed by the cuts that are on.
  double get cutSeconds => (sourceSeconds - outputSeconds).clamp(0, double.infinity).toDouble();
}

class EditorController extends Notifier<EditorState> {
  EditorController(this.projectId);

  final String projectId;
  late SettingsHistory _history;
  ProjectAnalysis _analysis = const ProjectAnalysis(results: {}, cleanVoice: {}, studioVoice: {});
  List<ClipRow> _clips = const [];
  final Map<String, ClipStats> _stats = {};
  final Map<String, ({double x, double y})> _faces = {};
  ImageLibraryState _images = const ImageLibraryState();
  String _preset = 'reels';
  ProjectDubs _dubs = const ProjectDubs();
  ProjectEnhancements _ai = const ProjectEnhancements();
  int _maxShort = 1080;
  bool _compare = false;
  Timer? _save;
  late AppDatabase _db;

  String get _docKey => 'v2:$projectId';

  @override
  EditorState build() {
    _history = SettingsHistory(const EditSettings());
    _db = ref.read(databaseProvider);
    ref.onDispose(() {
      _save?.cancel();
      unawaited(_persist());
    });
    ref.listen(localClipsProvider(projectId), (_, next) {
      final clips = next.value;
      if (clips != null) {
        _clips = clips;
        _rebuild();
      }
    });
    ref.listen(projectAnalysisDataProvider(projectId), (_, next) {
      final a = next.value;
      if (a != null) {
        _analysis = a;
        // New analysis or AI results: the applied style is worked out again, in place (no undo step).
        if (!_reapplyStyle()) _rebuild();
      }
    });
    ref.listen(localProjectProvider(projectId), (_, next) {
      final preset = next.value?.outputPreset;
      if (preset != null && preset != _preset) {
        _preset = preset;
        _rebuild();
      }
    });
    ref.listen(dubProvider(projectId), (_, next) {
      _dubs = next;
      _rebuild();
    });
    ref.listen(imageLibraryProvider(projectId), (_, next) {
      _images = next;
      _rebuild();
    });
    ref.listen(subtitleTranslationProvider(projectId), (_, next) {
      _second = next;
      _rebuild();
    });
    ref.listen(enhanceProvider(projectId), (_, next) {
      _ai = next;
      _rebuild();
    });
    ref.listen(deviceProfileProvider, (_, next) {
      final m = maxShortSide(next.value);
      if (m != _maxShort) {
        _maxShort = m;
        _rebuild();
      }
    }, fireImmediately: true);
    unawaited(_load());
    return EditorState.empty;
  }

  Future<void> _load() async {
    final db = _db;
    final row = await (db.select(db.editDocs)..where((d) => d.projectId.equals(_docKey))).getSingleOrNull();
    if (row != null) {
      try {
        _history = SettingsHistory(EditSettings.fromJson((jsonDecode(row.json) as Map).cast()));
      } on Object {
        // A settings file from an older version: start from the defaults.
      }
    }
    final repo = ref.read(localProjectsRepoProvider);
    _preset = (await repo.project(projectId))?.outputPreset ?? _preset;
    _clips = await repo.clips(projectId);
    _rebuild(loaded: true);
    unawaited(_measure());
  }

  /// Per clip, in the background: brightness and colour from the thumbnail (auto light) and
  /// the face position (framing, zoom, light centre). Faces are stored so this runs once.
  Future<void> _measure() async {
    final store = ref.read(analysisStoreProvider);
    final engine = ref.read(mediaEngineProvider);
    for (final c in [..._clips]) {
      var changed = false;
      if (!_stats.containsKey(c.id) && c.thumbnailPath != null) {
        final s = await measureThumbnail(c.thumbnailPath!);
        if (s != null) {
          _stats[c.id] = s;
          changed = true;
        }
      }
      if (!_faces.containsKey(c.id) && !c.isImage) {
        var face = await store.face(projectId, c.id);
        if (face == null) {
          try {
            final f = await engine.detectFace(c.uri);
            face = {'found': f.found, 'x': f.x, 'y': f.y, 'w': f.w, 'h': f.h, 'hits': f.hits, 'samples': f.samples};
            await store.saveFace(projectId, c.id, face);
          } on Object {
            face = null; // unreadable now: try again next time the editor opens
          }
        }
        if (face != null && face['found'] == true) {
          // Frame on the eyes, a little above the face centre.
          final y = (face['y'] as num).toDouble() - 0.08 * (face['h'] as num).toDouble();
          _faces[c.id] = (x: (face['x'] as num).toDouble(), y: y.clamp(0.0, 1.0).toDouble());
          changed = true;
        }
      }
      if (!ref.mounted) return;
      if (changed) _rebuild();
    }
  }

  void _rebuild({bool? loaded}) {
    final s = _history.current;
    final items = [..._baseItems(s), ..._styleItems(s)];
    // Comparing: the same edit with the original pictures (no enhancement, no AI pictures).
    final shown = _compare ? s.copyWith(enhance: EnhanceLevel.off, aiEnhance: false) : s;
    final plan = _clips.isEmpty ? null : _plan(shown, items);
    state = EditorState(
      loaded: loaded ?? state.loaded,
      clips: _clips,
      settings: s,
      items: items,
      plan: plan,
      results: _analysis.results,
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
      cleanVoice: _analysis.cleanVoice,
      studioVoice: _analysis.studioVoice,
    );
    if (s.images) Future.microtask(() => _syncImages(s, items));
    if (s.subtitles && s.subtitleStyle == SubtitleStyle.bilingual) Future.microtask(() => _syncSecond(s, items));
  }

  /// Every suggestion item of the project for [s], without the items of an applied style.
  List<EditItem> _baseItems(EditSettings s) {
    final order = [for (final c in _clips) c.id];
    return _withDub(allItems(_analysis.results, order, s, ai: _analysis.ai), s);
  }

  /// The `cut.trim` and `zoom.step` items of the applied style (none without one).
  List<EditItem> _styleItems(EditSettings s) {
    final a = s.appliedStyle;
    if (a == null) return const [];
    return structureItems(a.structure, lines: _lines());
  }

  List<TranscriptLine> _lines() => transcriptLines(_analysis.results, [for (final c in _clips) c.id]);

  /// The dub chosen in [s], when it is on this phone.
  LanguageDub? _activeDub(EditSettings s) {
    final lang = s.dubLanguage;
    final d = lang == null ? null : _dubs[lang];
    return d != null && d.ready ? d : null;
  }

  /// Dubbed: subtitles in the new language, and cuts that never remove dubbed words.
  List<EditItem> _withDub(List<EditItem> items, EditSettings s) {
    final dub = _activeDub(s);
    if (dub == null) return items;
    final speech = {
      for (final e in dub.segments.entries) e.key: [for (final g in e.value) (g.start, g.end)],
    };
    return [
      ...cutsForDub([
        for (final i in items)
          if (i.kind != 'subtitle') i,
      ], speech),
      for (final c in _clips)
        if (dub.segments[c.id] case final segs?)
          ...dubSubtitleChunks(
            dub.language,
            c.id,
            [for (final g in segs) (start: g.start, end: g.end, text: g.text)],
            maxWords: s.subtitleWordsPerChunk,
            maxChars: chunkMaxChars(s.subtitleWordsPerChunk),
          ),
    ];
  }

  /// With pictures on: find candidates for every moment and fetch the chosen (or first) one.
  void _syncImages(EditSettings s, List<EditItem> items) {
    if (!ref.mounted) return;
    final moments = [
      for (final i in items)
        if (i.kind == 'image') i,
    ];
    if (moments.isEmpty) return;
    final lib = ref.read(imageLibraryProvider(projectId).notifier);
    unawaited(lib.ensureCandidates(moments));
    for (final m in moments) {
      final pick = s.imagePicks[m.id];
      if (!itemOn(m, s) || pick?.ownPath != null) continue;
      final c = _images.candidateFor(m.id, pick);
      if (c != null) unawaited(lib.download(c));
    }
  }

  /// The plan, with AI pictures for the clips whose picture covers every part the edit uses.
  RenderPlan _plan(EditSettings s, List<EditItem> items) {
    final base = _planWith(s, items, const {});
    if (!s.aiEnhance || !_ai.clips.values.any((c) => c.ready)) return base;
    final used = usedRanges(base);
    final ai = <String, EnhancedClip>{
      for (final c in _ai.clips.values)
        if (used[c.clipId] case final r? when c.covers(r.start, r.end)) c.clipId: c,
    };
    return ai.isEmpty ? base : _planWith(s, items, ai);
  }

  /// The AI picture's length; older records (before it was measured) use the part it covers.
  static double _aiDuration(EnhancedClip c) => c.durationS > 0 ? c.durationS : c.endS - c.offsetS + 0.1;

  /// A picture's end in clip time: its layout's range, or the applied style's picture time.
  static double _imageEnd(EditItem i, ImageLayout layout, AppliedStyle? a) {
    final t = a != null && a.onDimensions.contains('pictures') ? a.pictureOnScreenS : null;
    return t == null ? imageEnd(i, layout) : i.start + t.clamp(layout.minS, layout.maxS).toDouble();
  }

  static bool _isHookCaption(PlanSuggestion g) => g.kind == 'caption' && g.payload['hook'] == true;

  /// [lead] is for the style planner, which asks for plans with its own lead spans; otherwise the
  /// applied style's Hook_Line move is used.
  RenderPlan _planWith(EditSettings s, List<EditItem> items, Map<String, EnhancedClip> ai, {List<LeadSpan>? lead}) {
    final applied = s.appliedStyle;
    final leadSpans = lead ?? (applied == null ? const <LeadSpan>[] : hookLeadSpans(applied.structure, _lines()));
    final transitions =
        applied == null
            ? const <String, PlanTransitionSpec>{}
            : transitionSpecs(applied.structure.transitions, transitionsOn: s.transitionsOn);
    final subtitleStyle = {'style': s.subtitleStyle.name, 'x': s.subtitleX, 'y': s.subtitleY, 'scale': s.subtitleScale};
    final look = resolveLook(s);
    // Speakers get colours in the order their names first appear in the clip list.
    final speakerColor = <String, int>{};
    for (final c in _clips) {
      final n = s.subtitleSpeakers[c.id]?.trim();
      if (n != null && n.isNotEmpty) {
        speakerColor.putIfAbsent(n, () => speakerPalette[speakerColor.length % speakerPalette.length]);
      }
    }
    ImageLayout layoutOf(EditItem i) => s.imagePicks[i.id]?.layout ?? ImageLayout.full;
    final original = keepsOriginalFrame(_preset);
    final formatSize = outputSize(_preset, [
      for (final c in _clips)
        (
          size: c.rotation % 180 == 90 ? (width: c.height, height: c.width) : (width: c.width, height: c.height),
          isImage: c.isImage,
        ),
    ]);
    final size = scaledOutput(formatSize, s.outputQuality.shortSide, maxShort: _maxShort);
    final suggestions = [
      for (final i in items)
        PlanSuggestion(
          id: i.id,
          kind: i.kind,
          clipId: i.clipId,
          start: i.start,
          end: i.kind == 'image' ? _imageEnd(i, layoutOf(i), applied) : i.end,
          // A picture that is not on the phone yet is left out until it arrives.
          status:
              itemOn(i, s) && (i.kind != 'image' || _images.fileFor(i.id, s.imagePicks[i.id]) != null) ? 'on' : 'off',
          payload: switch (i.kind) {
            'subtitle' => _subtitlePayload(i, s, look, subtitleStyle, speakerColor),
            'caption' => {
              ...i.payload,
              'text': s.subtitleEdits[i.id] ?? i.payload['text'],
              'style': 'caption',
              'y': 0.13,
              'scale': 0.8,
            },
            'image' => {
              ...i.payload,
              'path': _images.fileFor(i.id, s.imagePicks[i.id]),
              'layout': layoutOf(i).name,
              'x': (s.imagePicks[i.id] ?? const ImagePick()).centreX,
              'y': s.imagePicks[i.id]?.centreY ?? layoutOf(i).defaultY,
              'scale': s.imagePicks[i.id]?.size ?? 1.0,
            },
            _ => i.payload,
          },
        ),
    ];
    RenderPlan build(List<PlanSuggestion> sg) => buildRenderPlan(
      projectId: projectId,
      leadSpans: leadSpans,
      transitions: transitions,
      clips: [
        for (final c in _clips)
          PlanClip(
            id: c.id,
            uri: c.uri,
            durationS: c.durationMs / 1000,
            width: c.width,
            height: c.height,
            rotation: c.rotation,
            fps: c.fps,
            hasAudio: c.hasAudio,
            isHdr: c.isHdr,
            stats: _stats[c.id],
            isImage: c.isImage,
            videoUri: ai[c.id]?.path,
            videoOffsetS: ai[c.id]?.offsetS ?? 0,
            videoDurationS: ai[c.id] == null ? 0 : _aiDuration(ai[c.id]!),
          ),
      ],
      suggestions: sg,
      media: [
        for (final m in s.userMedia)
          PlanMedia(
            id: m.id,
            kind: m.kind.name,
            path: m.path,
            clipId: m.clipId,
            srcStart: m.clipStart,
            duration: m.duration,
            layout: m.layout,
            x: m.x,
            y: m.y,
            scale: m.scale,
            srcW: m.srcW,
            srcH: m.srcH,
            crop: m.crop,
            volume: m.volume,
            muted: m.muted,
            hasAudio: m.hasAudio,
            srcDuration: m.srcDuration,
          ),
      ],
      settings: PlanSettings(
        voiceVolume: s.voiceVolume,
        width: size.width,
        height: size.height,
        switches: {'light': s.light != LightPreset.off, 'music': s.music && s.musicTrack != null},
        voiceMode: _activeDub(s) != null ? 'dub' : s.voice.name,
        voiceFiles:
            _activeDub(s) != null
                ? {..._analysis.cleanVoice, ..._activeDub(s)!.files} // photos and silent clips keep theirs
                : switch (s.voice) {
                  VoiceMode.off => const {},
                  VoiceMode.clean => _analysis.cleanVoice,
                  VoiceMode.studio => _analysis.studioVoice.isEmpty ? _analysis.cleanVoice : _analysis.studioVoice,
                },
        // The "Video" format never crops: whole frames, fitted, no punch-in zoom.
        reframe: s.reframe && !original,
        faces: _faces,
        autoZoom: !original && s.autoZoom && items.any((i) => i.kind.startsWith('cut.') && itemOn(i, s)),
        zoomIn: s.punchInStrength,
        lightPreset: s.light.planName,
        enhance: s.enhance.name,
        subtitleLook: look.toJson(),
        lightStrength: s.lightStrength,
        music:
            s.musicTrack == null
                ? null
                : MusicChoice(path: s.musicTrack!, volume: s.musicVolume, duckDb: -s.musicDuckDepthDb),
        colourAdjust: _colourAdjust(s),
        speechByClip:
            _activeDub(s) != null
                ? {
                  for (final e in _activeDub(s)!.segments.entries) e.key: [for (final g in e.value) (g.start, g.end)],
                }
                : {for (final e in _analysis.results.entries) e.key: e.value.speech},
      ),
    );

    final plan = build(suggestions);
    // The Hook_Caption is shown from the start of the edit for the style's duration: it is placed
    // on the first piece that plays (captions do not change the timeline, so one pass is enough).
    final hookS = applied != null && applied.onDimensions.contains('headline') ? applied.hookDurationS : null;
    if (hookS == null || plan.timeline.segments.isEmpty || !suggestions.any(_isHookCaption)) return plan;
    final first = plan.timeline.segments.first;
    return build([
      for (final g in suggestions)
        _isHookCaption(g)
            ? PlanSuggestion(
              id: g.id,
              kind: g.kind,
              clipId: first.clipId,
              start: first.srcStart,
              end: first.srcStart + hookS,
              status: g.status,
              payload: g.payload,
            )
            : g,
    ]);
  }

  /// The applied style's warmth, contrast and saturation change scaled by the strength; null when
  /// there is none (no style, strength 0, or a style that asks for no change).
  static ({double warmth, double contrast, double saturation})? _colourAdjust(EditSettings s) {
    final a = s.appliedStyle;
    final k = s.colourAdjustStrength.clamp(0.0, 1.0).toDouble();
    if (a == null || k == 0) return null;
    return (warmth: a.colourWarmth * k, contrast: a.colourContrast * k, saturation: a.colourSaturation * k);
  }

  /// Whether the picture is enhanced at all (on-phone or an AI picture in use).
  bool get hasEnhancement =>
      _history.current.enhance != EnhanceLevel.off ||
      (_history.current.aiEnhance && _ai.clips.values.any((c) => c.ready));

  /// While true the preview shows the original pictures (not part of undo).
  void setCompare(bool on) {
    if (on == _compare) return;
    _compare = on;
    _rebuild();
  }

  /// Translated second lines (Bilingual style), per language and subtitle id.
  SubtitleTranslations _second = const SubtitleTranslations();

  static String _subtitleText(EditItem i, EditSettings s) =>
      (s.subtitleEdits[i.id] ?? i.payload['text'] ?? '') as String;

  /// The language the subtitles are in: the dub's, or what the analysis heard.
  String? _subtitleLanguage(EditSettings s) =>
      _activeDub(s)?.language ?? [for (final c in _clips) _analysis.results[c.id]?.language].nonNulls.firstOrNull;

  /// Bilingual style: translate the subtitle lines that have no second line in the chosen language.
  void _syncSecond(EditSettings s, List<EditItem> items, {bool retry = false}) {
    final lang = s.subtitleSecondLanguage;
    if (!ref.mounted || lang == null) return;
    final wanted = {
      for (final i in items)
        if (i.kind == 'subtitle') i.id: (text: _subtitleText(i, s), seconds: i.end - i.start),
    };
    if (wanted.isEmpty) return;
    final lib = ref.read(subtitleTranslationProvider(projectId).notifier);
    unawaited(lib.ensure(lang, _subtitleLanguage(s), wanted, retry: retry));
  }

  /// Tries the translation again after it failed.
  void retrySecondLines() => _syncSecond(_history.current, state.items, retry: true);

  /// One subtitle line for the plan: its text and place, plus what the style needs.
  Map<String, Object?> _subtitlePayload(
    EditItem i,
    EditSettings s,
    SubtitleLook look,
    Map<String, Object?> place,
    Map<String, int> speakerColor,
  ) {
    final text = _subtitleText(i, s);
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final speaker = look.speaker ? s.subtitleSpeakers[i.clipId]?.trim() : null;
    final emoji = look.emoji ? emojiFor(words) : null;
    final lang = s.subtitleSecondLanguage;
    final second = look.bilingual && lang != null ? _second.lineFor(lang, i.id, text) : null;
    return {
      ...i.payload,
      'text': text,
      ...place,
      if (look.highlightMode == SubtitleHighlight.keywords) 'keys': keywordIndices(words),
      if (emoji != null) 'emoji': emoji,
      if (speaker != null && speaker.isNotEmpty) 'speaker': speaker,
      if (speaker != null && speakerColor[speaker] != null) 'speaker_color': speakerColor[speaker],
      if (second != null) 'second': second,
    };
  }

  // ---- Changes ----

  String? _lastKey;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Applies a change. Changes with the same [coalesce] key within a second (a slider being
  /// dragged) replace each other instead of filling the undo history.
  void update(EditSettings Function(EditSettings s) change, {String? coalesce}) {
    final next = change(_history.current);
    final now = DateTime.now();
    if (coalesce != null && coalesce == _lastKey && now.difference(_lastAt).inMilliseconds < 1000) {
      _history.replaceCurrent(next);
    } else {
      _history.push(next);
    }
    _lastKey = coalesce;
    _lastAt = now;
    _rebuild();
    _schedulePersist();
  }

  void toggleItem(EditItem item) => update((s) {
    // What the item would be with no override: flipping back to it removes the override.
    final base = itemOn(item, s.copyWith(overrides: {...s.overrides}..remove(item.id)));
    return s.toggleItem(item.id, currentlyOn: itemOn(item, s), categoryOn: base);
  });

  /// The user dragged or pinched the subtitles on the preview (all subtitles share one place).
  void placeSubtitles(double x, double y, double scale) =>
      update((s) => s.copyWith(subtitleX: x, subtitleY: y, subtitleScale: scale));

  /// The user dragged or pinched a picture on the preview.
  void placeImage(String momentId, double x, double y, double scale) =>
      momentId.startsWith('um:')
          ? updateMedia(momentId, (m) => m.copyWith(x: x, y: y, scale: scale))
          : update(
            (s) => s.copyWith(
              imagePicks: {
                ...s.imagePicks,
                momentId: (s.imagePicks[momentId] ?? const ImagePick()).placed(x: x, y: y, scale: scale),
              },
            ),
          );

  // ---- Media the user added (pictures, GIFs, videos) ----

  /// The clip and clip second playing at output time [t]: where an added item is anchored, so it
  /// keeps its moment when cuts change. Walks the segments in playing order (output time), so it
  /// stays right when a moved Hook_Line makes a clip play out of source order.
  ({String clipId, double src})? anchorAt(double t) {
    final segs = state.plan?.timeline.segments ?? const <PlanSegment>[];
    if (segs.isEmpty) return null;
    for (final s in segs) {
      if (t >= s.outStart && t < s.outEnd) return (clipId: s.clipId, src: s.srcStart + (t - s.outStart));
    }
    final last = segs.last;
    return t < segs.first.outStart
        ? (clipId: segs.first.clipId, src: segs.first.srcStart)
        : (clipId: last.clipId, src: last.srcEnd);
  }

  /// Output second at which [m] appears now (null while its moment is cut out).
  double? outputStartOf(UserMedia m) => state.plan?.timeline.timeOf(m.clipId, m.clipStart);

  /// Adds [m] so that it appears at output second [at]. Returns its id, or null with no clips.
  String? addMedia(UserMedia Function(String clipId, double clipStart) make, double at) {
    final a = anchorAt(at);
    if (a == null) return null;
    final m = make(a.clipId, a.src);
    update((s) => s.copyWith(userMedia: [...s.userMedia, m]));
    return m.id;
  }

  void updateMedia(String id, UserMedia Function(UserMedia m) change, {String? coalesce}) => update(
    (s) => s.copyWith(userMedia: [for (final m in s.userMedia) m.id == id ? change(m) : m]),
    coalesce: coalesce,
  );

  void removeMedia(String id) => update(
    (s) => s.copyWith(
      userMedia: [
        for (final m in s.userMedia)
          if (m.id != id) m,
      ],
    ),
  );

  /// Moves [id] to output second [t].
  void moveMediaTo(String id, double t) {
    final a = anchorAt(t);
    if (a != null) updateMedia(id, (m) => m.copyWith(clipId: a.clipId, clipStart: a.src), coalesce: 'media-start:$id');
  }

  void undo() {
    if (!_history.canUndo) return;
    final before = _history.current.appliedStyle;
    _history.undo();
    _followStylePreset(before, _history.current.appliedStyle);
    _rebuild();
    _schedulePersist();
  }

  void redo() {
    if (!_history.canRedo) return;
    final before = _history.current.appliedStyle;
    _history.redo();
    _followStylePreset(before, _history.current.appliedStyle);
    _rebuild();
    _schedulePersist();
  }

  // ---- Applied style (reference style) ----

  StyleProfile? _styleProfile;
  Map<int, double>? _priorities;
  String? _prioritiesMissingReason;
  applier.StyleApplication? _application;

  /// The outcome of the last apply, dimension switch or re-apply in this session (null after
  /// reopening the project until the style is derived again): statuses and notes per dimension.
  applier.StyleApplication? get styleApplication => _application;

  /// The profile the applied style comes from, while this session knows it.
  StyleProfile? get styleProfile => _styleProfile;

  /// Tells the controller which profile the stored applied style comes from (after reopening a
  /// project), so new analysis, AI results and priorities can re-apply it. Changes nothing itself.
  void bindStyleProfile(StyleProfile? profile, {Map<int, double>? priorities, String? prioritiesMissingReason}) {
    _styleProfile = profile;
    _priorities = priorities;
    _prioritiesMissingReason = prioritiesMissingReason;
    if (profile == null) _application = null;
  }

  /// Binds [profile] to the stored applied style of a reopened project and works the style out
  /// again in place (no undo step), so the statuses and notes of the Style_Summary are known.
  /// Returns them, or null when there is no applied style or the project is not loaded yet.
  applier.StyleApplication? restoreStyle(StyleProfile profile) {
    bindStyleProfile(profile);
    if (_history.current.appliedStyle == null || !state.loaded) return null;
    _reapplyStyle();
    return _application;
  }

  /// New Line_Priorities (or the reason they are missing): the applied style is worked out again
  /// in place, without a new undo step.
  void setLinePriorities(Map<int, double>? priorities, {String? missingReason}) {
    _priorities = priorities;
    _prioritiesMissingReason = missingReason;
    _reapplyStyle();
  }

  /// Applies [profile] with the dimensions in [onDimensions] as one undo step. The output preset,
  /// when the style changes it, goes through the project's preset setter. Replaces a style that is
  /// already applied. Returns the statuses and notes for the Style_Summary.
  applier.StyleApplication applyStyleProfile(
    StyleProfile profile,
    Set<String> onDimensions, {
    Map<int, double>? priorities,
    String? prioritiesMissingReason,
  }) {
    _styleProfile = profile;
    _priorities = priorities;
    _prioritiesMissingReason = prioritiesMissingReason;
    final s = _history.current;
    final app = applier.applyStyle(profile, s, onDimensions: onDimensions, preset: _preset, inputs: _styleInputs(s));
    _commitStyle(app);
    return app;
  }

  /// Removes the applied style as one undo step: what the user changed since stays, the rest and the
  /// output preset go back to before the style. Does nothing without an applied style.
  void removeAppliedStyle() {
    final s = _history.current;
    if (s.appliedStyle == null) return;
    final r = applier.removeStyle(s, preset: _preset);
    _styleProfile = null;
    _application = null;
    _storePreset(r.preset);
    update((_) => r.settings);
  }

  /// Switches one dimension of the applied style off or on as one undo step. Returns null when the
  /// controller does not know the profile (see [bindStyleProfile]); a switch that changes nothing
  /// adds no undo step.
  applier.StyleApplication? setStyleDimension(String dimension, {required bool on}) {
    final profile = _styleProfile;
    final s = _history.current;
    if (profile == null || s.appliedStyle == null) return null;
    final app = applier.setStyleDimension(
      profile,
      s,
      dimension,
      on: on,
      preset: _preset,
      inputs: _styleInputs(s, user: s.appliedStyle!.userTransitions),
    );
    if (_sameSettings(app.settings, s) && app.preset == _preset) {
      _application = app;
      return app;
    }
    _commitStyle(app);
    return app;
  }

  // ---- Per-item switches of the applied style (Requirements 12.16, 13.11) ----

  /// Switches the planned transition [id] on or off as one undo step; off makes its boundary a hard
  /// cut. Does nothing when there is no such transition or it already is so.
  void setTransitionOn(String id, bool on) => _updateStructure(
    (p) =>
        p.transitions.any((t) => t.id == id && t.on != on)
            ? p.copyWith(transitions: [for (final t in p.transitions) t.id == id ? t.copyWith(on: on) : t])
            : p,
  );

  /// Sets the kind of the planned transition [id], as one undo step.
  void setTransitionKind(String id, TransitionKind kind) => _updateApplied(
    (a) =>
        a.structure.transitions.any((t) => t.id == id && t.kind != kind)
            ? a.copyWith(
              structure: a.structure.copyWith(
                transitions: [for (final t in a.structure.transitions) t.id == id ? t.copyWith(kind: kind) : t],
              ),
              userTransitions: a.userTransitions.copyWith(kinds: {...a.userTransitions.kinds, id: kind}),
            )
            : a,
    coalesce: 'transitionKind:$id',
  );

  /// Sets the duration of every planned transition to [seconds], limited to 0.1 to 0.6 s. A
  /// transition between two short shots is shortened to the shorter shot when the plan is built.
  /// Dragging the control is one undo step.
  void setTransitionDuration(double seconds) {
    final d = double.parse(seconds.clamp(kMinTransitionS, kMaxTransitionS).toStringAsFixed(2));
    _updateApplied(
      (a) =>
          a.structure.transitions.any((t) => t.durationS != d) || a.userTransitions.durationS != d
              ? a.copyWith(
                structure: a.structure.copyWith(
                  transitions: [for (final t in a.structure.transitions) t.copyWith(durationS: d)],
                ),
                userTransitions: a.userTransitions.copyWith(durationS: d),
              )
              : a,
      coalesce: 'transitionDuration',
    );
  }

  /// Switches the Hook_Line move (the strongest line first) on or off as one undo step. Does
  /// nothing when the style has found no hook line. A re-apply and a dimension switch keep an off
  /// choice for the same line (see carryStructureSwitches).
  void setHookMoveOn(bool on) =>
      _updateStructure((p) => p.hookLineId != null && p.hookMoveOn != on ? p.copyWith(hookMoveOn: on) : p);

  /// Sets the share of [kind] among the edit's transitions (0 to 1; the other kinds give way when
  /// the total would pass 1, the rest is hard cuts) and plans the transitions again over the edit's
  /// shot boundaries, as one undo step per drag. A transition the user switched off by id stays
  /// off. The mix is kept in the applied style, so a re-apply keeps it. Kinds picked one by one
  /// give way to the new mix; the chosen duration stays.
  void setTransitionShare(TransitionKind kind, double share) {
    final a = _history.current.appliedStyle;
    final segments = state.plan?.timeline.segments;
    if (a == null || segments == null) return;
    final boundaries = shotBoundaries(segments);
    final n = eligibleBoundaryCount(boundaries);
    final was = a.userTransitions.mix ?? transitionMixOf(a.structure.transitions, n);
    final mix = mixWithShare(was, kind, share);
    final user = a.userTransitions.copyWith(mix: mix, clearKinds: true);
    final medians = _styleProfile?.transitions.medianDurationS ?? const <TransitionKind, double>{};
    final planned = assignTransitions(boundaries, mix, medians).transitions;
    final off = {
      for (final t in a.structure.transitions)
        if (!t.on) t.id,
    };
    final next = [for (final t in applyUserTransitions(planned, user)) off.contains(t.id) ? t.copyWith(on: false) : t];
    _updateApplied(
      (a) => a.copyWith(structure: a.structure.copyWith(transitions: next), userTransitions: user),
      coalesce: 'transitionMix:${kind.key}',
    );
  }

  void _updateStructure(StructurePlan Function(StructurePlan p) change, {String? coalesce}) => _updateApplied((a) {
    final next = change(a.structure);
    return next == a.structure ? a : a.copyWith(structure: next);
  }, coalesce: coalesce);

  void _updateApplied(AppliedStyle Function(AppliedStyle a) change, {String? coalesce}) {
    final a = _history.current.appliedStyle;
    if (a == null) return;
    final next = change(a);
    if (next == a) return;
    update((s) => s.copyWith(appliedStyle: next), coalesce: coalesce);
  }

  static bool _sameSettings(EditSettings a, EditSettings b) => jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  void _commitStyle(applier.StyleApplication app) {
    _application = app;
    _storePreset(app.preset);
    update((_) => app.settings);
  }

  /// Stores the project's output preset through the preset setter when it changed.
  void _storePreset(String preset) {
    if (preset == _preset) return;
    _preset = preset;
    unawaited(ref.read(localProjectsRepoProvider).setOutputPreset(projectId, preset));
  }

  /// Undo and redo move the style's preset change with them, unless the user changed the preset
  /// since (it is then left alone).
  void _followStylePreset(AppliedStyle? before, AppliedStyle? after) {
    final String? from = before?.appliedPreset ?? after?.prePreset;
    final String? to = after != null ? after.appliedPreset : before?.prePreset;
    if (to != null && from == _preset) _storePreset(to);
  }

  /// Works the applied style out again with the data now available (analysis, AI results,
  /// priorities) and replaces the current settings in place: no undo step. False when nothing
  /// changed (or there is no style or profile), so the caller still rebuilds.
  bool _reapplyStyle() {
    final profile = _styleProfile;
    final s = _history.current;
    final a = s.appliedStyle;
    if (profile == null || a == null || _clips.isEmpty || !state.loaded) return false;
    final app = applier.withCarriedSwitches(
      applier.applyStyle(
        profile,
        s,
        onDimensions: a.onDimensions,
        preset: _preset,
        inputs: _styleInputs(s, user: a.userTransitions),
      ),
      a.structure,
    );
    _application = app;
    if (_sameSettings(app.settings, s) && app.preset == _preset) return false;
    _storePreset(app.preset);
    _history.replaceCurrent(app.settings);
    _rebuild();
    _schedulePersist();
    return true;
  }

  /// What the style applier needs to know about this project.
  applier.StyleInputs _styleInputs(EditSettings s, {UserTransitions user = UserTransitions.empty}) {
    final order = [for (final c in _clips) c.id];
    final firstVideo = _clips.where((c) => !c.isImage).firstOrNull;
    final turned = firstVideo != null && firstVideo.rotation % 180 == 90;
    final plan = state.plan;
    final starts = <String, double>{};
    for (final seg in plan?.timeline.segments ?? const <PlanSegment>[]) {
      starts.putIfAbsent(seg.clipId, () => seg.outStart - seg.srcStart);
    }
    return applier.StyleInputs(
      userTransitions: user,
      items: _baseItems(s),
      firstClipShape:
          firstVideo == null
              ? null
              : turned
              ? applier.classifyShape(firstVideo.height, firstVideo.width)
              : applier.classifyShape(firstVideo.width, firstVideo.height),
      clipStartS: starts,
      clips: [
        for (final c in _clips)
          if (_stats[c.id] case final st?) applier.ClipLook.fromStats(st),
      ],
      results: _analysis.results,
      clipOrder: order,
      // The same plan the preview uses, so the lengths the style works with are the real ones.
      buildPlan: (settings, items, lead) {
        final extra = [
          for (final i in items)
            if (i.kind == 'cut.trim' || i.kind == 'zoom.step') i,
        ];
        return _planWith(settings, [..._baseItems(settings), ...extra], const {}, lead: lead);
      },
      priorities: _priorities,
      prioritiesMissingReason: _prioritiesMissingReason,
      hook: _analysis.ai?.hook,
    );
  }

  void _schedulePersist() {
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 400), () => unawaited(_persist()));
  }

  Future<void> _persist() async {
    final db = _db;
    await db
        .into(db.editDocs)
        .insertOnConflictUpdate(
          EditDocsCompanion.insert(
            projectId: _docKey,
            json: jsonEncode(_history.current.toJson()),
            updatedAt: DateTime.now(),
          ),
        );
  }
}

final editorProvider = NotifierProvider.autoDispose.family<EditorController, EditorState, String>(EditorController.new);
