package dev.storyforge.media_engine

import android.content.Context
import android.net.Uri
import android.os.StatFs
import android.provider.OpenableColumns
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/** Disk space and the copy fallback for videos the picker only lent to us temporarily. */
internal object FileCopy {
    /** Free bytes on the volume that holds [path] (or its nearest existing parent). */
    fun freeBytes(path: String): Long {
        var f = File(path)
        while (!f.exists()) f = f.parentFile ?: return 0L
        return StatFs(f.absolutePath).availableBytes
    }

    /**
     * Copies the content behind [uri] into app storage (to a .part file first, renamed when whole),
     * so a clip stays readable after the picker's temporary access ends. Refuses up front when
     * the phone does not have room for it.
     */
    suspend fun run(context: Context, uri: Uri, outPath: String): String = withContext(Dispatchers.IO) {
        val out = File(outPath).apply { parentFile?.mkdirs() }
        val part = File("$outPath.part")
        try {
            val size = try {
                context.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
                    ?.use { c -> if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null }
            } catch (e: Exception) {
                null
            }
            if (size != null && freeBytes(outPath) < size + 100L * 1024 * 1024) {
                throw FlutterError("NO_SPACE", "Not enough free space on this phone to keep this video.", "${size / 1_000_000} MB")
            }
            val input = context.contentResolver.openInputStream(uri)
                ?: throw FlutterError("COPY_UNREADABLE", "This video can't be read.", null)
            input.use { src -> part.outputStream().use { dst -> src.copyTo(dst, 1 shl 16) } }
            if (out.exists()) out.delete()
            if (!part.renameTo(out)) throw FlutterError("COPY_FAILED", "This video could not be saved.", null)
            out.absolutePath
        } catch (e: FlutterError) {
            part.delete()
            throw e
        } catch (e: Exception) {
            part.delete()
            throw FlutterError("COPY_FAILED", "This video could not be saved.", e.message)
        }
    }
}
