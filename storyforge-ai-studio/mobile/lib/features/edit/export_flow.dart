import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_engine/media_engine.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/theme.dart';
import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../editor/render_plan.dart';
import '../exports/local_exports.dart';
import '../projects/clip_importer.dart';
import '../projects/clip_list.dart';
import 'export_state.dart';

/// Why an export could not start; the message is shown to the user.
class ExportRefused implements Exception {
  const ExportRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Renders [plan] on the phone, records the export and shows Save / Share.
/// The progress sheet can be closed: the export keeps running (foreground service).
/// [exportRunningNotifier] is true while it runs.
Future<ExportRow?> runExport(
  BuildContext context,
  WidgetRef ref, {
  required String projectId,
  required RenderPlan plan,
}) async {
  if (exportRunningNotifier.value) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('An export is already running. Wait for it to finish.')));
    return null;
  }
  exportRunningNotifier.value = true;
  // Everything the finished export needs is read now: the editor may be closed by then, and a
  // WidgetRef from a closed screen cannot be used.
  final engine = ref.read(mediaEngineProvider);
  final exportsRepo = ref.read(localExportsRepoProvider);
  final title = (await ref.read(localProjectsRepoProvider).project(projectId))?.title ?? 'Video';
  final taskId = MediaEngine.newTaskId();
  final progress = ValueNotifier<double>(0);
  final result = Completer<ExportRow?>();
  Object? error;

  Future<void> work() async {
    try {
      await engine.pause();
      await engine.disposePreview(); // frees its decoders for the export's own
      final base = await getApplicationSupportDirectory();
      // 12 Mbit/s at 1080x1920 (up to 40 at 4K) + audio; the gallery copy needs the same again.
      final out0 = plan.json['output']! as Map;
      final px = (out0['width']! as int) * (out0['height']! as int);
      final mbps = (12 * px / (1080 * 1920)).clamp(12, 40);
      final need = (plan.durationS * (mbps * 1e6 / 8 + 40e3)).round();
      final free = await engine.freeBytes(base.path);
      if (free < need * 2 + 100 * 1024 * 1024) {
        final mb = ((need * 2 + 100 * 1024 * 1024) / 1e6).ceil();
        throw ExportRefused('Not enough free space. This video needs about $mb MB; free some space and try again.');
      }
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final out = '${base.path}/exports/${projectId}_$stamp.mp4';
      final path = await engine.exportPlan(
        jsonEncode(plan.json),
        out,
        taskId: taskId,
        onProgress: (p) => progress.value = p,
      );
      final thumbs = await engine
          .thumbnails(path, outDir: '${base.path}/exports/thumbs/$stamp', count: 1, maxSize: 360)
          .catchError((_) => <String>[]);
      result.complete(
        await exportsRepo.add(
          projectId: projectId,
          title: title,
          path: path,
          durationMs: (plan.durationS * 1000).round(),
          width: out0['width']! as int,
          height: out0['height']! as int,
          thumbnailPath: thumbs.isEmpty ? null : thumbs.first,
        ),
      );
    } catch (e) {
      error = e;
      result.complete(null);
    } finally {
      exportRunningNotifier.value = false;
    }
  }

  unawaited(work());
  if (!context.mounted) return result.future;
  await showModalBottomSheet<void>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    builder:
        (sheet) => _ExportSheet(
          progress: progress,
          result: result.future,
          errorOf: () => error,
          onCancel: () => engine.cancel(taskId),
          durationS: plan.durationS,
          size: '${(plan.json['output']! as Map)['width']}\u00d7${(plan.json['output']! as Map)['height']}',
        ),
  );
  return result.future;
}

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({
    required this.progress,
    required this.result,
    required this.errorOf,
    required this.onCancel,
    required this.durationS,
    required this.size,
  });

  final ValueNotifier<double> progress;
  final Future<ExportRow?> result;
  final Object? Function() errorOf;
  final VoidCallback onCancel;
  final double durationS;

  /// Export size, e.g. 1080×1920.
  final String size;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  ExportRow? _done;
  bool _finished = false;
  final _watch = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    widget.result.then((r) {
      if (mounted) {
        setState(() {
          _done = r;
          _finished = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final error = widget.errorOf();
    final cancelled = error is PlatformException && error.code == 'CANCELLED';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.lg, SfSpace.lg, SfSpace.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_finished) ...[
              Text('Exporting your video', style: t.titleLarge),
              const SizedBox(height: SfSpace.xs),
              Text(
                '${formatClipDuration((widget.durationS * 1000).round())} \u00b7 ${widget.size} \u00b7 on this phone',
                style: t.bodyMedium,
              ),
              const SizedBox(height: SfSpace.lg),
              ValueListenableBuilder<double>(
                valueListenable: widget.progress,
                builder: (_, p, _) {
                  final secs = _watch.elapsedMilliseconds / 1000;
                  final left = p > 0.05 ? secs / p - secs : null;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(
                        value: p == 0 ? null : p,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      const SizedBox(height: SfSpace.sm),
                      Text(
                        '${(p * 100).round()}%${left == null ? '' : ' \u00b7 about ${left.ceil()} s left'}',
                        style: t.bodySmall,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: SfSpace.lg),
              Row(
                children: [
                  TextButton(onPressed: widget.onCancel, child: const Text('Cancel export')),
                  const Spacer(),
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep editing')),
                ],
              ),
            ] else if (_done != null) ...[
              Row(
                children: [
                  const Icon(Icons.check_circle_rounded, color: SfColors.success),
                  const SizedBox(width: SfSpace.sm),
                  Text('Your video is ready', style: t.titleLarge),
                ],
              ),
              const SizedBox(height: SfSpace.xs),
              Text(
                '${formatClipDuration(_done!.durationMs)} \u00b7 ${(_done!.sizeBytes / (1 << 20)).toStringAsFixed(1)} MB',
                style: t.bodyMedium,
              ),
              const SizedBox(height: SfSpace.md),
              ExportActions(export: _done!),
              const SizedBox(height: SfSpace.sm),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
              ),
            ] else ...[
              Text(cancelled ? 'Export cancelled' : "Export didn't finish", style: t.titleLarge),
              const SizedBox(height: SfSpace.xs),
              if (!cancelled)
                Text(error is PlatformException ? (error.message ?? error.code) : '$error', style: t.bodyMedium),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
