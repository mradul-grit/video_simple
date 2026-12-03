import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/api_client.dart';
import '../../core/crash_reporter.dart';
import '../../core/providers.dart';

/// Set at build time: `--dart-define=SF_APP_VERSION=1.0.0+12`.
const appVersion = String.fromEnvironment('SF_APP_VERSION', defaultValue: 'dev');

/// The app's recent error log, already scrubbed of paths and tokens. Replaced in tests.
final crashLogProvider = Provider<Future<String> Function()>((ref) => CrashReporter.instance.recent);

/// What the phone is, without anything that identifies the person.
String deviceSummary() {
  final s = '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'.replaceAll(RegExp(r'\s+'), ' ');
  return s.length > 120 ? s.substring(0, 120) : s;
}

/// Lets the user describe a problem (or an idea) and send it with the recent error log.
class ReportProblemScreen extends ConsumerStatefulWidget {
  const ReportProblemScreen({super.key});

  @override
  ConsumerState<ReportProblemScreen> createState() => _ReportProblemScreenState();
}

class _ReportProblemScreenState extends ConsumerState<ReportProblemScreen> {
  final _text = TextEditingController();
  String _category = 'bug';
  bool _includeLog = true;
  bool _showLog = false;
  bool _sending = false;
  String? _error;
  late final Future<String> _log = ref.read(crashLogProvider)().catchError((Object _) => '');

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _canSend => !_sending && _text.text.trim().length >= 3;

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final log = _includeLog ? await _log : '';
      await ref
          .read(apiProvider)
          .sendFeedback(
            category: _category,
            message: _text.text.trim(),
            appVersion: appVersion,
            device: deviceSummary(),
            log: log.isEmpty ? null : log,
          );
      messenger.showSnackBar(const SnackBar(content: Text('Thanks. Your report was sent.')));
      navigator.pop();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Report a problem')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(SfSpace.lg),
          children: [
            Wrap(
              spacing: SfSpace.sm,
              children: [
                for (final (value, label) in const [
                  ('bug', 'Something broke'),
                  ('idea', 'An idea'),
                  ('other', 'Other'),
                ])
                  ChoiceChip(
                    key: Key('report-$value'),
                    label: Text(label),
                    selected: _category == value,
                    onSelected: (_) => setState(() => _category = value),
                  ),
              ],
            ),
            const SizedBox(height: SfSpace.md),
            TextField(
              key: const Key('report-message'),
              controller: _text,
              minLines: 5,
              maxLines: 10,
              maxLength: 4000,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                hintText:
                    _category == 'idea'
                        ? 'What would make StoryForge better for you?'
                        : 'What happened, and what were you doing just before?',
              ),
            ),
            SwitchListTile(
              key: const Key('report-include-log'),
              contentPadding: EdgeInsets.zero,
              value: _includeLog,
              onChanged: (v) => setState(() => _includeLog = v),
              title: const Text('Include the recent error log'),
              subtitle: const Text('Error messages only. No videos, file names, transcripts or passwords.'),
            ),
            if (_includeLog)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const Key('report-show-log'),
                  onPressed: () => setState(() => _showLog = !_showLog),
                  child: Text(_showLog ? 'Hide what is sent' : 'See what is sent'),
                ),
              ),
            if (_includeLog && _showLog)
              FutureBuilder<String>(
                future: _log,
                builder:
                    (context, snap) => Container(
                      key: const Key('report-log'),
                      padding: const EdgeInsets.all(SfSpace.sm),
                      constraints: const BoxConstraints(maxHeight: 240),
                      decoration: BoxDecoration(
                        border: Border.all(color: SfColors.textSecondary.withValues(alpha: 0.3)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SingleChildScrollView(
                        child: Text(switch (snap.data) {
                          null => 'Loading\u2026',
                          '' => 'No errors recorded on this phone.',
                          final s => s,
                        }, style: t.bodySmall?.copyWith(fontFamily: 'monospace')),
                      ),
                    ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: SfSpace.sm),
              child: Text('Also sent: app $appVersion, ${deviceSummary()}.', style: t.bodySmall),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: SfSpace.md),
                child: Text(_error!, key: const Key('report-error'), style: const TextStyle(color: SfColors.danger)),
              ),
            const SizedBox(height: SfSpace.lg),
            FilledButton.icon(
              key: const Key('report-send'),
              onPressed: _canSend ? _send : null,
              icon:
                  _sending
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.send_rounded),
              label: const Text('Send'),
            ),
          ],
        ),
      ),
    );
  }
}
