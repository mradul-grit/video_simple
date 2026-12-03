import 'dart:io';

import 'package:dio/dio.dart';

import '../../core/auth_interceptor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';
import '../../core/providers.dart';

/// Server state of one clip's audio analysis (`/api/v1/analysis-jobs`).
class ClipJob {
  const ClipJob({
    required this.id,
    required this.status,
    required this.progress,
    this.stage,
    this.message,
    this.errorCode,
    this.retryable = false,
    this.uploadUrl,
    this.result,
    this.cleanAudioUrl,
    this.studioAudioUrl,
  });

  factory ClipJob.fromJson(Map<String, dynamic> j) => ClipJob(
    id: j['id'] as String,
    status: j['status'] as String,
    progress: (j['progress'] as num?)?.toInt() ?? 0,
    stage: j['stage'] as String?,
    message: j['message'] as String?,
    errorCode: j['error_code'] as String?,
    retryable: j['retryable'] as bool? ?? false,
    uploadUrl: j['upload_url'] as String?,
    result: (j['result'] as Map?)?.cast<String, dynamic>(),
    cleanAudioUrl: j['clean_audio_url'] as String?,
    studioAudioUrl: j['studio_audio_url'] as String?,
  );

  final String id;
  final String status;
  final int progress;
  final String? stage;
  final String? message;
  final String? errorCode;
  final bool retryable;
  final String? uploadUrl;
  final Map<String, dynamic>? result;
  final String? cleanAudioUrl;
  final String? studioAudioUrl;

  bool get isDone => status == 'completed' || status == 'failed' || status == 'cancelled' || status == 'expired';
}

class ProjectAiJob {
  const ProjectAiJob({required this.id, required this.status, this.message, this.result, this.provenance});

  factory ProjectAiJob.fromJson(Map<String, dynamic> j) => ProjectAiJob(
    id: j['id'] as String,
    status: j['status'] as String,
    message: j['message'] as String?,
    result: (j['result'] as Map?)?.cast<String, dynamic>(),
    provenance: (j['provenance'] as Map?)?.cast<String, dynamic>(),
  );

  final String id;
  final String status;
  final String? message;
  final Map<String, dynamic>? result;
  final Map<String, dynamic>? provenance;

  bool get isDone => status == 'completed' || status == 'failed' || status == 'cancelled' || status == 'expired';
}

class ClipJobsApi {
  ClipJobsApi({required this.baseUrl, required this.token, Dio? dio})
    : _dio =
          dio ??
          Dio(BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 30)));

  final String baseUrl;
  final String? Function() token;
  final Dio _dio;

  /// Keeps signed-in calls working across token expiry (see AuthRetryInterceptor).
  void enableTokenRefresh(TokenRefresh refresh) => _dio.interceptors.add(AuthRetryInterceptor(_dio, refresh));

  String get _api => '$baseUrl${AppConfig.apiPrefix}/analysis-jobs';
  Options get _auth => Options(headers: {if (token() != null) 'Authorization': 'Bearer ${token()}'});

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final body = e.response?.data;
      final detail = body is Map ? (body['detail'] ?? (body['error'] as Map?)?['message']) : null;
      if (status == 401) throw ApiException('Your session expired. Sign in again.', statusCode: 401);
      if (e.response == null) throw ApiException("Can't reach the StoryForge server ($baseUrl).", isConnection: true);
      throw ApiException(detail?.toString() ?? 'Analysis request failed ($status).', statusCode: status);
    }
  }

  Map<String, dynamic> _map(Response<dynamic> r) => (r.data as Map).cast<String, dynamic>();

  Future<ClipJob> create({
    required String projectId,
    required String clipId,
    required double durationS,
    required int audioBytes,
    required String language,
  }) => _guard(() async {
    final r = await _dio.post(
      _api,
      data: {
        'client_project_id': projectId,
        'client_clip_id': clipId,
        'duration_seconds': durationS,
        'audio_bytes': audioBytes,
        'language': language,
      },
      options: _auth,
    );
    return ClipJob.fromJson(_map(r));
  });

  /// Streams the audio file to the one-use signed URL (no bearer token goes to storage).
  Future<void> upload(String uploadUrl, String path, {void Function(double)? onProgress, CancelToken? cancel}) =>
      _guard(() async {
        final size = await File(path).length();
        await _dio.put<void>(
          '$baseUrl$uploadUrl',
          data: File(path).openRead(),
          options: Options(
            headers: {Headers.contentLengthHeader: size, Headers.contentTypeHeader: 'audio/mp4'},
            sendTimeout: const Duration(minutes: 10),
          ),
          cancelToken: cancel,
          onSendProgress: (sent, total) => onProgress?.call(total > 0 ? sent / total : 0),
        );
      });

  Future<ClipJob> start(String id) =>
      _guard(() async => ClipJob.fromJson(_map(await _dio.post('$_api/$id/start', options: _auth))));

  Future<ClipJob> get(String id) =>
      _guard(() async => ClipJob.fromJson(_map(await _dio.get('$_api/$id', options: _auth))));

  Future<void> cancel(String id) => _guard(() async {
    await _dio.post('$_api/$id/cancel', options: _auth);
  });

  /// Removes the job and anything the server still holds for it.
  Future<void> delete(String id) => _guard(() async {
    await _dio.delete('$_api/$id', options: _auth);
  });

  String get _ai => '$baseUrl${AppConfig.apiPrefix}/project-ai-jobs';

  /// Editorial AI pass over the project's finished clip analyses (ids in clip order).
  Future<ProjectAiJob> createProjectAi({required String projectId, required List<String> clipJobIds}) =>
      _guard(() async {
        final r = await _dio.post(
          _ai,
          data: {'client_project_id': projectId, 'clip_job_ids': clipJobIds},
          options: _auth,
        );
        return ProjectAiJob.fromJson(_map(r));
      });

  Future<ProjectAiJob> getProjectAi(String id) =>
      _guard(() async => ProjectAiJob.fromJson(_map(await _dio.get('$_ai/$id', options: _auth))));

  Future<void> download(String signedPath, String toPath) => _guard(() async {
    final tmp = '$toPath.part';
    await _dio.download('$baseUrl$signedPath', tmp);
    await File(tmp).rename(toPath);
  });
}

final clipJobsApiProvider = Provider<ClipJobsApi>(
  (ref) =>
      (ClipJobsApi(baseUrl: ref.watch(apiBaseUrlProvider), token: () => ref.read(sessionProvider.notifier).currentToken)
        ..enableTokenRefresh(({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force))),
);
