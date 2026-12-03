import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../app/theme.dart';
import '../../core/api_client.dart';
import '../../shared/widgets.dart';
import 'dub_api.dart';

/// The consent sentence, exactly as the server checks it (backend app/services/voices.py).
String consentSentence(String language, String name) => switch (language) {
  'hi' =>
    'मेरा नाम ${name.trim()} है। मेरी सहमति है कि StoryForge मेरी आवाज़ का AI रूप बनाए, सिर्फ़ मेरे अपने वीडियो डब करने के लिए।',
  _ =>
    'My name is ${name.trim()}. I agree that StoryForge may create an AI version of my voice, to dub videos that I make myself.',
};

/// The user's voices on the server (newest first).
final myVoicesProvider = FutureProvider.autoDispose<List<VoiceProfile>>((ref) => ref.watch(dubApiProvider).voices());

/// Starts and stops a microphone recording. Replaced in tests.
abstract interface class VoiceRecorder {
  Future<bool> hasPermission();
  Future<void> start(String path);
  Future<String?> stop();
  Future<void> dispose();
}

class MicRecorder implements VoiceRecorder {
  final _rec = AudioRecorder();
  @override
  Future<bool> hasPermission() => _rec.hasPermission();
  @override
  Future<void> start(String path) => _rec.start(
    const RecordConfig(encoder: AudioEncoder.aacLc, sampleRate: 48000, numChannels: 1, bitRate: 128000),
    path: path,
  );
  @override
  Future<String?> stop() => _rec.stop();
  @override
  Future<void> dispose() => _rec.dispose();
}

/// Where the recording is kept until it is sent (then deleted). Replaced in tests.
final recordingDirProvider = Provider<Future<Directory> Function()>((ref) => getTemporaryDirectory);

final voiceRecorderProvider = Provider.autoDispose<VoiceRecorder>((ref) {
  final r = MicRecorder();
  ref.onDispose(r.dispose);
  return r;
});

/// Create (or delete) your own AI voice by reading the consent sentence aloud.
class MyVoiceScreen extends ConsumerStatefulWidget {
  const MyVoiceScreen({super.key});

  @override
  ConsumerState<MyVoiceScreen> createState() => _MyVoiceScreenState();
}

enum _Step { idle, recording, recorded, sending, checking }

class _MyVoiceScreenState extends ConsumerState<MyVoiceScreen> {
  static const _minSeconds = 5;
  final _name = TextEditingController();
  String _language = 'en';
  _Step _step = _Step.idle;
  String? _path;
  String? _error;
  int _seconds = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _name.dispose();
    super.dispose();
  }

  Future<void> _record() async {
    final rec = ref.read(voiceRecorderProvider);
    if (_step == _Step.recording) {
      _timer?.cancel();
      final path = await rec.stop();
      setState(() {
        _path = path;
        _step = _seconds >= _minSeconds && path != null ? _Step.recorded : _Step.idle;
        _error = _step == _Step.idle ? 'That was too short. Read the whole sentence.' : null;
      });
      return;
    }
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Type your name first: the sentence includes it.');
      return;
    }
    if (!await rec.hasPermission()) {
      setState(() => _error = 'StoryForge needs the microphone to record your voice. Allow it in Settings.');
      return;
    }
    final dir = await ref.read(recordingDirProvider)();
    await rec.start('${dir.path}/consent_${DateTime.now().millisecondsSinceEpoch}.m4a');
    setState(() {
      _step = _Step.recording;
      _seconds = 0;
      _error = null;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
      if (_seconds >= 30) unawaited(_record()); // long enough; stop for them
    });
  }

  Future<void> _send() async {
    final path = _path;
    if (path == null) return;
    final api = ref.read(dubApiProvider);
    setState(() {
      _step = _Step.sending;
      _error = null;
    });
    try {
      final created = await api.createVoice(
        name: _name.text.trim(),
        language: _language,
        recordingBytes: await File(path).length(),
      );
      await api.uploadRecording(created.uploadUrl!, path);
      var v = await api.verify(created.id);
      setState(() => _step = _Step.checking);
      for (var i = 0; i < 120 && v.status == 'verifying'; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        v = await api.voice(v.id);
      }
      unawaited(File(path).delete().catchError((Object _) => File(path)));
      if (!mounted) return;
      ref.invalidate(myVoicesProvider);
      setState(() {
        _step = _Step.idle;
        _path = null;
        _error = v.ready ? null : (v.message ?? 'Your voice could not be made. Try again.');
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _step = _Step.recorded;
          _error = e.message;
        });
      }
    }
  }

  Future<void> _delete(VoiceProfile v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (d) => AlertDialog(
            title: const Text('Delete your AI voice?'),
            content: const Text(
              'Your recording is deleted from the server now. Dubs you already made stay in your projects.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
            ],
          ),
    );
    if (ok != true) return;
    try {
      await ref.read(dubApiProvider).deleteVoice(v.id);
      ref.invalidate(myVoicesProvider);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final voices = ref.watch(myVoicesProvider);
    final ready = voices.value?.where((v) => v.ready).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Your AI voice')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(SfSpace.lg),
          children: [
            Text(
              'Dub your videos into other languages in your own voice. StoryForge makes the voice from one '
              'short recording of you reading the sentence below, which is also your consent.',
              style: t.bodyMedium,
            ),
            const SizedBox(height: SfSpace.md),
            ...switch (voices) {
              AsyncLoading() => [const LinearProgressIndicator()],
              AsyncError(:final error) => [ErrorView(error: error, onRetry: () => ref.invalidate(myVoicesProvider))],
              _ when ready != null => _readyView(context, ready),
              _ => _createView(context),
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _readyView(BuildContext context, VoiceProfile v) {
    final t = Theme.of(context).textTheme;
    return [
      Card(
        child: ListTile(
          leading: const Icon(Icons.record_voice_over_rounded, color: SfColors.accent),
          title: Text('${v.name}\u2019s voice is ready', key: const Key('voice-ready')),
          subtitle: const Text('Open a video, then Voice \u2192 Dub into another language.'),
        ),
      ),
      const SizedBox(height: SfSpace.md),
      Text(
        'Only you can use this voice, only for your own videos. When you publish a dubbed video, mark it as '
        'AI-altered (YouTube and Instagram ask for this).',
        style: t.bodySmall,
      ),
      const SizedBox(height: SfSpace.lg),
      OutlinedButton.icon(
        onPressed: () => _delete(v),
        icon: const Icon(Icons.delete_outline_rounded),
        label: const Text('Delete my AI voice'),
      ),
    ];
  }

  List<Widget> _createView(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final busy = _step == _Step.sending || _step == _Step.checking;
    final name = _name.text.trim().isEmpty ? '\u2026' : _name.text.trim();
    return [
      TextField(
        key: const Key('voice-name'),
        controller: _name,
        enabled: _step == _Step.idle,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Your name'),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: SfSpace.md),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'en', label: Text('English')),
          ButtonSegment(value: 'hi', label: Text('\u0939\u093f\u0902\u0926\u0940')),
        ],
        selected: {_language},
        onSelectionChanged: _step == _Step.idle ? (v) => setState(() => _language = v.first) : null,
      ),
      const SizedBox(height: SfSpace.lg),
      Text('Read this aloud, clearly, in a quiet room:', style: t.titleSmall),
      const SizedBox(height: SfSpace.sm),
      Container(
        padding: const EdgeInsets.all(SfSpace.md),
        decoration: BoxDecoration(color: SfColors.surfaceRaised, borderRadius: BorderRadius.circular(SfRadius.md)),
        child: Text(consentSentence(_language, name), key: const Key('consent-sentence'), style: t.titleMedium),
      ),
      const SizedBox(height: SfSpace.lg),
      Center(
        child: FilledButton.icon(
          key: const Key('record-button'),
          onPressed: busy ? null : _record,
          style: FilledButton.styleFrom(
            backgroundColor: _step == _Step.recording ? SfColors.danger : null,
            minimumSize: const Size(220, 52),
          ),
          icon: Icon(_step == _Step.recording ? Icons.stop_rounded : Icons.mic_rounded),
          label: Text(switch (_step) {
            _Step.recording => 'Stop  \u00b7  0:${_seconds.toString().padLeft(2, '0')}',
            _Step.recorded => 'Record again',
            _ => 'Start recording',
          }),
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: SfSpace.md),
        Text(_error!, key: const Key('voice-error'), style: t.bodyMedium?.copyWith(color: SfColors.danger)),
      ],
      const SizedBox(height: SfSpace.lg),
      PrimaryButton(
        label: switch (_step) {
          _Step.sending => 'Sending\u2026',
          _Step.checking => 'Checking your recording\u2026',
          _ => 'Create my AI voice',
        },
        busy: busy,
        onPressed: _step == _Step.recorded ? _send : () {},
      ),
      const SizedBox(height: SfSpace.sm),
      Text(
        'Your recording is checked, then kept only to make your voice. Delete it any time here or by deleting '
        'your account.',
        style: t.bodySmall,
      ),
    ];
  }
}
