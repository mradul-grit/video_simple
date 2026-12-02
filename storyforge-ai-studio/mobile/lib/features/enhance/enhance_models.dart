import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_engine/media_engine.dart';

import '../projects/clip_importer.dart';

/// One clip's AI-sharpened picture: where it is and how far the job got.
@immutable
class EnhancedClip {
  const EnhancedClip({
    required this.clipId,
    required this.status,
    this.progress = 0,
    this.message,
    this.path,
    this.offsetS = 0,
    this.endS = 0,
    this.jobId,
    this.retryable = false,
    this.width = 0,
    this.height = 0,
    this.durationS = 0,
  });

  factory EnhancedClip.fromJson(Map<String, dynamic> j) => EnhancedClip(
    clipId: j['clip_id'] as String,
    status: j['status'] as String,
    progress: (j['progress'] as num?)?.toDouble() ?? 0,
    message: j['message'] as String?,
    path: j['path'] as String?,
    offsetS: (j['offset_s'] as num?)?.toDouble() ?? 0,
    endS: (j['end_s'] as num?)?.toDouble() ?? 0,
    jobId: j['job_id'] as String?,
    retryable: j['retryable'] as bool? ?? false,
    width: (j['width'] as num?)?.toInt() ?? 0,
    height: (j['height'] as num?)?.toInt() ?? 0,
    durationS: (j['duration_s'] as num?)?.toDouble() ?? 0,
  );

  final String clipId;

  /// preparing | uploading | queued | running | downloading | ready | failed | cancelled
  final String status;

  /// 0..1 over the whole job (upload, processing, download).
  final double progress;
  final String? message;

  /// The enhanced picture (video only) once [status] is ready.
  final String? path;

  /// The enhanced part of the clip, in clip seconds.
  final double offsetS;
  final double endS;
  final String? jobId;
  final bool retryable;
  final int width;
  final int height;

  /// Length of the picture file (measured on the phone after the download).
  final double durationS;

  bool get ready => status == 'ready' && path != null;
  bool get busy => const {'preparing', 'uploading', 'queued', 'running', 'downloading'}.contains(status);

  /// Whether this picture still covers every part of the clip that the edit uses.
  bool covers(double startS, double endS) => ready && startS >= offsetS - 0.001 && endS <= this.endS + 0.05;

  EnhancedClip copyWith({String? status, double? progress, String? message, bool? retryable}) => EnhancedClip(
    clipId: clipId,
    status: status ?? this.status,
    progress: progress ?? this.progress,
    message: message ?? this.message,
    path: path,
    offsetS: offsetS,
    endS: endS,
    jobId: jobId,
    retryable: retryable ?? this.retryable,
    width: width,
    height: height,
    durationS: durationS,
  );

  Map<String, dynamic> toJson() => {
    'clip_id': clipId,
    'status': status,
    'progress': progress,
    'message': message,
    'path': path,
    'offset_s': offsetS,
    'end_s': endS,
    'job_id': jobId,
    'retryable': retryable,
    'width': width,
    'height': height,
    'duration_s': durationS,
  };
}

/// AI pictures of one project, by clip id.
@immutable
class ProjectEnhancements {
  const ProjectEnhancements([this.clips = const {}]);

  final Map<String, EnhancedClip> clips;

  EnhancedClip? operator [](String clipId) => clips[clipId];
  bool get anyBusy => clips.values.any((c) => c.busy);
}

/// This phone's abilities; null until read (and in widget tests, where there is no plugin).
final deviceProfileProvider = FutureProvider<DeviceProfile?>((ref) async {
  try {
    return await ref.read(mediaEngineProvider).deviceProfile();
  } on Object {
    return null;
  }
});

/// Largest export short side this phone's encoder handles.
int maxShortSide(DeviceProfile? p) =>
    p == null
        ? 1080
        : p.encodes4k
        ? 2160
        : p.encodes2k
        ? 1440
        : 1080;
