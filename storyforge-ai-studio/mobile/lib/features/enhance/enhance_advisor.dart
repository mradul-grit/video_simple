import 'dart:math' as math;

import 'package:storyforge_mobile/features/enhance/enhance_advisor.dart' as prefix0;

import '../../core/models.dart';

/// Whether AI sharpening (cloud) is worth it for a clip, decided from measured facts. Every
/// phone gets "Enhance picture" on the phone for free; AI sharpening is offered where it makes a
/// visible difference (low resolution or heavy compression), never forced, and never run on the
/// phone: Real-ESRGAN needs about 1.1 trillion operations per 720p frame, minutes per second of
/// video even on a flagship GPU (docs/ENHANCEMENT.md).
enum AiAdvice { recommended, optional, notNeeded, unavailable }

class ClipAdvice {
  const ClipAdvice({
    required this.advice,
    required this.reason,
    this.outW = 0,
    this.outH = 0,
    this.uploadBytes = 0,
    this.usedS = 0,
  });

  final AiAdvice advice;

  /// One plain sentence for the user.
  final String reason;

  /// Size of the AI picture: covers the export frame, at most 4x the clip and 2K.
  final int outW;
  final int outH;

  /// About how much is uploaded (the picture only, for the part the edit uses).
  final int uploadBytes;
  final double usedS;

  bool get canRun => advice != AiAdvice.unavailable && advice != AiAdvice.notNeeded;
}

/// Bits per pixel per frame; phones record 1080p at about 0.15-0.3, messaging apps go below 0.05.
double bitsPerPixel({
  required int sizeBytes,
  required double durationS,
  required int w,
  required int h,
  required double fps,
}) {
  if (sizeBytes <= 0 || durationS <= 0 || w <= 0 || h <= 0 || fps <= 0) return 1;
  return sizeBytes * 8 / (durationS * w * h * fps);
}

ClipAdvice adviseAi({
  required EnhanceLimits? limits,
  required String network,
  required bool isImage,
  bool isHdr = false,
  required int displayW,
  required int displayH,
  required double fps,
  required double clipDurationS,
  required int? sizeBytes,
  required double usedS,
  required int planW,
  required int planH,
}) {
  if (limits == null || !limits.available) {
    return const ClipAdvice(advice: AiAdvice.unavailable, reason: 'AI sharpening is not offered on this server.');
  }
  if (isImage) return const ClipAdvice(advice: AiAdvice.notNeeded, reason: 'Photos are sharpened on your phone.');
  // The cloud model works in 8-bit SDR; the phone tone-maps HDR properly, so HDR stays local.
  if (isHdr) return const ClipAdvice(advice: AiAdvice.notNeeded, reason: 'HDR clips are enhanced on your phone.');
  final short = math.min(displayW, displayH);
  if (short > 1080) {
    return const ClipAdvice(advice: AiAdvice.notNeeded, reason: 'Already above 1080p: no AI needed.');
  }
  if (network == 'none') {
    return const ClipAdvice(advice: AiAdvice.unavailable, reason: 'No internet connection.');
  }
  if (usedS > limits.maxSeconds) {
    return ClipAdvice(
      advice: AiAdvice.unavailable,
      reason: 'Up to ${limits.maxSeconds ~/ 60} minutes can be sharpened at a time. Cut this clip shorter first.',
    );
  }
  // Cover the export frame (a landscape clip filling a vertical frame needs more pixels).
  var k = math.max(planW / displayW, planH / displayH).clamp(1.0, 4.0);
  const maxArea = 2560 * 1440;
  if (displayW * displayH * k * k > maxArea) k = math.sqrt(maxArea / (displayW * displayH));
  int even(double v) => math.max(2, (v / 2).floor() * 2);
  final outW = even(displayW * k), outH = even(displayH * k);
  final bytes = sizeBytes ?? 0;
  final upload = clipDurationS > 0 ? (bytes * usedS / clipDurationS).round() : bytes;
  final bpp = bitsPerPixel(sizeBytes: bytes, durationS: clipDurationS, w: displayW, h: displayH, fps: fps);
  prefix0.ClipAdvice make(prefix0.AiAdvice a, String r) =>
      ClipAdvice(advice: a, reason: r, outW: outW, outH: outH, uploadBytes: upload, usedS: usedS);
  if (short >= 1080 && bpp >= 0.08) {
    return ClipAdvice(
      advice: AiAdvice.notNeeded,
      reason: 'Already sharp. "Enhance picture" on your phone is enough.',
      outW: outW,
      outH: outH,
      uploadBytes: upload,
      usedS: usedS,
    );
  }
  if (short < 720) {
    return make(AiAdvice.recommended, 'Low resolution ($displayW\u00d7$displayH): AI makes it much sharper.');
  }
  if (bpp < 0.05) return make(AiAdvice.recommended, 'Heavily compressed: AI removes the blockiness.');
  return make(AiAdvice.optional, 'Can make it crisper, most of all on big screens.');
}
