package dev.storyforge.media_engine

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Audio-only export for cloud analysis: 48 kHz, mono, AAC ~96 kbps, MP4 container. */
@OptIn(UnstableApi::class)
internal class AudioExtractor(private val context: Context) {
    suspend fun run(
        uri: Uri,
        outPath: String,
        taskId: String,
        tasks: TaskRegistry,
        onProgress: (Double) -> Unit,
    ): String = suspendCancellableCoroutine { cont ->
        val final = File(outPath)
        final.parentFile?.mkdirs()
        final.delete()
        // Written next to the target and renamed only when whole: a killed app leaves no truncated file.
        val out = File("$outPath.part")
        out.delete()

        val mono = ChannelMixingAudioProcessor().apply {
            // Equal-weight downmix to mono for any channel count (Media3 only ships 1->1 and 2->1 defaults).
            for (inputChannels in 1..8) {
                putChannelMixingMatrix(ChannelMixingMatrix(inputChannels, 1, FloatArray(inputChannels) { 1f / inputChannels }))
            }
        }
        val resample = SonicAudioProcessor().apply { setOutputSampleRateHz(SAMPLE_RATE) }
        val item = EditedMediaItem.Builder(MediaItem.fromUri(uri))
            .setRemoveVideo(true)
            .setEffects(Effects(listOf<AudioProcessor>(resample, mono), emptyList()))
            .build()

        val handler = Handler(Looper.getMainLooper())
        val holder = ProgressHolder()
        var finished = false
        lateinit var transformer: Transformer
        val poll = object : Runnable {
            override fun run() {
                if (finished) return
                if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                    onProgress(holder.progress / 100.0)
                }
                handler.postDelayed(this, 250)
            }
        }
        fun finish() { finished = true; handler.removeCallbacks(poll); tasks.remove(taskId) }

        transformer = Transformer.Builder(context)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(
                DefaultEncoderFactory.Builder(context)
                    .setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(BITRATE).build())
                    .build(),
            )
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    finish()
                    onProgress(1.0)
                    if (!out.renameTo(final)) {
                        out.delete()
                        if (cont.isActive) {
                            cont.resumeWithException(FlutterError("AUDIO_EXTRACT_FAILED", "Couldn't save the audio.", null))
                        }
                    } else if (cont.isActive) {
                        cont.resume(final.absolutePath)
                    }
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    finish()
                    out.delete()
                    if (cont.isActive) {
                        cont.resumeWithException(
                            FlutterError("AUDIO_EXTRACT_FAILED", "Couldn't read the audio from this video.", exportException.errorCodeName),
                        )
                    }
                }
            })
            .build()

        val cancel = {
            if (!finished) {
                finish()
                transformer.cancel()
                out.delete()
                if (cont.isActive) cont.resumeWithException(FlutterError("CANCELLED", "Cancelled.", null))
            }
        }
        tasks.put(taskId, cancel)
        cont.invokeOnCancellation { handler.post { cancel() } }
        transformer.start(item, out.absolutePath)
        handler.post(poll)
    }

    private companion object {
        const val SAMPLE_RATE = 48_000
        const val BITRATE = 96_000
    }
}
