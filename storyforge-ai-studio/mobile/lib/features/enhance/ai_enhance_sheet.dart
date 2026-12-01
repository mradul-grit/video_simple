import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../edit/edit_controller.dart';

/// Entry to AI sharpening (cloud) from the Look sheet.
class AiEnhanceTile extends ConsumerWidget {
  const AiEnhanceTile({super.key, required this.projectId, required this.st, required this.ctl});

  final String projectId;
  final EditorState st;
  final EditorController ctl;

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}
