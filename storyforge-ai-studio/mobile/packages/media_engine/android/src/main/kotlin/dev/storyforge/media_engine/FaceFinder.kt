package dev.storyforge.media_engine

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetector
import com.google.mlkit.vision.face.FaceDetectorOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Where the speaker's face is in a clip, on the phone (ML Kit, bundled model, no network).
 * Samples frames across the clip and returns the median centre and size of the largest face,
 * as fractions of the displayed frame. A sit-down speaker barely moves, so one position per
 * clip is enough for framing, zoom and light.
 */
internal object FaceFinder {
    private const val LONG_SIDE = 640

    suspend fun run(context: Context, uri: Uri, samples: Int): FaceInfo = withContext(Dispatchers.IO) {
        val mmr = MediaMetadataRetriever()
        val detector = newDetector()
        try {
            try {
                mmr.setDataSource(context, uri)
            } catch (e: Exception) {
                throw FlutterError("FACE_UNREADABLE", "This video can't be read.", e.message)
            }
            val durationUs = (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) * 1000
            val found = mutableListOf<FloatArray>()
            val n = samples.coerceIn(1, 20)
            for (i in 0 until n) {
                val t = durationUs * (2 * i + 1) / (2L * n)
                val bmp = frame(mmr, t) ?: continue
                try {
                    val faces = Tasks.await(detector.process(InputImage.fromBitmap(bmp, 0)))
                    val face = faces.maxByOrNull { it.boundingBox.width() * it.boundingBox.height() } ?: continue
                    val b = face.boundingBox
                    found += floatArrayOf(
                        b.exactCenterX() / bmp.width,
                        b.exactCenterY() / bmp.height,
                        b.width().toFloat() / bmp.width,
                        b.height().toFloat() / bmp.height,
                    )
                } finally {
                    bmp.recycle()
                }
            }
            if (found.isEmpty()) {
                FaceInfo(found = false, x = 0.5, y = 0.4, w = 0.0, h = 0.0, samples = n.toLong(), hits = 0)
            } else {
                fun median(k: Int) = found.map { it[k] }.sorted()[found.size / 2].toDouble().coerceIn(0.0, 1.0)
                FaceInfo(
                    found = true,
                    x = median(0),
                    y = median(1),
                    w = median(2),
                    h = median(3),
                    samples = n.toLong(),
                    hits = found.size.toLong(),
                )
            }
        } finally {
            detector.close()
            mmr.release()
        }
    }

    /** The bundled ML Kit face detector (fast mode), shared with the reference face measurer. */
    fun newDetector(): FaceDetector = FaceDetection.getClient(
        FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
            .setMinFaceSize(0.08f)
            .build(),
    )

    /** A display-oriented frame, long side [LONG_SIDE] px. */
    private fun frame(mmr: MediaMetadataRetriever, timeUs: Long): Bitmap? = try {
        if (Build.VERSION.SDK_INT >= 27) {
            mmr.getScaledFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, LONG_SIDE, LONG_SIDE)
        } else {
            mmr.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
        }
    } catch (e: Exception) {
        null
    }
}
