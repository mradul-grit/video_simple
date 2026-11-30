package dev.storyforge.media_engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * A gallery photo becomes a clip: copied into the project as an upright JPEG no larger than
 * needed, so preview and export never decode a 50-megapixel original or depend on EXIF.
 */
internal object PhotoImport {
    const val DEFAULT_DURATION_MS = 3000L

    suspend fun run(context: Context, uri: Uri, outPath: String, maxSize: Int): ClipInfo = withContext(Dispatchers.IO) {
        val resolver = context.contentResolver
        fun open() = (if (uri.scheme == "file" || uri.scheme == null) File(uri.path!!).inputStream() else resolver.openInputStream(uri))
            ?: throw FlutterError("PHOTO_UNREADABLE", "This photo can't be read.", null)

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        open().use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw FlutterError("PHOTO_UNREADABLE", "This photo can't be read.", bounds.outMimeType)
        }
        val rotation = try {
            open().use {
                when (ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270
                    else -> 0
                }
            }
        } catch (e: Exception) {
            0
        }
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxSize) sample *= 2
        var bmp = open().use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample }) }
            ?: throw FlutterError("PHOTO_UNREADABLE", "This photo can't be read.", null)

        val scale = maxSize.toFloat() / max(bmp.width, bmp.height)
        if (rotation != 0 || scale < 1f) {
            val m = Matrix().apply {
                if (scale < 1f) postScale(scale, scale)
                if (rotation != 0) postRotate(rotation.toFloat())
            }
            val turned = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
            if (turned !== bmp) bmp.recycle()
            bmp = turned
        }
        // Encoders want even sizes; drop at most one pixel row/column.
        val w = bmp.width / 2 * 2
        val h = bmp.height / 2 * 2
        if (w != bmp.width || h != bmp.height) {
            val even = Bitmap.createBitmap(bmp, 0, 0, w, h)
            if (even !== bmp) bmp.recycle()
            bmp = even
        }
        val out = File(outPath).apply { parentFile?.mkdirs() }
        out.outputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 90, it) }
        bmp.recycle()

        val (name, size) = nameAndSize(context, uri)
        ClipInfo(
            uri = out.absolutePath,
            durationMs = DEFAULT_DURATION_MS,
            width = w.toLong(),
            height = h.toLong(),
            rotation = 0,
            fps = 30.0,
            hasAudio = false,
            isHdr = false,
            createdAtMs = dateTaken(context, uri),
            displayName = name,
            sizeBytes = size,
            isImage = true,
        )
    }

    private fun nameAndSize(context: Context, uri: Uri): Pair<String?, Long?> {
        if (uri.scheme != "content") return File(uri.path ?: "").let { it.name to it.length() }
        return try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
                ?.use { c -> if (!c.moveToFirst()) null to null else c.getString(0) to (if (c.isNull(1)) null else c.getLong(1)) }
                ?: (null to null)
        } catch (e: Exception) {
            null to null
        }
    }

    private fun dateTaken(context: Context, uri: Uri): Long? {
        if (uri.scheme != "content") return uri.path?.let { File(it).lastModified().takeIf { t -> t > 0 } }
        for (column in listOf(MediaStore.MediaColumns.DATE_TAKEN, "last_modified")) {
            try {
                context.contentResolver.query(uri, arrayOf(column), null, null, null)?.use { c ->
                    if (c.moveToFirst() && !c.isNull(0)) c.getLong(0).takeIf { it > 0 }?.let { return it }
                }
            } catch (e: Exception) {
                continue
            }
        }
        return null
    }

    /** Thumbnail of an imported photo (same JPEG, smaller). */
    fun thumbnail(path: String, maxSize: Int, outDir: String): List<String> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxSize) sample *= 2
        val bmp = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return emptyList()
        val scale = maxSize.toFloat() / max(bmp.width, bmp.height)
        val small = if (scale < 1f) {
            Bitmap.createScaledBitmap(bmp, (bmp.width * scale).roundToInt(), (bmp.height * scale).roundToInt(), true)
        } else {
            bmp
        }
        val f = File(File(outDir).apply { mkdirs() }, "thumb_00.jpg")
        f.outputStream().use { small.compress(Bitmap.CompressFormat.JPEG, 82, it) }
        if (small !== bmp) small.recycle()
        bmp.recycle()
        return listOf(f.absolutePath)
    }
}
