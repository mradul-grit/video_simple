package dev.storyforge.media_engine

import android.content.Context
import android.media.MediaCodecInfo
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Final render: H.264 High + AAC MP4 on the device's hardware encoder. */
@UnstableApi
internal class Exporter(private val context: Context) {
    suspend fun run(
        plan: Plan,
        outPath: String,
        taskId: String,
        tasks: TaskRegistry,
        onProgress: (Double) -> Unit,
    ): String = suspendCancellableCoroutine { cont ->
        val out = File(outPath)
        out.parentFile?.mkdirs()
        out.delete()

        val composition = try {
            PlanComposition.build(context, plan, forExport = true)
        } catch (e: Exception) {
            cont.resumeWithException(FlutterError("PLAN_UNSUPPORTED", "This edit can't be exported.", e.message))
            return@suspendCancellableCoroutine
        }

        ExportService.start(context)
        val handler = Handler(Looper.getMainLooper())
        val holder = ProgressHolder()
        var finished = false
        lateinit var transformer: Transformer
        val poll = object : Runnable {
            override fun run() {
                if (finished) return
                if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                    onProgress(holder.progress / 100.0)
                    ExportService.progress(context, holder.progress / 100.0)
                }
                handler.postDelayed(this, 250)
            }
        }
        fun finish(ok: Boolean?) {
            finished = true
            handler.removeCallbacks(poll)
            tasks.remove(taskId)
            ExportService.stop(context, ok)
        }

        val encoders = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(
                VideoEncoderSettings.Builder()
                    .setBitrate(videoBitrate(plan.width, plan.height))
                    .setEncodingProfileLevel(
                        MediaCodecInfo.CodecProfileLevel.AVCProfileHigh,
                        if (plan.width.toLong() * plan.height > 2_228_224) MediaCodecInfo.CodecProfileLevel.AVCLevel51 else MediaCodecInfo.CodecProfileLevel.AVCLevel42,
                    )
                    .setiFrameIntervalSeconds(1f)
                    .build(),
            )
            .setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(AUDIO_BITRATE).build())
            .build()

        transformer = Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoders)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    finish(true)
                    onProgress(1.0)
                    if (cont.isActive) cont.resume(out.absolutePath)
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    finish(false)
                    out.delete()
                    if (cont.isActive) {
                        cont.resumeWithException(
                            FlutterError(
                                "EXPORT_FAILED",
                                "The video couldn't be exported on this phone.",
                                "${exportException.errorCodeName}: ${exportException.message}",
                            ),
                        )
                    }
                }
            })
            .build()

        val cancel = {
            if (!finished) {
                finish(null)
                transformer.cancel()
                out.delete()
                if (cont.isActive) cont.resumeWithException(FlutterError("CANCELLED", "Cancelled.", null))
            }
        }
        tasks.put(taskId, cancel)
        cont.invokeOnCancellation { handler.post { cancel() } }
        transformer.start(composition, out.absolutePath)
        handler.post(poll)
    }

    private companion object {
        const val VIDEO_BITRATE = 12_000_000

        /** 12 Mbit/s at 1080x1920, scaled with the pixel count: about 21 at 2K and 40 at 4K. */
        fun videoBitrate(width: Int, height: Int): Int =
            (VIDEO_BITRATE * (width.toDouble() * height / (1080.0 * 1920))).toInt().coerceIn(VIDEO_BITRATE, 40_000_000)
        const val AUDIO_BITRATE = 192_000
    }
}
