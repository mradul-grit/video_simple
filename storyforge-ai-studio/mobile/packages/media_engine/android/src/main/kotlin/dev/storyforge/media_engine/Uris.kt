package dev.storyforge.media_engine

import android.content.Context
import android.content.Intent
import android.net.Uri
import java.io.File

internal object Uris {
    /** content://, file:// or an absolute path. */
    fun parse(value: String): Uri =
        if (value.startsWith("/")) Uri.fromFile(File(value)) else Uri.parse(value)

    fun persist(context: Context, value: String): Boolean {
        val uri = parse(value)
        if (uri.scheme != "content") return true
        return try {
            context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            true
        } catch (e: SecurityException) {
            false
        }
    }
}
