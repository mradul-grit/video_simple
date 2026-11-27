import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'core/providers.dart';
import 'core/server_address.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The server address the user chose on this device, read before the first request is made.
  final store = PrefsServerAddressStore();
  String? saved;
  try {
    saved = await store.read();
  } catch (_) {
    saved = null; // unreadable preferences: fall back to the build's default address
  }
  runApp(
    ProviderScope(
      overrides: [
        serverAddressStoreProvider.overrideWithValue(store),
        savedServerAddressProvider.overrideWithValue(saved),
      ],
      child: const StoryForgeApp(),
    ),
  );
}
