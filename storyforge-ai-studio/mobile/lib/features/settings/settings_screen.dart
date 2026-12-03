import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/device_storage.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../shared/widgets.dart';
import '../auth/server_address_dialog.dart';

/// Read-only facts about the server, privacy and AI providers, plus sign-out.
/// Provider choices are server configuration; the app never holds provider keys.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(systemInfoProvider);
    final base = ref.watch(apiBaseUrlProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          children: [
            const SectionHeader('Server'),
            _Row('Address', base),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () async {
                  // Read the notifiers first: signing out leaves this screen.
                  final session = ref.read(sessionProvider.notifier);
                  final server = ref.read(serverAddressProvider.notifier);
                  final choice = await askServerAddress(context, current: base, signsOut: true);
                  if (choice == null) return;
                  // A session token belongs to one server: sign out, then switch.
                  await session.signOut();
                  await server.change(choice.address);
                },
                child: const Text('Change server'),
              ),
            ),
            ...switch (info) {
              AsyncData(:final value) => _infoRows(value),
              AsyncError(:final error) => [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: SfSpace.sm),
                  child: Text(error.toString(), style: const TextStyle(color: SfColors.danger)),
                ),
                OutlinedButton(onPressed: () => ref.invalidate(systemInfoProvider), child: const Text('Try again')),
              ],
              _ => [const Padding(padding: EdgeInsets.all(SfSpace.md), child: LinearProgressIndicator())],
            },
            const SectionHeader('Account'),
            Text(
              switch (ref.read(sessionProvider.notifier)) {
                final s when s.isCloudAccount => 'Signed in as ${s.email ?? 'your account'}.',
                _ => 'Signed in with a development test account.',
              },
              key: const Key('account-line'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: SfSpace.md),
            OutlinedButton.icon(
              key: const Key('sign-out'),
              onPressed: () => _signOut(context, ref),
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Sign out'),
            ),
            const SizedBox(height: SfSpace.sm),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.record_voice_over_outlined),
              title: const Text('Your AI voice'),
              subtitle: const Text('For dubbing your videos into other languages'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/voice'),
            ),
            ListTile(
              key: const Key('report-problem'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text('Report a problem'),
              subtitle: const Text('Or send an idea'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/report'),
            ),
            const _DeleteAccountButton(),
            const SectionHeader('On this phone'),
            const _PhoneStorage(),
            const SizedBox(height: SfSpace.xl),
          ],
        ),
      ),
    );
  }

  /// Signs out, optionally removing this phone's projects first (for a shared phone).
  static Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final session = ref.read(sessionProvider.notifier);
    final storage = ref.read(deviceStorageProvider);
    var removeLocal = false;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, setState) => AlertDialog(
                  title: const Text('Sign out?'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Your projects stay on this phone unless you remove them.'),
                      const SizedBox(height: SfSpace.sm),
                      CheckboxListTile(
                        key: const Key('sign-out-remove-local'),
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: removeLocal,
                        onChanged: (v) => setState(() => removeLocal = v ?? false),
                        title: const Text('Also remove projects and exports from this phone'),
                        subtitle: const Text('Videos saved to the gallery are kept.'),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                    TextButton(
                      key: const Key('sign-out-confirm'),
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
          ),
    );
    if (ok != true) return;
    if (removeLocal) await storage.removeAllProjects();
    await session.signOut();
  }

  List<Widget> _infoRows(SystemInfo i) => [
    _Row('Environment', i.environment),
    const SectionHeader('AI processing'),
    _Row('Transcription', i.transcriptionProvider == 'mock' ? 'Demo (placeholder text)' : i.transcriptionProvider),
    _Row('Story analysis', i.languageModelProvider == 'mock' ? 'Demo (placeholder text)' : i.languageModelProvider),
    if (i.demoMode) const Padding(padding: EdgeInsets.only(top: SfSpace.sm), child: DemoBanner()),
    const SectionHeader('Privacy'),
    _Row('Storage', 'Private, on your StoryForge server'),
    _Row('Originals kept for', '${i.retentionDays} days'),
    _Row('Upload limit', '${formatBytes(i.maxUploadBytes)} \u00b7 ${i.maxDurationSeconds ~/ 60} min'),
    const Padding(
      padding: EdgeInsets.only(top: SfSpace.sm),
      child: Text(
        'Deleting a project removes its original, analysis, edits and exports. '
        'Your videos and transcripts are not used to train models.',
        style: TextStyle(color: SfColors.textSecondary),
      ),
    ),
  ];
}

/// Permanently deletes the account after a confirmation. Required by app stores.
class _DeleteAccountButton extends ConsumerStatefulWidget {
  const _DeleteAccountButton();

  @override
  ConsumerState<_DeleteAccountButton> createState() => _DeleteAccountButtonState();
}

class _DeleteAccountButtonState extends ConsumerState<_DeleteAccountButton> {
  bool _busy = false;

  Future<void> _confirmAndDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Delete your account?'),
            content: const Text(
              'This permanently deletes your projects, analyses and exports on the server, and your '
              'sign-in account. It cannot be undone.\n\n'
              'Videos and projects saved on this phone stay on this phone.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                style: TextButton.styleFrom(foregroundColor: SfColors.danger),
                child: const Text('Delete account'),
              ),
            ],
          ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(sessionProvider.notifier).deleteAccount();
      messenger.showSnackBar(const SnackBar(content: Text('Your account was deleted.')));
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const Key('delete-account'),
    onPressed: _busy ? null : _confirmAndDelete,
    style: TextButton.styleFrom(foregroundColor: SfColors.danger),
    icon:
        _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.delete_forever_outlined),
    label: const Text('Delete my account'),
  );
}

/// Space used on the phone, with "clear temporary files" and "remove all projects".
class _PhoneStorage extends ConsumerStatefulWidget {
  const _PhoneStorage();

  @override
  ConsumerState<_PhoneStorage> createState() => _PhoneStorageState();
}

class _PhoneStorageState extends ConsumerState<_PhoneStorage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() job, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await job();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Couldn\'t finish: $e')));
    } finally {
      ref.invalidate(storageUsageProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Remove all projects from this phone?'),
            content: const Text(
              'This deletes every project, edit and export stored in the app on this phone. '
              'Videos you saved to the gallery and your original videos are kept. It cannot be undone.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              TextButton(
                key: const Key('remove-all-confirm'),
                onPressed: () => Navigator.pop(context, true),
                style: TextButton.styleFrom(foregroundColor: SfColors.danger),
                child: const Text('Remove all'),
              ),
            ],
          ),
    );
    if (ok != true || !mounted) return;
    await _run(() => ref.read(deviceStorageProvider).removeAllProjects(), 'Projects removed from this phone.');
  }

  @override
  Widget build(BuildContext context) {
    final usage = ref.watch(storageUsageProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        switch (usage) {
          AsyncData(:final value) => Column(
            children: [
              _Row('Projects', formatBytes(value.projects)),
              _Row('Exports kept in the app', formatBytes(value.exports)),
              _Row('Temporary files', formatBytes(value.cache)),
            ],
          ),
          AsyncError() => const _Row('Space used', 'Unknown'),
          _ => const Padding(padding: EdgeInsets.all(SfSpace.md), child: LinearProgressIndicator()),
        },
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            key: const Key('clear-cache'),
            onPressed:
                _busy
                    ? null
                    : () => _run(() => ref.read(deviceStorageProvider).clearCache(), 'Temporary files cleared.'),
            child: const Text('Clear temporary files'),
          ),
        ),
        TextButton.icon(
          key: const Key('remove-all-projects'),
          onPressed: _busy ? null : _removeAll,
          style: TextButton.styleFrom(foregroundColor: SfColors.danger),
          icon: const Icon(Icons.phonelink_erase_rounded),
          label: const Text('Remove all projects from this phone'),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SfSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: Text(label, style: t.bodyMedium)),
          Expanded(flex: 3, child: Text(value, style: t.bodyLarge, textAlign: TextAlign.end)),
        ],
      ),
    );
  }
}
