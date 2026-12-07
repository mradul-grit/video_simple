package dev.storyforge.media_engine

import android.graphics.Bitmap
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetector
import kotlin.math.ceil
import kotlin.math.max

/** The largest face in one sampled frame, as fractions of the frame (centre and height). */
internal class FaceObservation(val timeS: Double, val x: Double, val y: Double, val h: Double)

internal class FaceResult(
    val found: Boolean,
    /** Share of shot-to-shot boundaries between two speaker shots that are punch-ins; null when no speaker shot pair exists. */
    val punchInRate: Double?,
    /** Median larger/smaller face height over the punch-ins; null when there are none. */
    val punchInStrength: Double?,
    val faceX: Double?,
    val faceY: Double?,
)

/**
 * Measures the speaker's face on the shared frame pass ([FrameConsumer]); no second decode.
 *
 * Cost bound: ML Kit runs on at most [MAX_DETECTIONS] frames (every [MIN_STRIDE]th sample, or
 * sparser for long videos), at the 320 px sample size. Only numbers are kept (never the bitmap or
 * any picture). Call [close] when the pass is over.
 */
internal class FaceMeter(totalSamples: Int) : FrameConsumer {
    private val stride = strideFor(totalSamples)
    private val seen = ArrayList<FaceObservation>()
    private var index = 0
    private var detector: FaceDetector? = null

    val observations: List<FaceObservation> get() = seen

    override fun onFrame(timeS: Double, frame: Bitmap) {
        val i = index++
        if (i % stride != 0) return
        val d = detector ?: FaceFinder.newDetector().also { detector = it }
        try {
            val faces = Tasks.await(d.process(InputImage.fromBitmap(frame, 0)))
            val box = faces.maxByOrNull { it.boundingBox.width() * it.boundingBox.height() }?.boundingBox ?: return
            seen += FaceObservation(
                timeS,
                (box.exactCenterX() / frame.width).toDouble().coerceIn(0.0, 1.0),
                (box.exactCenterY() / frame.height).toDouble().coerceIn(0.0, 1.0),
                (box.height().toDouble() / frame.height).coerceIn(0.0, 1.0),
            )
        } catch (e: Exception) {
            // One frame the detector cannot read is simply skipped.
        }
    }

    fun close() {
        detector?.close()
        detector = null
    }

    fun result(boundaries: List<ShotBoundary>): FaceResult = analyze(seen, boundaries.map { it.timeS })

    companion object {
        /** Face detection runs on at most this many frames. */
        const val MAX_DETECTIONS = 150

        /** Detect on every second sample at the least (about every 0.4 s). */
        const val MIN_STRIDE = 2

        /** A boundary between two speaker shots is a punch-in when the face height changes by more than 5%. */
        const val PUNCH_IN_RATIO = 1.05

        fun strideFor(totalSamples: Int): Int =
            max(MIN_STRIDE, ceil(max(totalSamples, 1).toDouble() / MAX_DETECTIONS).toInt())

        /**
         * [boundaryTimesS] must be ascending. A shot's face height is the median over the
         * observations inside it; a shot without an observation is not a speaker shot.
         */
        fun analyze(obs: List<FaceObservation>, boundaryTimesS: List<Double>): FaceResult {
            if (obs.isEmpty()) return FaceResult(false, null, null, null, null)
            val faceX = median(obs.map { it.x })
            val faceY = median(obs.map { it.y })

            val perShot = HashMap<Int, MutableList<Double>>()
            for (o in obs) {
                val shot = boundaryTimesS.count { it <= o.timeS }
                perShot.getOrPut(shot) { ArrayList() } += o.h
            }
            var pairs = 0
            val ratios = ArrayList<Double>()
            for (b in boundaryTimesS.indices) {
                val before = perShot[b]?.let { median(it) } ?: continue
                val after = perShot[b + 1]?.let { median(it) } ?: continue
                if (before <= 0.0 || after <= 0.0) continue
                pairs++
                val ratio = max(before, after) / minOf(before, after)
                if (ratio > PUNCH_IN_RATIO) ratios += ratio
            }
            return FaceResult(
                found = true,
                punchInRate = if (pairs == 0) null else ratios.size.toDouble() / pairs,
                punchInStrength = if (ratios.isEmpty()) null else median(ratios),
                faceX = faceX,
                faceY = faceY,
            )
        }

        private fun median(v: List<Double>): Double {
            val s = v.sorted()
            return if (s.size % 2 == 1) s[s.size / 2] else (s[s.size / 2 - 1] + s[s.size / 2]) / 2.0
        }
    }
}
