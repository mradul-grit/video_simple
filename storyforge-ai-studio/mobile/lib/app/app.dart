import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';
import 'theme.dart';

class StoryForgeApp extends ConsumerWidget {
  const StoryForgeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    title: 'StoryForge',
    debugShowCheckedModeBanner: false,
    theme: buildSfTheme(),
    darkTheme: buildSfTheme(),
    themeMode: ThemeMode.dark,
    routerConfig: ref.watch(routerProvider),
    // Dependencies still on package:flutter/material.dart (video_player's progress bar, supabase_flutter's
    // auth helper) read Theme and MaterialLocalizations from the old library; this hands them ours.
    // Remove once they ship on material_ui. See docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui
    // ignore: deprecated_member_use
    builder: (context, child) => MaterialUiCompatibilityBridge(child: child!),
  );
}
