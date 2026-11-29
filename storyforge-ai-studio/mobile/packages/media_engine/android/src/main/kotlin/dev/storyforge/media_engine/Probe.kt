package dev.storyforge.media_engine

import android.content.Context
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.OpenableColumns
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

internal object Probe {
    suspend fun run(context: Context, uri: Uri, original: String): ClipInfo = withContext(Dispatchers.IO) {
        val mmr = MediaMetadataRetriever()
        try {
            try {
                mmr.setDataSource(context, uri)
            } catch (e: Exception) {
                throw FlutterError("PROBE_UNREADABLE", "This video can't be read.", e.message)
            }
            fun meta(key: Int) = mmr.extractMetadata(key)
            val hasVideo = meta(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes"
            if (!hasVideo) throw FlutterError("PROBE_NO_VIDEO", "This file has no video track.", null)

            val durationMs = meta(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            val width = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toLongOrNull() ?: 0L
            val height = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toLongOrNull() ?: 0L
            val rotation = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toLongOrNull() ?: 0L
            val hasAudio = meta(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            val isHdr = Build.VERSION.SDK_INT >= 30 &&
                meta(MediaMetadataRetriever.METADATA_KEY_COLOR_TRANSFER)?.toIntOrNull()
                    .let { it == MediaFormat.COLOR_TRANSFER_ST2084 || it == MediaFormat.COLOR_TRANSFER_HLG }
            val fps = frameRate(context, uri)
                ?: if (Build.VERSION.SDK_INT >= 28 && durationMs > 0) {
                    meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toDoubleOrNull()
                        ?.let { it * 1000.0 / durationMs }
                } else null

            val (name, size) = nameAndSize(context, uri)
            // Best to worst: the MP4's own creation time, the gallery's DATE_TAKEN, the provider's
            // last-modified time, then the file's modified time.
            val created = parseMp4Date(meta(MediaMetadataRetriever.METADATA_KEY_DATE))
                ?: queryTime(context, uri, MediaStore.MediaColumns.DATE_TAKEN)
                ?: queryTime(context, uri, "last_modified")
                ?: uri.path?.takeIf { uri.scheme == "file" }?.let { File(it).lastModified().takeIf { t -> t > 0 } }

            ClipInfo(
                uri = original,
                durationMs = durationMs,
                width = width,
                height = height,
                rotation = rotation,
                fps = fps ?: 30.0,
                hasAudio = hasAudio,
                isHdr = isHdr,
                createdAtMs = created,
                displayName = name,
                sizeBytes = size,
            )
        } finally {
            mmr.release()
        }
    }

    private fun frameRate(context: Context, uri: Uri): Double? {
        val ex = MediaExtractor()
        return try {
            ex.setDataSource(context, uri, null)
            (0 until ex.trackCount).map { ex.getTrackFormat(it) }
                .firstOrNull { it.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true }
                ?.takeIf { it.containsKey(MediaFormat.KEY_FRAME_RATE) }
                ?.let { f ->
                    runCatching { f.getInteger(MediaFormat.KEY_FRAME_RATE).toDouble() }
                        .getOrElse { runCatching { f.getFloat(MediaFormat.KEY_FRAME_RATE).toDouble() }.getOrNull() }
                }
        } catch (e: Exception) {
            null
        } finally {
            ex.release()
        }
    }

    private fun nameAndSize(context: Context, uri: Uri): Pair<String?, Long?> {
        if (uri.scheme == "file") {
            val f = File(uri.path ?: return null to null)
            return f.name to f.length()
        }
        return try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
                ?.use { c ->
                    if (!c.moveToFirst()) null to null
                    else c.getString(0) to (if (c.isNull(1)) null else c.getLong(1))
                } ?: (null to null)
        } catch (e: Exception) {
            null to null
        }
    }

    /** Reads one millisecond-timestamp column from a content URI, if the provider has it. */
    private fun queryTime(context: Context, uri: Uri, column: String): Long? {
        if (uri.scheme != "content") return null
        return try {
            context.contentResolver.query(uri, arrayOf(column), null, null, null)
                ?.use { c -> if (c.moveToFirst() && !c.isNull(0)) c.getLong(0).takeIf { it > 0 } else null }
        } catch (e: Exception) {
            null
        }
    }

    /** MP4 creation time, e.g. "20261126T071502.000Z". 1904/1970 placeholders are ignored. */
    private fun parseMp4Date(value: String?): Long? {
        if (value.isNullOrBlank()) return null
        for (pattern in listOf("yyyyMMdd'T'HHmmss.SSS'Z'", "yyyyMMdd'T'HHmmss'Z'", "yyyyMMdd'T'HHmmss")) {
            try {
                val f = SimpleDateFormat(pattern, Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
                val t = f.parse(value)?.time ?: continue
                return t.takeIf { it > 86_400_000L * 365 }
            } catch (e: Exception) {
                continue
            }
        }
        return null
    }
}
