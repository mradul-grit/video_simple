package dev.storyforge.storyforge_mobile

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Native media work lives in the media_engine plugin (mobile/packages/media_engine).
// This activity only forwards "Share to StoryForge" intents to Dart (design: Decision 5).
//
// Channel "dev.storyforge/share":
//   Dart -> native  "getInitialShare": returns the share that arrived before Dart was listening
//                    (cold start) as {videoUris: [..], text: ..}, or null. It also marks Dart as
//                    ready, so later shares are pushed.
//   native -> Dart  "onShare": a share that arrives while the app is running (onNewIntent).
// Each share is delivered once: the intent is marked consumed, and an activity that Android
// recreates from saved state does not replay the intent that launched it.
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var dartReady = false
    private var pending: ShareResult? = null
    private var recreated = false

    override fun onCreate(savedInstanceState: Bundle?) {
        recreated = savedInstanceState != null
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialShare" -> {
                    dartReady = true
                    val share = pending
                    pending = null
                    result.success(share?.toMap())
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
        // Cold start: the launching intent is read here, before Dart can ask for it.
        if (!recreated) handleShare(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        channel?.setMethodCallHandler(null)
        channel = null
        dartReady = false
        super.cleanUpFlutterEngine(flutterEngine)
    }

    // launchMode="singleTop": a share while the app is open arrives here.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // Keep the new intent: it carries the temporary read grant for the shared Uri.
        setIntent(intent)
        handleShare(intent)
    }

    private fun handleShare(intent: Intent?) {
        if (intent == null || intent.getBooleanExtra(EXTRA_CONSUMED, false)) return
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val share = ShareIntentParser.fromIntent(intent) ?: return
        intent.putExtra(EXTRA_CONSUMED, true)
        share.videoUris.forEach { tryPersist(it) }
        if (dartReady) {
            channel?.invokeMethod("onShare", share.toMap())
        } else {
            pending = share
        }
    }

    // A persistable grant keeps the Uri readable after this task ends. It is not always offered
    // (many senders give only a temporary grant), so a failure is fine: the temporary grant lasts
    // as long as this activity's task, which covers the analysis.
    private fun tryPersist(value: String) {
        try {
            val uri = Uri.parse(value)
            if (uri.scheme != "content") return
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) {
        } catch (_: IllegalArgumentException) {
        }
    }

    companion object {
        const val CHANNEL = "dev.storyforge/share"
        private const val EXTRA_CONSUMED = "dev.storyforge.share_consumed"
    }
}
