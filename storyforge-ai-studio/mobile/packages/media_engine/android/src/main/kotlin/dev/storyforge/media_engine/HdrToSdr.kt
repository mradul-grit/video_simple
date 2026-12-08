package dev.storyforge.media_engine

import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.os.Build
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * Converts the pixel values of an HDR reference's sampled frames to standard dynamic range
 * before the Look_Measures are taken (Req 2.10), so brightness, contrast, saturation and warmth
 * of an HDR reference are comparable with the SDR footage they are matched against.
 *
 * Method (per channel, one 256-entry lookup table, applied only inside [LookMeter]; shot, face
 * and text measurement keep using the raw frame):
 *  1. `MediaMetadataRetriever` hands back 8-bit ARGB frames. For an HDR source (the same test
 *     `Probe` uses: `METADATA_KEY_COLOR_TRANSFER` is ST 2084 or HLG, API 30+) the frame is taken to
 *     carry the HDR signal curve, not a tone-mapped picture.
 *  2. Signal value -> display light with the inverse transfer: PQ (SMPTE ST 2084) gives nits;
 *     HLG gives scene light that is put through the 1.2 system gamma at a 1000 nit peak.
 *  3. Light is divided by 203 nits (BT.2408 reference white), tone-mapped with the extended
 *     Reinhard curve x(1 + x/w^2)/(1 + x) with w = 1000/203 (mastering peak 1000 nits), clipped
 *     to 1, and encoded with the sRGB curve.
 *  The BT.2020 -> BT.709 gamut change is not applied; the error is small next to the
 *  tolerances (brightness +-0.05) and it keeps the conversion to one table per transfer.
 *
 * The preview/export path uses `Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL`; this
 * table is the sampling-decoder counterpart (design: error table row 2.10), because the
 * retriever offers no tone-mapping switch.
 */
internal object HdrToSdr {
    /** Reference white and mastering peak, in nits. */
    private const val REFERENCE_WHITE = 203.0
    private const val PEAK = 1000.0

    private const val M1 = 2610.0 / 16384.0
    private const val M2 = 2523.0 / 4096.0 * 128.0
    private const val C1 = 3424.0 / 4096.0
    private const val C2 = 2413.0 / 4096.0 * 32.0
    private const val C3 = 2392.0 / 4096.0 * 32.0

    private const val HLG_A = 0.17883277
    private const val HLG_B = 0.28466892
    private const val HLG_C = 0.55991073

    /** The lookup table for a `MediaFormat.COLOR_TRANSFER_*` value, or null when it is not HDR. */
    fun lutFor(transfer: Int?): IntArray? = when (transfer) {
        MediaFormat.COLOR_TRANSFER_ST2084 -> build { pqNits(it) }
        MediaFormat.COLOR_TRANSFER_HLG -> build { hlgNits(it) }
        else -> null
    }

    /** The HDR transfer of the source, or null for SDR (or when the platform cannot say). */
    fun hdrTransferOf(mmr: MediaMetadataRetriever): Int? {
        if (Build.VERSION.SDK_INT < 30) return null
        val t = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_COLOR_TRANSFER)?.toIntOrNull()
        return if (t == MediaFormat.COLOR_TRANSFER_ST2084 || t == MediaFormat.COLOR_TRANSFER_HLG) t else null
    }

    private fun build(nitsOf: (Double) -> Double): IntArray = IntArray(256) { v ->
        val x = nitsOf(v / 255.0) / REFERENCE_WHITE
        val w = PEAK / REFERENCE_WHITE
        val mapped = min(1.0, x * (1.0 + x / (w * w)) / (1.0 + x))
        (srgbEncode(mapped) * 255.0 + 0.5).toInt().coerceIn(0, 255)
    }

    internal fun pqNits(e: Double): Double {
        val p = e.coerceIn(0.0, 1.0).pow(1.0 / M2)
        return 10000.0 * (max(p - C1, 0.0) / (C2 - C3 * p)).pow(1.0 / M1)
    }

    internal fun hlgNits(e: Double): Double {
        val s = if (e <= 0.5) e * e / 3.0 else (kotlin.math.exp((e - HLG_C) / HLG_A) + HLG_B) / 12.0
        return PEAK * s.coerceIn(0.0, 1.0).pow(1.2)
    }

    private fun srgbEncode(l: Double): Double =
        if (l <= 0.0031308) 12.92 * l else 1.055 * l.pow(1.0 / 2.4) - 0.055
}
