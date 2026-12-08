/// The list of projects a shared reference video can be matched to (Requirement 1.9): projects with
/// at least one video clip, newest first. The list itself comes from `eligibleShareProjects`.
library;

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/db/local_projects.dart';

class ShareProjectPicker extends StatelessWidget {
  const ShareProjectPicker({super.key, required this.projects, required this.onChosen});

  final List<ProjectSummary> projects;
  final void Function(ProjectSummary) onChosen;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(SfSpace.lg),
      children: [
        Text('Choose a project', style: t.titleLarge),
        const SizedBox(height: SfSpace.sm),
        Text('Pick the project to match this reference video to.', style: t.bodyMedium),
        const SizedBox(height: SfSpace.md),
        for (final s in projects)
          ListTile(
            key: ValueKey('share-project-${s.project.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.movie_outlined),
            title: Text(s.project.title),
            subtitle: Text(s.clipCount == 1 ? '1 clip' : '${s.clipCount} clips'),
            onTap: () => onChosen(s),
          ),
      ],
    );
  }
}
