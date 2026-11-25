package dev.storyforge.storyforge_mobile

import android.app.ActivityManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.media.MediaCodecList
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.effect.TextureOverlay
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import com.google.common.collect.ImmutableList
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Proof of concept: export an edit on the device with Media3 Transformer, from the same
 * decisions the server renderer receives (source ranges + caption lines/geometry from
 * caption_layout.dart). Not used by the production export path.
 *
 * Channel "storyforge/transformer_poc":
 *   capabilities() -> codecs, memory class, low-RAM flag, thermal status
 *   export({input, output, ranges: [[start_s, end_s]], captions: [{start, end, lines, size, first_y, step}]})
 *     -> {ok, elapsed_ms, bytes, encoder} or {ok: false, error}
 * Caption start/end are in OUTPUT seconds (after cuts), exactly as the renderer maps them.
 */
@OptIn(UnstableApi::class)
object TransformerPoc {
    private const val W = 1080
    private const val H = 1920
    private const val BOX = 18 // drawtext boxborderw
    private const val BORDER = 3 // drawtext borderw

    fun register(engine: FlutterEngine, context: Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "storyforge/transformer_poc").setMethodCallHandler { call, result ->
            when (call.method) {
                "capabilities" -> result.success(capabilities(context))
                "export" -> export(context, call.arguments as Map<*, *>, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun capabilities(context: Context): Map<String, Any?> {
        val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { it.isEncoder }
            .flatMap { info -> info.supportedTypes.filter { it.startsWith("video/") }.map { info to it } }
            .map { (info, type) ->
                val caps = info.getCapabilitiesForType(type).videoCapabilities
                mapOf(
                    "name" to info.name,
                    "type" to type,
                    "hardware" to (if (Build.VERSION.SDK_INT >= 29) info.isHardwareAccelerated else null),
                    "max_width" to caps?.supportedWidths?.upper,
                    "max_height" to caps?.supportedHeights?.upper,
                    "supports_1080x1920" to (caps?.isSizeSupported(1080, 1920) ?: false),
                )
            }
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        return mapOf(
            "sdk" to Build.VERSION.SDK_INT,
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "memory_class_mb" to am.memoryClass,
            "large_memory_class_mb" to am.largeMemoryClass,
            "low_ram" to am.isLowRamDevice,
            "thermal_status" to (if (Build.VERSION.SDK_INT >= 29) pm.currentThermalStatus else null),
            "video_encoders" to codecs,
        )
    }

    private fun export(context: Context, args: Map<*, *>, result: MethodChannel.Result) {
        val input = args["input"] as String
        val output = args["output"] as String
        val ranges = (args["ranges"] as List<*>).map { r -> (r as List<*>).map { (it as Number).toDouble() } }
        val captions = (args["captions"] as List<*>? ?: emptyList<Any>()).map { it as Map<*, *> }
        File(output).delete()

        val uri = Uri.fromFile(File(input))
        val letterbox = Presentation.createForWidthAndHeight(W, H, Presentation.LAYOUT_SCALE_TO_FIT)
        val items = ranges.map { (start, end) ->
            val media = MediaItem.Builder()
                .setUri(uri)
                .setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs((start * 1000).toLong())
                        .setEndPositionMs((end * 1000).toLong())
                        .build(),
                )
                .build()
            EditedMediaItem.Builder(media)
                .setEffects(Effects(ImmutableList.of<AudioProcessor>(), ImmutableList.of<Effect>(letterbox)))
                .build()
        }
        val compositionEffects =
            if (captions.isEmpty()) {
                Effects.EMPTY
            } else {
                val overlays = ImmutableList.of<TextureOverlay>(CaptionOverlay(context, captions))
                Effects(ImmutableList.of<AudioProcessor>(), ImmutableList.of<Effect>(OverlayEffect(overlays)))
            }
        val composition = Composition.Builder(EditedMediaItemSequence(items))
            .setEffects(compositionEffects)
            .build()

        val started = SystemClock.elapsedRealtime()
        val transformer = Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    // Copy to public Downloads so the file survives `flutter drive` uninstalling the app.
                    val published = publishToDownloads(context, File(output))
                    result.success(
                        mapOf(
                            "ok" to true,
                            "elapsed_ms" to (SystemClock.elapsedRealtime() - started),
                            "bytes" to File(output).length(),
                            "video_encoder" to exportResult.videoEncoderName,
                            "audio_encoder" to exportResult.audioEncoderName,
                            "duration_ms" to exportResult.durationMs,
                            "published" to published,
                        ),
                    )
                }

                override fun onError(composition: Composition, exportResult: ExportResult, e: ExportException) {
                    result.success(mapOf("ok" to false, "error" to "${e.errorCodeName}: ${e.message}"))
                }
            })
            .build()
        transformer.start(composition, output)
    }

    /** Copy [file] to Download/StoryForgePoc via MediaStore (API 29+, no permission). Returns the path or an error. */
    private fun publishToDownloads(context: Context, file: File): String {
        if (Build.VERSION.SDK_INT < 29) return "skipped: API ${Build.VERSION.SDK_INT}"
        return try {
            val values = android.content.ContentValues().apply {
                put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, file.name)
                put(android.provider.MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH, "Download/StoryForgePoc")
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return "error: insert returned null"
            resolver.openOutputStream(uri)!!.use { out -> file.inputStream().use { it.copyTo(out) } }
            "/sdcard/Download/StoryForgePoc/${file.name}"
        } catch (e: Exception) {
            "error: ${e.message}"
        }
    }

    /** Full-frame caption bitmaps drawn like FFmpeg drawtext, shown on the output timeline. */
    private class CaptionOverlay(context: Context, specs: List<Map<*, *>>) : BitmapOverlay() {
        private data class Cap(val startUs: Long, val endUs: Long, val bitmap: Bitmap)

        private val blank = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888)
        private val caps: List<Cap>

        init {
            val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset("assets/fonts/DejaVuSans-Bold.ttf")
            val font = Typeface.createFromAsset(context.assets, key)
            caps = specs.map { s ->
                val lines = (s["lines"] as List<*>).map { it as String }
                val size = (s["size"] as Number).toFloat()
                val firstY = (s["first_y"] as Number).toFloat()
                val step = (s["step"] as Number).toFloat()
                Cap(
                    ((s["start"] as Number).toDouble() * 1e6).toLong(),
                    ((s["end"] as Number).toDouble() * 1e6).toLong(),
                    draw(lines, font, size, firstY, step),
                )
            }
        }

        private fun draw(lines: List<String>, font: Typeface, size: Float, firstY: Float, step: Float): Bitmap {
            val bmp = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = font; textSize = size; color = Color.WHITE }
            val stroke = Paint(fill).apply {
                style = Paint.Style.STROKE
                strokeWidth = 2f * BORDER
                strokeJoin = Paint.Join.ROUND
                color = Color.argb(204, 0, 0, 0) // black @ 0.8
            }
            val box = Paint().apply { color = Color.argb(115, 0, 0, 0) } // black @ 0.45
            val fm = fill.fontMetrics
            val textH = fm.descent - fm.ascent
            lines.forEachIndexed { j, line ->
                val top = firstY + j * step
                val w = fill.measureText(line)
                val x = (W - w) / 2f
                canvas.drawRect(x - BOX, top - BOX, x + w + BOX, top + textH + BOX, box)
                val baseline = top - fm.ascent
                canvas.drawText(line, x, baseline, stroke)
                canvas.drawText(line, x, baseline, fill)
            }
            return bmp
        }

        override fun getBitmap(presentationTimeUs: Long): Bitmap =
            caps.firstOrNull { presentationTimeUs >= it.startUs && presentationTimeUs < it.endUs }?.bitmap ?: blank
    }
}
