import 'dart:io';

import 'package:dio/dio.dart';

import '../../core/auth_interceptor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';
import '../../core/providers.dart';

/// Languages the voice model can dub into (matches the server's DUB_LANGUAGES).
const dubLanguages = <(String, String)>[
  ('en', 'English'),
  ('hi', 'Hindi'),
  ('es', 'Spanish'),
  ('fr', 'French'),
  ('de', 'German'),
  ('pt', 'Portuguese'),
  ('it', 'Italian'),
  ('ru', 'Russian'),
  ('ar', 'Arabic'),
  ('tr', 'Turkish'),
  ('nl', 'Dutch'),
  ('pl', 'Polish'),
  ('ja', 'Japanese'),
  ('ko', 'Korean'),
  ('zh', 'Chinese'),
];

String dubLanguageName(String code) => dubLanguages.firstWhere((l) => l.$1 == code, orElse: () => (code, code)).$2;

/// The user's own AI voice on the server.
@immutable
class VoiceProfile {
  const VoiceProfile({
    required this.id,
    required this.name,
    required this.language,
    required this.status,
    required this.consentText,
    this.message,
    this.errorCode,
    this.uploadUrl,
  });

  factory VoiceProfile.fromJson(Map<String, dynamic> j) => VoiceProfile(
    id: j['id'] as String,
    name: j['name'] as String,
    language: j['language'] as String,
    status: j['status'] as String,
    consentText: j['consent_text'] as String,
    message: j['message'] as String?,
    errorCode: j['error_code'] as String?,
    uploadUrl: j['upload_url'] as String?,
  );

  final String id;
  final String name;
  final String language;

  /// awaiting_upload | verifying | ready | failed
  final String status;
  final String consentText;
  final String? message;
  final String? errorCode;
  final String? uploadUrl;

  bool get ready => status == 'ready';
}

@immutable
class DubJob {
  const DubJob({
    required this.id,
    required this.targetLanguage,
    required this.status,
    required this.progress,
    this.message,
    this.errorCode,
    this.retryable = false,
    this.isDemo = false,
    this.clips = const {},
  });

  factory DubJob.fromJson(Map<String, dynamic> j) => DubJob(
    id: j['id'] as String,
    targetLanguage: j['target_language'] as String,
    status: j['status'] as String,
    progress: (j['progress'] as num?)?.toInt() ?? 0,
    message: j['message'] as String?,
    errorCode: j['error_code'] as String?,
    retryable: j['retryable'] == true,
    isDemo: j['is_demo'] == true,
    clips: {
      for (final e in ((j['clips'] as Map?) ?? const {}).entries)
        e.key as String: (
          audioUrl: (e.value as Map)['audio_url'] as String?,
          segments: [
            for (final s in ((e.value as Map)['segments'] as List? ?? const [])) (s as Map).cast<String, dynamic>(),
          ],
        ),
    },
  );

  final String id;
  final String targetLanguage;

  /// queued | running | completed | failed | cancelled | expired
  final String status;
  final int progress;
  final String? message;
  final String? errorCode;
  final bool retryable;
  final bool isDemo;

  /// Per client clip id: the clip-length dub track and the translated sentences (clip seconds).
  final Map<String, ({String? audioUrl, List<Map<String, dynamic>> segments})> clips;

  bool get done => status != 'queued' && status != 'running';
}

/// /api/v1/voices and /api/v1/dub-jobs (backend app/api/v1/dubbing.py).
class DubApi {
  DubApi({required this.baseUrl, required this.token, Dio? dio})
    : _dio =
          dio ??
          Dio(BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 30)));

  final String baseUrl;
  final String? Function() token;
  final Dio _dio;

  /// Keeps signed-in calls working across token expiry (see AuthRetryInterceptor).
  void enableTokenRefresh(TokenRefresh refresh) => _dio.interceptors.add(AuthRetryInterceptor(_dio, refresh));

  String get _api => '$baseUrl${AppConfig.apiPrefix}';
  Options get _auth => Options(headers: {if (token() != null) 'Authorization': 'Bearer ${token()}'});

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final body = e.response?.data;
      final detail = body is Map ? body['detail'] : null;
      if (status == 401) throw ApiException('Your session expired. Sign in again.', statusCode: 401);
      if (e.response == null) throw ApiException("Can't reach the StoryForge server ($baseUrl).", isConnection: true);
      throw ApiException(detail is String ? detail : 'The request failed ($status).', statusCode: status);
    }
  }

  Map<String, dynamic> _map(Response<dynamic> r) => (r.data as Map).cast<String, dynamic>();

  Future<List<VoiceProfile>> voices() => _guard(() async {
    final r = await _dio.get('$_api/voices', options: _auth);
    return [for (final v in r.data as List) VoiceProfile.fromJson((v as Map).cast())];
  });

  Future<VoiceProfile> voice(String id) =>
      _guard(() async => VoiceProfile.fromJson(_map(await _dio.get('$_api/voices/$id', options: _auth))));

  /// Creates the voice (status awaiting_upload) with a one-use upload URL for the recording.
  Future<VoiceProfile> createVoice({required String name, required String language, required int recordingBytes}) =>
      _guard(() async {
        final r = await _dio.post(
          '$_api/voices',
          data: {'name': name, 'language': language, 'recording_bytes': recordingBytes},
          options: _auth,
        );
        return VoiceProfile.fromJson(_map(r));
      });

  Future<void> uploadRecording(String uploadUrl, String path) => _guard(() async {
    final size = await File(path).length();
    await _dio.put<void>(
      '$baseUrl$uploadUrl',
      data: File(path).openRead(),
      options: Options(headers: {Headers.contentLengthHeader: size, Headers.contentTypeHeader: 'audio/mp4'}),
    );
  });

  Future<VoiceProfile> verify(String id) =>
      _guard(() async => VoiceProfile.fromJson(_map(await _dio.post('$_api/voices/$id/verify', options: _auth))));

  Future<void> deleteVoice(String id) => _guard(() async {
    await _dio.delete('$_api/voices/$id', options: _auth);
  });

  Future<DubJob> createDub({
    required String projectId,
    required String voiceId,
    required String language,
    required List<String> clipJobIds,
  }) => _guard(() async {
    final r = await _dio.post(
      '$_api/dub-jobs',
      data: {
        'client_project_id': projectId,
        'voice_id': voiceId,
        'target_language': language,
        'clip_job_ids': clipJobIds,
      },
      options: _auth,
    );
    return DubJob.fromJson(_map(r));
  });

  Future<DubJob> dub(String id) =>
      _guard(() async => DubJob.fromJson(_map(await _dio.get('$_api/dub-jobs/$id', options: _auth))));

  Future<void> cancelDub(String id) => _guard(() async {
    await _dio.post('$_api/dub-jobs/$id/cancel', options: _auth);
  });

  Future<void> download(String signedPath, String toPath) => _guard(() async {
    final tmp = '$toPath.part';
    await _dio.download('$baseUrl$signedPath', tmp);
    await File(tmp).rename(toPath);
  });
}

final dubApiProvider = Provider<DubApi>(
  (ref) =>
      (DubApi(baseUrl: ref.watch(apiBaseUrlProvider), token: () => ref.read(sessionProvider.notifier).currentToken)
        ..enableTokenRefresh(({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force))),
);
