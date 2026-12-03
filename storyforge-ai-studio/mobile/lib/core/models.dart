// Wire models for the StoryForge API (/api/v1). Hand-written for now; replace
// with OpenAPI-generated models once the API surface settles (ARCHITECTURE.md).

import 'cloud_auth.dart';

DateTime _date(Object? v) => DateTime.parse(v as String).toLocal();
double? _dbl(Object? v) => v == null ? null : (v as num).toDouble();
List<String> _ids(Object? v) => (v as List? ?? const []).cast<String>();

class Project {
  Project({
    required this.id,
    required this.title,
    required this.languagePreference,
    required this.outputPreset,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Project.fromJson(Map<String, dynamic> j) => Project(
    id: j['id'] as String,
    title: j['title'] as String,
    languagePreference: j['language_preference'] as String,
    outputPreset: j['output_preset'] as String,
    createdAt: _date(j['created_at']),
    updatedAt: _date(j['updated_at']),
  );

  final String id;
  final String title;
  final String languagePreference;
  final String outputPreset;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class MediaAsset {
  MediaAsset({
    required this.id,
    required this.status,
    this.originalFilename,
    this.fileSizeBytes,
    this.durationSeconds,
    this.width,
    this.height,
    this.hasAudio,
  });

  factory MediaAsset.fromJson(Map<String, dynamic> j) => MediaAsset(
    id: j['id'] as String,
    status: j['status'] as String,
    originalFilename: j['original_filename'] as String?,
    fileSizeBytes: j['file_size_bytes'] as int?,
    durationSeconds: _dbl(j['duration_seconds']),
    width: j['width'] as int?,
    height: j['height'] as int?,
    hasAudio: j['has_audio'] as bool?,
  );

  final String id;
  final String status;
  final String? originalFilename;
  final int? fileSizeBytes;
  final double? durationSeconds;
  final int? width;
  final int? height;
  final bool? hasAudio;

  bool get isReady => status == 'ready';
}

class JobStatus {
  JobStatus({required this.id, required this.status, required this.progress, this.stage, this.message});

  factory JobStatus.fromJson(Map<String, dynamic> j) => JobStatus(
    id: j['id'] as String,
    status: j['status'] as String,
    progress: (j['progress'] as num?)?.toInt() ?? 0,
    stage: j['stage'] as String?,
    message: j['message'] as String?,
  );

  final String id;
  final String status;
  final int progress;
  final String? stage;
  final String? message;

  bool get isTerminal => const {'completed', 'failed', 'cancelled'}.contains(status);
  bool get succeeded => status == 'completed';
}

class TranscriptSegment {
  TranscriptSegment({
    required this.id,
    required this.start,
    required this.end,
    required this.text,
    required this.isSpeech,
    this.confidence,
  });

  factory TranscriptSegment.fromJson(Map<String, dynamic> j) => TranscriptSegment(
    id: j['id'] as String,
    start: _dbl(j['start_seconds'])!,
    end: _dbl(j['end_seconds'])!,
    text: j['text'] as String,
    isSpeech: j['is_speech'] as bool,
    confidence: _dbl(j['confidence']),
  );

  final String id;
  final double start;
  final double end;
  final String text;
  final bool isSpeech;
  final double? confidence;
}

class CutProposal {
  CutProposal({
    required this.id,
    required this.start,
    required this.end,
    required this.reason,
    required this.cutType,
    required this.confidence,
    this.accepted,
  });

  factory CutProposal.fromJson(Map<String, dynamic> j) => CutProposal(
    id: j['id'] as String,
    start: _dbl(j['start_seconds'])!,
    end: _dbl(j['end_seconds'])!,
    reason: j['reason'] as String,
    cutType: j['cut_type'] as String,
    confidence: _dbl(j['confidence'])!,
    accepted: j['accepted'] as bool?,
  );

  final String id;
  final double start;
  final double end;
  final String reason;
  final String cutType;
  final double confidence;

  /// null = not reviewed yet. Nothing is cut unless the user accepts it.
  final bool? accepted;

  CutProposal copyWith({double? start, double? end, bool? accepted, bool clearAccepted = false}) => CutProposal(
    id: id,
    start: start ?? this.start,
    end: end ?? this.end,
    reason: reason,
    cutType: cutType,
    confidence: confidence,
    accepted: clearAccepted ? null : (accepted ?? this.accepted),
  );
}

class EditorialCaption {
  EditorialCaption({
    required this.id,
    required this.start,
    required this.end,
    required String text,
    this.editedText,
    required this.segmentIds,
    required this.lowConfidence,
    this.accepted,
  }) : originalText = text;

  factory EditorialCaption.fromJson(Map<String, dynamic> j) => EditorialCaption(
    id: j['id'] as String,
    start: _dbl(j['start_seconds'])!,
    end: _dbl(j['end_seconds'])!,
    text: j['text'] as String,
    editedText: j['edited_text'] as String?,
    segmentIds: _ids(j['transcript_segment_ids']),
    lowConfidence: j['low_confidence'] as bool,
    accepted: j['accepted'] as bool?,
  );

  final String id;
  final double start;
  final double end;

  /// The AI suggestion; never changed by editing.
  final String originalText;

  /// The user's wording, or null when they kept the suggestion.
  final String? editedText;
  final List<String> segmentIds;
  final bool lowConfidence;

  /// true = shown in the exported video. Only grounded captions can be shown.
  final bool? accepted;

  String get text => editedText ?? originalText;
  bool get isGrounded => segmentIds.isNotEmpty;
}

/// A section of the story: its role (hook, key point, ...) and the transcript it covers.
class StoryBeat {
  StoryBeat({
    required this.id,
    required this.start,
    required this.end,
    this.role,
    this.topic,
    this.summary,
    this.segmentIds = const [],
    this.visualIdeas = const [],
  });

  factory StoryBeat.fromJson(Map<String, dynamic> j) => StoryBeat(
    id: j['id'] as String,
    start: _dbl(j['start_seconds'])!,
    end: _dbl(j['end_seconds'])!,
    role: j['role'] as String?,
    topic: j['topic'] as String?,
    summary: j['summary'] as String?,
    segmentIds: _ids(j['transcript_segment_ids']),
    visualIdeas: _ids(j['visual_query_terms']),
  );

  final String id;
  final double start;
  final double end;
  final String? role;
  final String? topic;
  final String? summary;
  final List<String> segmentIds;
  final List<String> visualIdeas;
}

class ProviderInfo {
  ProviderInfo({required this.name, required this.runs, required this.isDemo, this.model});

  factory ProviderInfo.fromJson(Map<String, dynamic> j) => ProviderInfo(
    name: j['name'] as String,
    model: j['model'] as String?,
    runs: j['runs'] as String,
    isDemo: j['is_demo'] as bool,
  );

  final String name;
  final String? model;

  /// local | cloud | demo
  final String runs;
  final bool isDemo;
}

/// Which providers produced an analysis. isDemo = placeholder data, not real AI output.
class AnalysisProvenance {
  AnalysisProvenance({required this.transcription, required this.isDemo, this.story});

  factory AnalysisProvenance.fromJson(Map<String, dynamic> j) => AnalysisProvenance(
    transcription: ProviderInfo.fromJson(j['transcription'] as Map<String, dynamic>),
    story: j['story'] == null ? null : ProviderInfo.fromJson(j['story'] as Map<String, dynamic>),
    isDemo: j['is_demo'] as bool,
  );

  final ProviderInfo transcription;

  /// Null until a story analysis has completed.
  final ProviderInfo? story;
  final bool isDemo;
}

/// State of the story analysis, which runs after the transcript and is retried on its own.
class StoryStatus {
  StoryStatus({
    required this.jobId,
    required this.status,
    this.stage,
    this.message,
    this.errorCode,
    this.retryable = false,
  });

  factory StoryStatus.fromJson(Map<String, dynamic> j) => StoryStatus(
    jobId: j['job_id'] as String,
    status: j['status'] as String,
    stage: j['stage'] as String?,
    message: j['message'] as String?,
    errorCode: j['error_code'] as String?,
    retryable: j['retryable'] as bool? ?? false,
  );

  final String jobId;
  final String status;
  final String? stage;
  final String? message;
  final String? errorCode;
  final bool retryable;

  bool get isWorking => status == 'queued' || status == 'running' || status == 'created';
  bool get failed => status == 'failed';
}

class AnalysisResult {
  AnalysisResult({
    required this.segments,
    required this.cuts,
    required this.captions,
    this.beats = const [],
    this.language,
    this.provenance,
    this.story,
  });

  factory AnalysisResult.fromJson(Map<String, dynamic> j) => AnalysisResult(
    segments: [for (final s in j['transcript_segments'] as List) TranscriptSegment.fromJson(s as Map<String, dynamic>)],
    cuts: [for (final c in j['cut_proposals'] as List) CutProposal.fromJson(c as Map<String, dynamic>)],
    captions: [for (final c in j['editorial_captions'] as List) EditorialCaption.fromJson(c as Map<String, dynamic>)],
    beats: [for (final b in (j['story_beats'] as List? ?? const [])) StoryBeat.fromJson(b as Map<String, dynamic>)],
    language: j['language_detected'] as String?,
    provenance: j['provenance'] == null ? null : AnalysisProvenance.fromJson(j['provenance'] as Map<String, dynamic>),
    story: j['story'] == null ? null : StoryStatus.fromJson(j['story'] as Map<String, dynamic>),
  );

  final List<TranscriptSegment> segments;
  final List<CutProposal> cuts;
  final List<EditorialCaption> captions;
  final List<StoryBeat> beats;
  final String? language;

  /// Null for analyses made before provenance was recorded.
  final AnalysisProvenance? provenance;

  /// Null when no story analysis was started (e.g. no speech).
  final StoryStatus? story;

  bool get isEmpty => segments.isEmpty;
}

class RenderJob {
  RenderJob({
    required this.id,
    required this.projectId,
    required this.preset,
    required this.status,
    required this.progress,
    required this.createdAt,
    this.stage,
    this.message,
    this.sizeBytes,
    this.durationSeconds,
  });

  factory RenderJob.fromJson(Map<String, dynamic> j) => RenderJob(
    id: j['id'] as String,
    projectId: j['project_id'] as String,
    preset: j['preset'] as String,
    status: j['status'] as String,
    progress: (j['progress'] as num?)?.toInt() ?? 0,
    createdAt: _date(j['created_at']),
    stage: j['stage'] as String?,
    message: j['message'] as String?,
    sizeBytes: j['output_size_bytes'] as int?,
    durationSeconds: _dbl(j['output_duration_seconds']),
  );

  final String id;
  final String projectId;
  final String preset;
  final String status;
  final int progress;
  final DateTime createdAt;
  final String? stage;
  final String? message;
  final int? sizeBytes;
  final double? durationSeconds;

  bool get isTerminal => const {'completed', 'failed', 'cancelled'}.contains(status);
  bool get succeeded => status == 'completed';
}

class SystemInfo {
  SystemInfo({
    required this.environment,
    required this.maxUploadBytes,
    required this.maxDurationSeconds,
    required this.acceptedContentTypes,
    required this.retentionDays,
    required this.transcriptionProvider,
    required this.languageModelProvider,
    required this.demoMode,
    this.cloudAuth,
    this.enhance,
  });

  factory SystemInfo.fromJson(Map<String, dynamic> j) {
    final p = j['providers'] as Map<String, dynamic>;
    final a = j['auth'] as Map<String, dynamic>? ?? const {};
    return SystemInfo(
      environment: j['environment'] as String,
      maxUploadBytes: j['max_upload_bytes'] as int,
      maxDurationSeconds: j['max_video_duration_seconds'] as int,
      acceptedContentTypes: _ids(j['accepted_content_types']),
      retentionDays: j['media_retention_days'] as int,
      transcriptionProvider: p['transcription'] as String,
      languageModelProvider: p['language_model'] as String,
      demoMode: p['demo_mode'] as bool,
      cloudAuth: CloudAuthConfig.fromJson({'url': a['supabase_url'], 'key': a['supabase_publishable_key']}),
      enhance: j['enhance'] is Map ? EnhanceLimits.fromJson((j['enhance'] as Map).cast()) : null,
    );
  }

  final String environment;
  final int maxUploadBytes;
  final int maxDurationSeconds;
  final List<String> acceptedContentTypes;
  final int retentionDays;
  final String transcriptionProvider;
  final String languageModelProvider;
  final bool demoMode;

  /// Real accounts (email sign-in link), or null when this server has none configured.
  final CloudAuthConfig? cloudAuth;

  /// AI sharpening on this server; null on servers that predate it.
  final EnhanceLimits? enhance;
}

/// What the server offers for AI sharpening (GET /system/info).
class EnhanceLimits {
  const EnhanceLimits({
    required this.available,
    required this.demo,
    required this.maxSeconds,
    required this.maxMinutesPerDay,
  });

  factory EnhanceLimits.fromJson(Map<String, dynamic> j) => EnhanceLimits(
    available: j['available'] as bool? ?? false,
    demo: j['demo'] as bool? ?? false,
    maxSeconds: (j['max_seconds'] as num?)?.toInt() ?? 0,
    maxMinutesPerDay: (j['max_minutes_per_day'] as num?)?.toInt() ?? 0,
  );

  final bool available;

  /// A labelled stand-in, not real AI (development servers).
  final bool demo;
  final int maxSeconds;
  final int maxMinutesPerDay;
}
