import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/auth_interceptor.dart';
import '../../core/config.dart';
import '../../core/providers.dart';

/// Server state of one clip's AI sharpening (`/api/v1/enhance-jobs`).
class EnhanceJob {
  const EnhanceJob({
    required this.id,
    required this.status,
    required this.progress,
    this.message,
    this.errorCode,
    this.retryable = false,
    this.uploadUrl,
    this.resultUrl,
    this.resultBytes,
    this.isDemo = false,
  });

  factory EnhanceJob.fromJson(Map<String, dynamic> j) => EnhanceJob(
    id: j['id'] as String,
    status: j['status'] as String,
    progress: (j['progress'] as num?)?.toInt() ?? 0,
    message: j['message'] as String?,
    errorCode: j['error_code'] as String?,
    retryable: j['retryable'] as bool? ?? false,
    uploadUrl: j['upload_url'] as String?,
    resultUrl: j['result_url'] as String?,
    resultBytes: (j['result_bytes'] as num?)?.toInt(),
    isDemo: j['is_demo'] as bool? ?? false,
  );

  final String id;
  final String status;
  final int progress;
  final String? message;
  final String? errorCode;
  final bool retryable;
  final String? uploadUrl;
  final String? resultUrl;
  final int? resultBytes;
  final bool isDemo;

  bool get isDone => const {'completed', 'failed', 'cancelled', 'expired'}.contains(status);
}

class EnhanceApi {
  EnhanceApi({required this.baseUrl, required this.token, Dio? dio})
    : _dio =
          dio ??
          Dio(BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 30)));

  final String baseUrl;
  final String? Function() token;
  final Dio _dio;

  void enableTokenRefresh(TokenRefresh refresh) => _dio.interceptors.add(AuthRetryInterceptor(_dio, refresh));

  String get _api => '$baseUrl${AppConfig.apiPrefix}/enhance-jobs';
  Options get _auth => Options(headers: {if (token() != null) 'Authorization': 'Bearer ${token()}'});

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      final status = e.response?.statusCode;
      final body = e.response?.data;
      final detail = body is Map ? (body['detail'] ?? (body['error'] as Map?)?['message']) : null;
      if (status == 401) throw ApiException('Your session expired. Sign in again.', statusCode: 401);
      if (e.response == null) throw ApiException("Can't reach the StoryForge server.", isConnection: true);
      throw ApiException(detail is String ? detail : 'Sharpening request failed ($status).', statusCode: status);
    }
  }

  Map<String, dynamic> _map(Response<dynamic> r) => (r.data as Map).cast<String, dynamic>();

  Future<EnhanceJob> create({
    required String projectId,
    required String clipId,
    required double durationS,
    required int videoBytes,
    required int outW,
    required int outH,
    required String strength,
  }) => _guard(() async {
    final r = await _dio.post(
      _api,
      data: {
        'client_project_id': projectId,
        'client_clip_id': clipId,
        'duration_seconds': durationS,
        'video_bytes': videoBytes,
        'out_w': outW,
        'out_h': outH,
        'strength': strength,
        'consent': true, // only called after the user agreed (see AiEnhanceSheet)
      },
      options: _auth,
    );
    return EnhanceJob.fromJson(_map(r));
  });

  /// Streams the picture-only MP4 to the one-use signed URL (no bearer token goes to storage).
  Future<void> upload(String uploadUrl, String path, {void Function(double)? onProgress, CancelToken? cancel}) =>
      _guard(() async {
        final size = await File(path).length();
        await _dio.put<void>(
          '$baseUrl$uploadUrl',
          data: File(path).openRead(),
          options: Options(
            headers: {Headers.contentLengthHeader: size, Headers.contentTypeHeader: 'video/mp4'},
            sendTimeout: const Duration(minutes: 30),
          ),
          cancelToken: cancel,
          onSendProgress: (sent, total) => onProgress?.call(total > 0 ? sent / total : 0),
        );
      });

  Future<EnhanceJob> start(String id) =>
      _guard(() async => EnhanceJob.fromJson(_map(await _dio.post('$_api/$id/start', options: _auth))));

  Future<EnhanceJob> get(String id) =>
      _guard(() async => EnhanceJob.fromJson(_map(await _dio.get('$_api/$id', options: _auth))));

  Future<void> cancel(String id) => _guard(() async {
    await _dio.post('$_api/$id/cancel', options: _auth);
  });

  Future<void> delete(String id) => _guard(() async {
    await _dio.delete('$_api/$id', options: _auth);
  });

  /// Downloads to [toPath] through a .part file, so a cut connection never leaves half a video.
  Future<void> download(String signedPath, String toPath, {void Function(double)? onProgress, CancelToken? cancel}) =>
      _guard(() async {
        final tmp = '$toPath.part';
        await _dio.download(
          '$baseUrl$signedPath',
          tmp,
          cancelToken: cancel,
          options: Options(receiveTimeout: const Duration(minutes: 10)),
          onReceiveProgress: (got, total) => onProgress?.call(total > 0 ? got / total : 0),
        );
        await File(tmp).rename(toPath);
      });
}

final enhanceApiProvider = Provider<EnhanceApi>(
  (ref) =>
      (EnhanceApi(baseUrl: ref.watch(apiBaseUrlProvider), token: () => ref.read(sessionProvider.notifier).currentToken)
        ..enableTokenRefresh(({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force))),
);
