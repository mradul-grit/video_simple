import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/db/db_providers.dart';
import '../../core/db/local_projects.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../shared/widgets.dart';
import 'clip_list.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(projectSummariesProvider);
    // Server projects from the earlier version; an unreachable server just hides the section.
    final earlier = ref.watch(projectsProvider);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.lg, SfSpace.lg, 0),
              sliver: SliverList.list(
                children: [
                  Text('Your videos', style: t.headlineSmall),
                  const SizedBox(height: SfSpace.xs),
                  Text('Pick 2\u20133 clips of you talking. They are joined in recording order.', style: t.bodyMedium),
                  const SizedBox(height: SfSpace.lg),
                  PrimaryButton(label: 'New video', icon: Icons.add_rounded, onPressed: () => context.push('/new')),
                  const SectionHeader('Recent projects'),
                ],
              ),
            ),
            ...switch (projects) {
              AsyncError(:final error) when !projects.isLoading => [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: ErrorView(error: error, onRetry: () => ref.invalidate(projectSummariesProvider)),
                ),
              ],
              AsyncData(:final value) when value.isEmpty && (earlier.value?.isNotEmpty ?? false) => const <Widget>[],
              AsyncData(:final value) when value.isEmpty => [
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: MessageView(
                    icon: Icons.video_camera_front_outlined,
                    title: 'No projects yet',
                    message: 'Tap \u201cNew video\u201d and choose your recordings.',
                  ),
                ),
              ],
              AsyncData(:final value) => [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(SfSpace.lg, 0, SfSpace.lg, SfSpace.xl),
                  sliver: SliverList.separated(
                    itemCount: value.length,
                    separatorBuilder: (_, _) => const SizedBox(height: SfSpace.sm),
                    itemBuilder: (_, i) => _ProjectTile(summary: value[i]),
                  ),
                ),
              ],
              _ => [const SliverFillRemaining(hasScrollBody: false, child: LoadingView(label: 'Loading projects'))],
            },
            // Projects made with the earlier, upload-based version stay reachable.
            ...switch (earlier) {
              AsyncData(:final value) when value.isNotEmpty => [
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
                  sliver: SliverToBoxAdapter(
                    child: SectionHeader('Earlier projects', trailing: Text('on the server', style: t.bodySmall)),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(SfSpace.lg, 0, SfSpace.lg, SfSpace.xl),
                  sliver: SliverList.separated(
                    itemCount: value.length,
                    separatorBuilder: (_, _) => const SizedBox(height: SfSpace.sm),
                    itemBuilder: (_, i) => _EarlierTile(project: value[i]),
                  ),
                ),
              ],
              _ => const <Widget>[],
            },
          ],
        ),
      ),
    );
  }
}

class _EarlierTile extends StatelessWidget {
  const _EarlierTile({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final d = project.updatedAt;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(SfRadius.md),
        onTap: () => context.push('/projects/${project.id}'),
        child: Padding(
          padding: const EdgeInsets.all(SfSpace.md),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 64,
                decoration: BoxDecoration(
                  color: SfColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(SfRadius.sm),
                  border: Border.all(color: SfColors.outline),
                ),
                child: const Icon(Icons.cloud_outlined, color: SfColors.textSecondary),
              ),
              const SizedBox(width: SfSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(project.title, style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text('Updated ${d.day}/${d.month}/${d.year} \u00b7 ${project.outputPreset}', style: t.bodyMedium),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: SfColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProjectTile extends StatelessWidget {
  const _ProjectTile({required this.summary});

  final ProjectSummary summary;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = summary.project;
    final d = p.updatedAt;
    final thumb = summary.thumbnailPath == null ? null : File(summary.thumbnailPath!);
    final clips = '${summary.clipCount} ${summary.clipCount == 1 ? 'clip' : 'clips'}';
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(SfRadius.md),
        onTap: () => context.push('/p/${p.id}'),
        child: Padding(
          padding: const EdgeInsets.all(SfSpace.md),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(SfRadius.sm),
                child: Container(
                  width: 44,
                  height: 64,
                  decoration: BoxDecoration(
                    color: SfColors.surfaceRaised,
                    border: Border.all(color: SfColors.outline),
                    borderRadius: BorderRadius.circular(SfRadius.sm),
                  ),
                  child:
                      thumb != null && thumb.existsSync()
                          ? Image.file(thumb, fit: BoxFit.cover, cacheWidth: 132)
                          : const Icon(Icons.play_arrow_rounded, color: SfColors.textSecondary),
                ),
              ),
              const SizedBox(width: SfSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.title, style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(
                      '$clips \u00b7 ${formatClipDuration(summary.totalMs)} \u00b7 ${d.day}/${d.month}/${d.year}',
                      style: t.bodyMedium,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: SfColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
