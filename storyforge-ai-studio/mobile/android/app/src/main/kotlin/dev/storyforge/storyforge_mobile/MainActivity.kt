package dev.storyforge.storyforge_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // On-device export proof of concept: real in debug builds, a no-op in profile/release.
        TransformerPoc.register(flutterEngine, applicationContext)
    }
}
