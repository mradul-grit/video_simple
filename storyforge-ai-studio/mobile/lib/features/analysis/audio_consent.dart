import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers.dart';

/// Remembers that the user agreed to send clip audio to the server. Asked once per server.
abstract interface class ConsentStore {
  Future<bool> granted(String server);
  Future<void> grant(String server);
}

class PrefsConsentStore implements ConsentStore {
  static String _key(String server) => 'sf_audio_consent_v1:$server';

  @override
  Future<bool> granted(String server) async => (await SharedPreferences.getInstance()).getBool(_key(server)) ?? false;

  @override
  Future<void> grant(String server) async => (await SharedPreferences.getInstance()).setBool(_key(server), true);
}

class MemoryConsentStore implements ConsentStore {
  MemoryConsentStore({this.given = false});

  bool given;

  @override
  Future<bool> granted(String server) async => given;

  @override
  Future<void> grant(String server) async => given = true;
}

final consentStoreProvider = Provider<ConsentStore>((ref) => PrefsConsentStore());

/// Asks before any audio leaves the phone (first time for this server only).
/// Returns true when analysis may upload audio.
Future<bool> ensureAudioConsent(BuildContext context, WidgetRef ref) async {
  final store = ref.read(consentStoreProvider);
  final server = ref.read(apiBaseUrlProvider);
  if (await store.granted(server)) return true;
  if (!context.mounted) return false;
  final host = Uri.tryParse(server)?.host ?? server;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder:
        (d) => AlertDialog(
          title: const Text('Send your voice for analysis?'),
          content: Text(
            'To find pauses, write subtitles and clean up your voice, the sound of your clips is sent '
            'to the StoryForge server ($host).\n\n'
            'Your video stays on this phone. The uploaded sound is deleted as soon as it is processed; '
            'the results are removed after 7 days.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Send audio')),
          ],
        ),
  );
  if (ok == true) await store.grant(server);
  return ok == true;
}
