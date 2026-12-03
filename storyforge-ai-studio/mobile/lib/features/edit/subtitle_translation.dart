import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/auth_interceptor.dart';
import '../../core/config.dart';
import '../../core/files.dart';
import '../../core/providers.dart';
import '../projects/clip_importer.dart';

/// One caption line sent for translation: its index in the request, its text and how long it shows.
typedef SubtitleLineIn = ({int i, String text, double seconds});

/// Translates caption lines into [target] on the StoryForge server; returns text by line index.
typedef SubtitleTranslate =
    Future<Map<int, String>> Function(String? source, String target, List<SubtitleLineIn> lines);

/// Lines per request (the server takes up to 400).
const subtitleTranslateBatch = 200;

final subtitleTranslateProvider = Provider<SubtitleTranslate>((ref) {
  final dio = Dio(
    BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 150)),
  );
  dio.interceptors.add(
    AuthRetryInterceptor(dio, ({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force)),
  );
  return (source, target, lines) async {
    final base = ref.read(apiBaseUrlProvider);
    final token = ref.read(sessionProvider.notifier).currentToken;
    try {
      final r = await dio.post(
        '$base${AppConfig.apiPrefix}/subtitle-translations',
        data: {
          'source': source,
          'target': target,
          'lines': [
            for (final l in lines) {'i': l.i, 'text': l.text, 'seconds': l.seconds},
          ],
        },
        options: Options(headers: {if (token != null) 'Authorization': 'Bearer $token'}),
      );
      return {
        for (final l in ((r.data as Map)['lines'] as List).cast<Map>()) (l['i'] as num).toInt(): l['text'] as String,
      };
    } on DioException catch (e) {
      final detail = (e.response?.data is Map) ? (e.response!.data as Map)['detail'] : null;
      if (e.response == null) throw ApiException("Can't reach the StoryForge server.", isConnection: true);
      throw ApiException(detail?.toString() ?? 'Translation failed (${e.response?.statusCode}).');
    }
  };
});

/// A translated line and the original text it was made from (an edited subtitle needs a new one).
@immutable
class SecondLine {
  const SecondLine(this.source, this.text);

  final String source;
  final String text;
}

/// Second lines of a project (Bilingual style), per language and subtitle id.
@immutable
class SubtitleTranslations {
  const SubtitleTranslations({this.lines = const {}, this.loading = const {}, this.errors = const {}});

  final Map<String, Map<String, SecondLine>> lines;
  final Set<String> loading;
  final Map<String, String> errors;

  /// The second line of subtitle [id] in [language], if it was made from [text].
  String? lineFor(String language, String id, String text) {
    final l = lines[language]?[id];
    return l != null && l.source == text ? l.text : null;
  }

  SubtitleTranslations copyWith({
    Map<String, Map<String, SecondLine>>? lines,
    Set<String>? loading,
    Map<String, String>? errors,
  }) =>
      SubtitleTranslations(lines: lines ?? this.lines, loading: loading ?? this.loading, errors: errors ?? this.errors);
}

/// Translated second lines, kept with the project (`<project>/subtitles/second_lines.json`), so
/// each line is translated once per language and works offline afterwards.
class SubtitleTranslationController extends Notifier<SubtitleTranslations> {
  SubtitleTranslationController(this.projectId);

  final String projectId;
  Future<void>? _loading;

  @override
  SubtitleTranslations build() {
    unawaited(_ensureLoaded());
    return const SubtitleTranslations();
  }

  Future<File> _file() async =>
      File('${(await ref.read(projectsDirProvider)()).path}/$projectId/subtitles/second_lines.json');

  Future<void> _ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    final lines = <String, Map<String, SecondLine>>{};
    try {
      final f = await _file();
      if (f.existsSync()) {
        final j = (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
        for (final e in j.entries) {
          lines[e.key] = {
            for (final l in (e.value as Map).entries)
              l.key as String: SecondLine((l.value as Map)['s'] as String, (l.value as Map)['t'] as String),
          };
        }
      }
    } on Object {
      // A damaged file: translate again when asked.
    }
    if (!ref.mounted || lines.isEmpty) return;
    state = state.copyWith(lines: {...lines, ...state.lines});
  }

  Future<void> _save() async {
    final j = {
      for (final e in state.lines.entries)
        e.key: {
          for (final l in e.value.entries) l.key: {'s': l.value.source, 't': l.value.text},
        },
    };
    await writeAtomic(await _file(), jsonEncode(j));
  }

  /// Translates the subtitles in [wanted] (id -> text and seconds on screen) that have no
  /// up-to-date line in [language]. Safe to call often: after a failure it waits for [retry].
  Future<void> ensure(
    String language,
    String? source,
    Map<String, ({String text, double seconds})> wanted, {
    bool retry = false,
  }) async {
    await _ensureLoaded();
    if (!ref.mounted || state.loading.contains(language)) return;
    if (!retry && state.errors.containsKey(language)) return;
    final have = state.lines[language] ?? const <String, SecondLine>{};
    final todo = [
      for (final e in wanted.entries)
        if (e.value.text.trim().isNotEmpty && have[e.key]?.source != e.value.text) e,
    ];
    if (todo.isEmpty) return;
    state = state.copyWith(loading: {...state.loading, language}, errors: {...state.errors}..remove(language));
    final translate = ref.read(subtitleTranslateProvider);
    final got = <String, SecondLine>{};
    String? error;
    try {
      for (var start = 0; start < todo.length; start += subtitleTranslateBatch) {
        final part = todo.sublist(start, math.min(start + subtitleTranslateBatch, todo.length));
        final out = await translate(source, language, [
          for (final (n, e) in part.indexed)
            (
              i: n,
              text: e.value.text.length > 300 ? e.value.text.substring(0, 300) : e.value.text,
              seconds: e.value.seconds.clamp(0.1, 60.0).toDouble(),
            ),
        ]);
        for (final (n, e) in part.indexed) {
          final t = out[n]?.trim();
          if (t != null && t.isNotEmpty) got[e.key] = SecondLine(e.value.text, t);
        }
      }
    } on Object catch (e) {
      error = e is ApiException ? e.message : 'Translation failed.';
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      lines:
          got.isEmpty
              ? null
              : {
                ...state.lines,
                language: {...?state.lines[language], ...got},
              },
      loading: {...state.loading}..remove(language),
      errors: error == null ? null : {...state.errors, language: error},
    );
    if (got.isNotEmpty) await _save();
  }
}

final subtitleTranslationProvider = NotifierProvider.autoDispose
    .family<SubtitleTranslationController, SubtitleTranslations, String>(SubtitleTranslationController.new);
