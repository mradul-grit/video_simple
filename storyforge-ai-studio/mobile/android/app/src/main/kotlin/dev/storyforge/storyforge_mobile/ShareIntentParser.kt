package dev.storyforge.storyforge_mobile

import android.content.Intent
import android.net.Uri
import android.os.Build

/** What a share into the app carries: video Uris (as strings) and/or plain text. */
data class ShareResult(val videoUris: List<String>, val text: String?) {
    fun toMap(): Map<String, Any?> = mapOf("videoUris" to videoUris, "text" to text)
}

/**
 * Turns an `ACTION_SEND` / `ACTION_SEND_MULTIPLE` intent into a [ShareResult]. It never opens,
 * copies or fetches anything: video Uris are handed on as they are, and shared text (a link) is
 * only passed along so the app can explain that links cannot be used.
 *
 * [parse] holds the rules and takes plain values, so it runs in JVM unit tests without Android.
 * [fromIntent] only reads the extras out of an [Intent].
 */
object ShareIntentParser {
    private const val ACTION_SEND = "android.intent.action.SEND"
    private const val ACTION_SEND_MULTIPLE = "android.intent.action.SEND_MULTIPLE"

    fun parse(action: String?, mimeType: String?, streamUris: List<String>, text: String?): ShareResult? {
        if (action != ACTION_SEND && action != ACTION_SEND_MULTIPLE) return null
        val type = mimeType?.lowercase()
        val carriesVideo = type != null && (type.startsWith("video/") || type == "*/*")
        val videos = if (carriesVideo) streamUris.filter { it.isNotBlank() }.distinct() else emptyList()
        val cleanText = text?.trim()?.takeIf { it.isNotEmpty() }
        if (videos.isEmpty() && cleanText == null) return null
        return ShareResult(videos, cleanText)
    }

    fun fromIntent(intent: Intent?): ShareResult? {
        if (intent == null) return null
        return parse(
            action = intent.action,
            mimeType = intent.type,
            streamUris = streamUris(intent).map { it.toString() },
            text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
        )
    }

    /** The Uris the sender attached, from EXTRA_STREAM and, failing that, ClipData. */
    fun streamUris(intent: Intent): List<Uri> {
        val found = LinkedHashSet<Uri>()
        if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)?.let { found.addAll(it) }
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { found.addAll(it) }
            }
        } else {
            val single: Uri? = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (single != null) found.add(single)
        }
        if (found.isEmpty()) {
            val clip = intent.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { found.add(it) }
            }
        }
        return found.toList()
    }
}
