import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import 'style_flags.dart';

/// The editor's entry to "Match a reference": "Match a reference" while no style is applied, the
/// style's name once one is. Both are one tap: the first starts the reference flow, the second opens
/// the Style_Summary. A "Beta" badge shows while [kReferenceStyleBeta] is true.
class ReferenceStyleChip extends StatelessWidget {
  const ReferenceStyleChip({super.key, required this.onTap, this.appliedName});

  /// Name of the applied style, or null when none is applied.
  final String? appliedName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final applied = appliedName != null;
    final color = applied ? SfColors.accent : SfColors.textSecondary;
    final name = (appliedName ?? '').trim();
    return Semantics(
      button: true,
      label: applied ? 'Applied style ${name.isEmpty ? '' : name}. Open the style summary' : 'Match a reference',
      excludeSemantics: true,
      child: InkWell(
        key: Key(applied ? 'applied-style-chip' : 'match-reference-chip'),
        borderRadius: BorderRadius.circular(SfRadius.md),
        onTap: onTap,
        child: Container(
          width: 104,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: applied ? SfColors.accent.withValues(alpha: .12) : SfColors.surfaceRaised,
            borderRadius: BorderRadius.circular(SfRadius.md),
            border: Border.all(color: applied ? SfColors.accent.withValues(alpha: .6) : SfColors.outline),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(applied ? Icons.auto_fix_high : Icons.movie_filter_outlined, color: color, size: 22),
              const SizedBox(height: 2),
              Text(
                applied ? (name.isEmpty ? 'Style applied' : name) : 'Match a reference',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600),
              ),
              if (kReferenceStyleBeta)
                Text(
                  'Beta',
                  key: const Key('reference-chip-beta'),
                  style: TextStyle(fontSize: 9, color: color, fontWeight: FontWeight.w700),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
