import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';
import '../../core/auth_interceptor.dart';
import '../../core/config.dart';
import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../../core/providers.dart';

/// Server state of one Line_Priorities job (`/api/v1/line-priorities-jobs`).
class LinePriorityJob {
  const LinePriorityJob({
    required this.id,
    required this.status,
    this.message,
    this.errorCode,
    this.retryable = false,
    this.result,
  });

  factory LinePriorityJob.fromJson(Map<String, dynamic> j) => LinePriorityJob(
    id: j['id'] as String,
    status: j['status'] as String,
    message: j['message'] as String?,
    errorCode: j['error_code'] as String?,
    retryable: j['retryable'] as bool? ?? false,
    result: (j['result'] as Map?)?.cast<String, dynamic>(),
  );

  final String id;
  final String status;
  final String? message;
  final String? errorCode;
  final bool retryable;
  final Map<String, dynamic>? result;

  bool get isDone => status == 'completed' || status == 'failed' || status == 'cancelled' || status == 'expired';
}

/// A refusal or failure from the Line_Priorities endpoints, with the fields the app needs.
class LinePrioritiesException extends ApiException {
  LinePrioritiesException(
    super.message, {
    super.statusCode,
    super.isConnection,
    this.code,
    this.retryable = false,
    this.limit,
    this.resetAt,
    this.retryAfterSeconds,
  });

  /// Server `error.code` (`AI_DAILY_CAP`, `DAILY_LIMIT`, `ACTIVE_LIMIT`, `AI_BUSY`, ...), if any.
  final String? code;

  /// Whether trying again can succeed (the server's flag).
  final bool retryable;
  final int? limit;

  /// When the daily bucket or the spend cap resets (UTC), if the server said.
  final DateTime? resetAt;
  final int? retryAfterSeconds;
}

/// The Structure dimension's view of the Line_Priorities.
@immutable
class LinePrioritiesResult {
  const LinePrioritiesResult.available(this.priorities, {this.fromCache = false})
    : reason = null,
      tryAgain = false,
      waitingForConnection = false,
      retryAfterSeconds = null;

  const LinePrioritiesResult.missing(
    String this.reason, {
    this.tryAgain = false,
    this.waitingForConnection = false,
    this.retryAfterSeconds,
  }) : priorities = null,
       fromCache = false;

  /// Priority per line number (1-based, across the clips in order), ready for `planStructure`.
  final Map<int, double>? priorities;

  /// Why the priorities are missing; pass to `planStructure` as `prioritiesMissingReason`.
  final String? reason;

  /// Show a "Try again" action for the Structure dimension (a retry can succeed).
  final bool tryAgain;

  /// Show Structure as waiting for a connection (no answer from the server).
  final bool waitingForConnection;
  final int? retryAfterSeconds;
  final bool fromCache;

  bool get isAvailable => priorities != null;
}

/// `{"<line>": p}` to `{line: p}`; entries that are not a line number and a finite number in 0..1 are skipped.
Map<int, double> parsePriorities(Object? raw) {
  final out = <int, double>{};
  if (raw is! Map) return out;
  raw.forEach((k, v) {
    final line = int.tryParse(k.toString());
    if (line == null || v is! num) return;
    final p = v.toDouble();
    if (!p.isFinite) return;
    out[line] = p.clamp(0.0, 1.0);
  });
  return out;
}

String _two(int n) => n.toString().padLeft(2, '0');

String _fmtReset(DateTime t) {
  final u = t.toUtc();
  return '${u.year}-${_two(u.month)}-${_two(u.day)} ${_two(u.hour)}:${_two(u.minute)} UTC';
}

class LinePrioritiesApi {
  LinePrioritiesApi({required this.baseUrl, required this.token, Dio? dio})
    : _dio =
          dio ??
          Dio(BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 30)));

  final String baseUrl;
  final String? Function() token;
  final Dio _dio;

  /// Keeps signed-in calls working across token expiry (see AuthRetryInterceptor).
  void enableTokenRefresh(TokenRefresh refresh) => _dio.interceptors.add(AuthRetryInterceptor(_dio, refresh));

  String get _api => '$baseUrl${AppConfig.apiPrefix}/line-priorities-jobs';
  Options get _auth => Options(headers: {if (token() != null) 'Authorization': 'Bearer ${token()}'});

  LinePrioritiesException _error(DioException e) {
    final status = e.response?.statusCode;
    final body = e.response?.data;
    if (status == 401) return LinePrioritiesException('Your session expired. Sign in again.', statusCode: 401);
    if (e.response == null) {
      return LinePrioritiesException(
        "Can't reach the StoryForge server ($baseUrl).",
        isConnection: true,
        retryable: true,
      );
    }
    final err = body is Map && body['error'] is Map ? (body['error'] as Map).cast<String, dynamic>() : null;
    final code = err?['code'] as String?;
    final serverMessage = err?['message'] ?? (body is Map ? body['detail'] : null);
    final limit = (err?['limit'] as num?)?.toInt();
    final retryAfter = (err?['retry_after_seconds'] as num?)?.toInt();
    final resetAt = DateTime.tryParse(err?['reset_at']?.toString() ?? '');
    final retryable = err?['retryable'] as bool? ?? (status == 429 || (status ?? 0) >= 500);
    final message = switch (code) {
      'AI_DAILY_CAP' =>
        'The daily AI limit is reached'
            '${resetAt == null ? '' : ', it resets at ${_fmtReset(resetAt)}'}.',
      'DAILY_LIMIT' =>
        'You have used all${limit == null ? '' : ' $limit'} of today\'s style matches'
            '${resetAt == null ? '' : ', the limit resets at ${_fmtReset(resetAt)}'}.',
      'ACTIVE_LIMIT' =>
        'Your earlier style rankings are still running${limit == null ? '' : ' (at most $limit at once)'}.',
      'AI_BUSY' => 'The server is busy${retryAfter == null ? '' : ', try again in $retryAfter seconds'}.',
      _ when status == 409 => 'The clip analysis is not finished yet.',
      _ when status == 503 => 'The StoryForge server cannot run this now. Try again shortly.',
      _ => serverMessage?.toString() ?? 'The line rankings request failed ($status).',
    };
    return LinePrioritiesException(
      message,
      statusCode: status,
      code: code,
      retryable: status == 409 ? false : retryable,
      limit: limit,
      resetAt: resetAt,
      retryAfterSeconds: retryAfter,
    );
  }

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on DioException catch (e) {
      throw _error(e);
    }
  }

  Map<String, dynamic> _map(Response<dynamic> r) => (r.data as Map).cast<String, dynamic>();

  /// Starts the ranking over the finished clip analyses (ids in clip order).
  Future<LinePriorityJob> create({required String projectId, required List<String> clipJobIds}) => _guard(() async {
    final r = await _dio.post(_api, data: {'client_project_id': projectId, 'clip_job_ids': clipJobIds}, options: _auth);
    return LinePriorityJob.fromJson(_map(r));
  });

  Future<LinePriorityJob> get(String id) =>
      _guard(() async => LinePriorityJob.fromJson(_map(await _dio.get('$_api/$id', options: _auth))));
}

const _kindLinePriorities = 'line_priorities_v1';

/// Keeps the Line_Priorities next to the project's other analysis data, with the clip jobs they
/// were made from, so they are asked for at most once per set of clip analyses (Req 20.14).
class LinePrioritiesStore {
  LinePrioritiesStore(this.db);

  final AppDatabase db;

  Future<void> save(String projectId, Map<String, dynamic> result, List<String> clipJobIds) => db.transaction(() async {
    await (db.delete(db.analysisResults)
      ..where((r) => r.projectId.equals(projectId) & r.clipId.isNull() & r.kind.equals(_kindLinePriorities))).go();
    await db
        .into(db.analysisResults)
        .insert(
          AnalysisResultsCompanion.insert(
            id: const Uuid().v4(),
            projectId: projectId,
            kind: _kindLinePriorities,
            json: jsonEncode({
              'version': result['version'] ?? 1,
              'priorities': result['priorities'],
              'clip_job_ids': clipJobIds,
            }),
            createdAt: DateTime.now(),
          ),
        );
  });

  /// The stored priorities when they were made from exactly [clipJobIds], else null.
  Future<Map<int, double>?> load(String projectId, List<String> clipJobIds) async {
    final row =
        await (db.select(db.analysisResults)
              ..where((r) => r.projectId.equals(projectId) & r.clipId.isNull() & r.kind.equals(_kindLinePriorities))
              ..limit(1))
            .getSingleOrNull();
    if (row == null) return null;
    try {
      final j = (jsonDecode(row.json) as Map).cast<String, dynamic>();
      final ids = (j['clip_job_ids'] as List?)?.cast<String>();
      if (!listEquals(ids, clipJobIds)) return null;
      final p = parsePriorities(j['priorities']);
      return p.isEmpty ? null : p;
    } on Object {
      return null;
    }
  }
}

/// Fetches the Line_Priorities once per set of clip analyses and maps every failure to a Structure
/// reason and a "Try again" flag (Req 13.13, 20.19, 21.3, 21.9).
class LinePrioritiesService {
  LinePrioritiesService({
    required this.api,
    required this.store,
    this.pollInterval = const Duration(seconds: 2),
    this.timeout = const Duration(minutes: 2),
  });

  final LinePrioritiesApi api;
  final LinePrioritiesStore store;
  final Duration pollInterval;
  final Duration timeout;

  final Map<String, Future<LinePrioritiesResult>> _inFlight = {};

  /// The cached priorities for [clipJobIds], or one request (shared by concurrent callers) when
  /// there are none yet. Never throws.
  Future<LinePrioritiesResult> load({required String projectId, required List<String> clipJobIds}) {
    if (clipJobIds.isEmpty) {
      return Future.value(const LinePrioritiesResult.missing('the AI pass has not run: no clip is analysed yet'));
    }
    final key = '$projectId|${clipJobIds.join(',')}';
    return _inFlight[key] ??= _run(projectId, clipJobIds).whenComplete(() {
      // A block body: returning the removed future would make whenComplete wait on itself.
      _inFlight.remove(key);
    });
  }

  Future<LinePrioritiesResult> _run(String projectId, List<String> ids) async {
    try {
      final cached = await store.load(projectId, ids);
      if (cached != null) return LinePrioritiesResult.available(cached, fromCache: true);
      var job = await api.create(projectId: projectId, clipJobIds: ids);
      final started = DateTime.now();
      while (!job.isDone) {
        if (DateTime.now().difference(started) > timeout) {
          return const LinePrioritiesResult.missing('the server took too long to rank the lines', tryAgain: true);
        }
        await Future<void>.delayed(pollInterval);
        job = await api.get(job.id);
      }
      if (job.status != 'completed') {
        final why = job.message?.isNotEmpty == true ? job.message! : 'the ranking failed';
        return LinePrioritiesResult.missing(why, tryAgain: job.status == 'failed' && job.retryable);
      }
      final priorities = parsePriorities(job.result?['priorities']);
      if (priorities.isEmpty) {
        return LinePrioritiesResult.missing('the AI returned no usable ranking', tryAgain: job.retryable);
      }
      await store.save(projectId, job.result!, ids);
      return LinePrioritiesResult.available(priorities);
    } on LinePrioritiesException catch (e) {
      if (e.isConnection) {
        return LinePrioritiesResult.missing('waiting for a connection', tryAgain: true, waitingForConnection: true);
      }
      return LinePrioritiesResult.missing(e.message, tryAgain: e.retryable, retryAfterSeconds: e.retryAfterSeconds);
    } on Object {
      return const LinePrioritiesResult.missing('the line rankings could not be loaded', tryAgain: true);
    }
  }
}

final linePrioritiesApiProvider = Provider<LinePrioritiesApi>(
  (ref) => (LinePrioritiesApi(
    baseUrl: ref.watch(apiBaseUrlProvider),
    token: () => ref.read(sessionProvider.notifier).currentToken,
  )..enableTokenRefresh(({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force))),
);

final linePrioritiesStoreProvider = Provider<LinePrioritiesStore>(
  (ref) => LinePrioritiesStore(ref.watch(databaseProvider)),
);

final linePrioritiesServiceProvider = Provider<LinePrioritiesService>(
  (ref) =>
      LinePrioritiesService(api: ref.watch(linePrioritiesApiProvider), store: ref.watch(linePrioritiesStoreProvider)),
);
