package dev.storyforge.media_engine

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.max
import kotlin.math.roundToInt

internal object Thumbnails {
    suspend fun run(context: Context, uri: Uri, count: Int, maxSize: Int, outDir: String): List<String> =
        withContext(Dispatchers.IO) {
            require(count in 1..60) { "count must be 1..60" }
            if (isPhotoPath(uri)) return@withContext PhotoImport.thumbnail(uri.path!!, maxSize, outDir)
            val dir = File(outDir).apply { mkdirs() }
            val mmr = MediaMetadataRetriever()
            try {
                try {
                    mmr.setDataSource(context, uri)
                } catch (e: Exception) {
                    throw FlutterError("THUMB_UNREADABLE", "This video can't be read.", e.message)
                }
                val durationUs = (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) * 1000
                (0 until count).mapNotNull { i ->
                    // Centre of each of [count] equal slices, so the first frame isn't a black fade-in.
                    val t = (durationUs * (2 * i + 1)) / (2L * count)
                    frame(mmr, t, maxSize)?.let { bmp ->
                        val f = File(dir, "thumb_%02d.jpg".format(i))
                        f.outputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 82, it) }
                        bmp.recycle()
                        f.absolutePath
                    }
                }
            } finally {
                mmr.release()
            }
        }

    /** Imported photos are JPEG files in app storage (see PhotoImport). */
    fun isPhotoPath(uri: Uri): Boolean =
        (uri.scheme == "file" || uri.scheme == null) && uri.path?.lowercase()?.let { it.endsWith(".jpg") || it.endsWith(".jpeg") } == true

    /** Frames come back already rotated for display. */
    private fun frame(mmr: MediaMetadataRetriever, timeUs: Long, maxSize: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= 27) {
            return mmr.getScaledFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, maxSize, maxSize)
        }
        val full = mmr.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: return null
        val scale = maxSize.toDouble() / max(full.width, full.height)
        if (scale >= 1) return full
        return Bitmap.createScaledBitmap(full, (full.width * scale).roundToInt(), (full.height * scale).roundToInt(), true)
            .also { full.recycle() }
    }
}
