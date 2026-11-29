package dev.storyforge.media_engine

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/** Gallery save and hand-off to other apps. */
internal object Sharing {
    private const val INSTAGRAM = "com.instagram.android"
    private const val REELS_ACTION = "com.instagram.share.ADD_TO_REEL"
    private const val ALBUM = "StoryForge"

    /** Copies [path] into Movies/StoryForge and returns the new gallery item's content:// URI. */
    suspend fun saveToGallery(context: Context, path: String, displayName: String): String = withContext(Dispatchers.IO) {
        val src = File(path)
        if (!src.exists()) throw FlutterError("SAVE_NO_FILE", "The exported video is missing. Export it again.", path)
        val resolver = context.contentResolver
        val name = if (displayName.endsWith(".mp4", ignoreCase = true)) displayName else "$displayName.mp4"
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, name)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.DATE_TAKEN, System.currentTimeMillis())
            if (Build.VERSION.SDK_INT >= 29) {
                put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/$ALBUM")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
        }
        val collection = if (Build.VERSION.SDK_INT >= 29) {
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        }
        val item = resolver.insert(collection, values)
            ?: throw FlutterError("SAVE_FAILED", "The gallery refused the video.", null)
        try {
            resolver.openOutputStream(item)?.use { out -> src.inputStream().use { it.copyTo(out, 1 shl 16) } }
                ?: throw FlutterError("SAVE_FAILED", "Couldn't write to the gallery.", null)
            if (Build.VERSION.SDK_INT >= 29) {
                resolver.update(item, ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }, null, null)
            }
            item.toString()
        } catch (e: Exception) {
            resolver.delete(item, null, null)
            if (e is FlutterError) throw e
            throw FlutterError("SAVE_FAILED", "Couldn't save to the gallery. Check free space.", e.message)
        }
    }

    /** Opens the system share sheet for a gallery (content://) URI. */
    fun shareVideo(context: Context, activity: Activity?, uri: String, title: String) {
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "video/mp4"
            putExtra(Intent.EXTRA_STREAM, Uri.parse(uri))
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(send, title)
        start(context, activity, chooser)
    }

    fun canShareToReels(context: Context): Boolean = try {
        context.packageManager.getPackageInfo(INSTAGRAM, 0)
        context.packageManager.resolveActivity(
            Intent(REELS_ACTION).setPackage(INSTAGRAM).setType("video/*"),
            0,
        ) != null
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    /** Opens Instagram's Reels composer with the video (Meta "Sharing to Reels"). */
    fun shareToReels(context: Context, activity: Activity?, uri: String, appId: String) {
        val media = Uri.parse(uri)
        val intent = Intent(REELS_ACTION).apply {
            setPackage(INSTAGRAM)
            putExtra("com.instagram.platform.extra.APPLICATION_ID", appId)
            setDataAndType(media, "video/*")
            putExtra(Intent.EXTRA_STREAM, media)
            flags = Intent.FLAG_GRANT_READ_URI_PERMISSION
        }
        val pm = context.packageManager
        for (info in pm.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)) {
            context.grantUriPermission(info.activityInfo.packageName, media, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        if (pm.resolveActivity(intent, 0) == null) {
            throw FlutterError("REELS_UNAVAILABLE", "Instagram can't take this video right now.", null)
        }
        start(context, activity, intent)
    }

    private fun start(context: Context, activity: Activity?, intent: Intent) {
        if (activity != null) {
            activity.startActivity(intent)
        } else {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}
