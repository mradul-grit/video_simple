package dev.storyforge.media_engine

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.SystemClock
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.coroutineContext

/**
 * Measures a reference video on the phone. It probes the file (length and shape) and finds the
 * shots, faces, text and colour in one frame-sampling pass, then pictures and look from those numbers. Nothing about the video (name, Uri, pictures, text) is logged.
 */
internal object ReferenceAnalyzer {
    suspend fun run(
        context: Context,
        uri: Uri,
        taskId: String,
        tasks: TaskRegistry,
        onProgress: (stage: String, progress: Double) -> Unit,
    ): StyleMeasurement = coroutineScope {
        // Progress is repeated at least once a second, with the stage name.
        val pacer = ProgressPacer({ SystemClock.elapsedRealtime() }, onProgress)
        val tooWarm = AtomicBoolean(false)
        // The registry is touched on the calling (main) thread only; the work runs on IO.
        val work = async(Dispatchers.IO) { measure(context, uri, pacer::report) }
        tasks.put(taskId) { work.cancel() }
        // Every 2 s: stop at a severe heat level. Every second: repeat the last progress.
        val watchdog = launch(Dispatchers.Default) {
            var lastThermalMs = Long.MIN_VALUE / 2
            while (isActive) {
                val now = SystemClock.elapsedRealtime()
                pacer.tick()
                if (now - lastThermalMs >= ThermalPolicy.POLL_INTERVAL_MS) {
                    lastThermalMs = now
                    if (ThermalPolicy.isTooWarm(DeviceInfo.thermalStatus(context))) {
                        tooWarm.set(true)
                        work.cancel()
                        break
                    }
                }
                delay(WATCHDOG_STEP_MS)
            }
        }
        try {
            work.await()
        } catch (e: CancellationException) {
            if (tooWarm.get()) {
                throw FlutterError("REF_TOO_WARM", "The phone is too warm. Let it cool down, then try again.", null)
            }
            // A cancel() call stops only the work, not the caller: report it like the other tasks.
            if (work.isCancelled && coroutineContext[Job]?.isActive != false) {
                throw FlutterError("CANCELLED", "Cancelled.", null)
            }
            throw e
        } finally {
            watchdog.cancel()
            // The work deletes its temporary files in its own finally; wait for that so they are
            // gone before the outcome is reported (also when the caller itself was cancelled).
            withContext(NonCancellable) { work.join() }
            tasks.remove(taskId)
        }
    }

    /** How often the watchdog wakes up (it acts on 1 s and 2 s deadlines). */
    private const val WATCHDOG_STEP_MS = 250L

    private const val TAG = "ReferenceAnalyzer"

    private suspend fun measure(
        context: Context,
        uri: Uri,
        onProgress: (stage: String, progress: Double) -> Unit,
    ): StyleMeasurement {
        val temp = TempBudget.create(context, UUID.randomUUID().toString())
        try {
            return measureWith(context, uri, temp, onProgress)
        } catch (e: OutOfMemoryError) {
            throw FlutterError("REF_OUT_OF_MEMORY", "The phone ran out of memory. Close other apps and try again.", null)
        } catch (e: FlutterError) {
            throw e
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Never let the Uri or name reach a crash report through an exception message or stack.
            runCatching { Log.w(TAG, "analysis failed: ${ReferenceLog.describe(e, uri.toString())}") }
            throw FlutterError("REF_FAILED", "This video can't be analysed.", null)
        } finally {
            temp.deleteAll()
        }
    }

    /** Cancel point between stages: stops on cancel, and when temporary files pass the 50 MB cap. */
    private suspend fun checkpoint(temp: TempBudget) {
        coroutineContext.ensureActive()
        if (temp.overLimit()) {
            throw FlutterError("REF_TEMP_LIMIT", "The analysis needs more temporary space than allowed.", null)
        }
    }

    private suspend fun measureWith(
        context: Context,
        uri: Uri,
        temp: TempBudget,
        onProgress: (stage: String, progress: Double) -> Unit,
    ): StyleMeasurement {
        val mmr = MediaMetadataRetriever()
        try {
            onProgress("Opening the video", 0.0)
            try {
                mmr.setDataSource(context, uri)
            } catch (e: Exception) {
                throw FlutterError("REF_UNREADABLE", "This video can't be read.", null)
            }
            if (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) != "yes") {
                throw FlutterError("REF_NO_VIDEO_TRACK", "This file has no picture.", null)
            }
            checkpoint(temp)
            val durationMs = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            val width = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val height = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rotation = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val hasAudio = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            val turned = rotation == 90 || rotation == 270
            val shown = if (turned) height to width else width to height
            onProgress("Opening the video", 1.0)

            val durationS = durationMs / 1000.0

            // One decode pass; later measurers join the consumer list instead of decoding again.
            val shotDetector = ShotDetector()
            val faceMeter = FaceMeter(FrameSampler.sampleCount(durationS))
            val textDetector = TextRegionDetector(FrameSampler.sampleCount(durationS), FrameSampler.stepFor(durationS))
            // Look_Measures ride the same pass; an HDR source is converted to SDR first (HdrToSdr).
            val lookMeter = LookMeter(HdrToSdr.lutFor(HdrToSdr.hdrTransferOf(mmr)))
            val (sampleW, sampleH) = FrameSampler.sampleSize(shown.first, shown.second)
            val text: TextResult
            try {
                FrameSampler.run(mmr, durationS, sampleW, sampleH, listOf(shotDetector, faceMeter, textDetector, lookMeter)) {
                    onProgress("Finding the cuts, faces and text", it)
                }
                // A few targeted high-resolution frames for the subtitle colours (bounded).
                onProgress("Reading the subtitle look", 0.0)
                text = textDetector.finish(mmr, shown.first, shown.second)
                onProgress("Reading the subtitle look", 1.0)
            } finally {
                faceMeter.close()
                textDetector.close()
            }
            checkpoint(temp)
            val shots = shotDetector.result(durationS)
            val faces = faceMeter.result(shots.boundaries)
            // Speaker_Shots, pictures and look: from the numbers above, no further decoding.
            val sampleCount = FrameSampler.sampleCount(durationS)
            val shotList = PictureMeter.shots(
                shots.boundaries, shotDetector.samples.map { it.timeS }, durationS, faceMeter.observations,
                FaceMeter.strideFor(sampleCount) * FrameSampler.stepFor(durationS),
            )
            val pictures = PictureMeter.pictures(shotList, shotDetector.samples, durationS)
            val look = LookMeter.aggregate(lookMeter.samples, PictureMeter.lookIndices(shotList, lookMeter.samples.size))
            // Transitions: classified from the same samples, plus a short dense look around each
            // boundary. Skipped when there are too few boundaries to tell (Req 2.14).
            val transitions = if (shots.tooFewBoundaries) {
                emptyList()
            } else {
                TransitionDetector.run(
                    mmr, shots.boundaries, shotDetector.samples, durationS,
                    shown.first, shown.second,
                ) { onProgress("Checking the transitions", it) }
            }
            checkpoint(temp)
            // Sound: decoded to a loudness envelope on the phone, nothing written anywhere.
            val audio = if (hasAudio) {
                AudioStyleMeter.run(context, uri, shots.boundaries.map { it.timeS }) { onProgress("Listening to the sound", it) }
            } else {
                AudioStyle.NONE
            }
            checkpoint(temp)
            val notMatched = buildList {
                if (shots.hasCameraMove) add("camera_move")
                if (shots.hasSplitScreen) add("split_screen")
                addAll(TransitionDetector.notMatchedKinds(transitions))
                if (audio.hasSoundEffects) add("sound_effect")
                if (text.hasAnimatedText) add("animated_text")
                if (pictures.hasMovingFootage) add("moving_footage")
            }

            return StyleMeasurement(
                durationS = durationS,
                shapeClass = shapeClass(shown.first, shown.second),
                shotCount = shots.shotCount.toLong(),
                avgShotLengthS = shots.avgShotLengthS,
                framingClass = shots.framingClass,
                punchInRate = faces.punchInRate,
                punchInStrength = faces.punchInStrength,
                faceX = faces.faceX,
                faceY = faces.faceY,
                hasSubtitles = text.hasSubtitles,
                subtitleWordsPerChunk = text.wordsAtOnce?.toLong(),
                subtitleUppercase = text.uppercase,
                subtitleBox = text.box,
                subtitleHasOutline = text.hasOutline,
                subtitleHighlightMode = text.highlightMode,
                subtitleEffect = text.effect,
                subtitleHasGradient = text.hasGradient,
                subtitleHas3dDepth = text.has3dDepth,
                subtitleHasSpeakerName = text.hasSpeakerName,
                subtitleHasEmoji = text.hasEmoji,
                subtitleTwoLanguageLines = text.twoLanguageLines,
                subtitleFontClass = text.fontClass,
                subtitleTextColor = text.textColor?.toLong()?.and(0xFFFFFFFFL),
                subtitleHighlightColor = text.highlightColor?.toLong()?.and(0xFFFFFFFFL),
                subtitleBackColor = text.backColor?.toLong()?.and(0xFFFFFFFFL),
                subtitleCentreX = text.centreX,
                subtitleCentreY = text.centreY,
                subtitleTextHeightFrac = text.textHeightFrac,
                subtitleScript = text.script,
                hasHeadline = text.hasHeadline,
                headlineDurationS = text.headlineDurationS,
                hasKeyPointText = text.hasKeyPointText,
                pictureRatePerMin = pictures.ratePerMin,
                medianPictureOnScreenS = pictures.medianOnScreenS,
                pictureLayout = pictures.layout,
                medianKeptPauseS = audio.medianKeptPauseS,
                hasMusic = audio.hasMusic,
                musicLevelDb = audio.musicLevelDb,
                musicDuckClass = audio.duckClass,
                musicDuckDepthDb = audio.duckDepthDb,
                brightness = look?.brightness ?: 0.0,
                contrast = look?.contrast ?: 0.0,
                saturation = look?.saturation ?: 0.0,
                warmth = look?.warmth ?: 0.0,
                notMatchedKinds = notMatched,
                noFaceFound = !faces.found,
                noSpeechFound = !audio.hasSpeech,
                noAudioTrack = audio.silent,
                tooFewShotBoundaries = shots.tooFewBoundaries,
                transitions = transitions,
            )
        } finally {
            mmr.release()
        }
    }

    /** vertical (9:16 or taller), portrait (4:5 style), square, landscape, or other. */
    internal fun shapeClass(width: Int, height: Int): String {
        if (width <= 0 || height <= 0) return "other"
        val ratio = width.toDouble() / height
        return when {
            ratio in 0.50..0.60 -> "vertical"
            ratio in 0.75..0.85 -> "portrait"
            ratio in 0.95..1.05 -> "square"
            ratio in 1.60..1.90 -> "landscape"
            else -> "other"
        }
    }
}
