import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'core/config.dart';
import 'core/crash_reporter.dart';
import 'core/providers.dart';
import 'core/server_address.dart';

Future<void> main() async {
  CrashReporter.instance.guard(() => unawaited(_start()));
}

Future<void> _start() async {
  WidgetsFlutterBinding.ensureInitialized();
  CrashReporter.instance.install();
  if (kReleaseMode && AppConfig.apiBaseUrl.contains('10.0.2.2')) {
    // A release build without --dart-define=SF_API_BASE_URL can never connect (plain HTTP is blocked).
    runApp(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('This build has no server address. Rebuild with SF_API_BASE_URL.'))),
      ),
    );
    return;
  }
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
