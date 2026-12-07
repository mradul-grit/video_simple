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
        _rebuild();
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
    final order = [for (final c in _clips) c.id];
    final items = _withDub(allItems(_analysis.results, order, s, ai: _analysis.ai), s);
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

  RenderPlan _planWith(EditSettings s, List<EditItem> items, Map<String, EnhancedClip> ai) {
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
          end: i.kind == 'image' ? imageEnd(i, layoutOf(i)) : i.end,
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
    return buildRenderPlan(
      projectId: projectId,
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
      suggestions: suggestions,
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
    _history.undo();
    _rebuild();
    _schedulePersist();
  }

  void redo() {
    if (!_history.canRedo) return;
    _history.redo();
    _rebuild();
    _schedulePersist();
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
