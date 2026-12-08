package dev.storyforge.media_engine

import android.app.ActivityManager
import android.content.Context
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer

/** What this phone can do, for choosing how to enhance and how big to export. */
internal object DeviceInfo {
    fun profile(context: Context): DeviceProfile {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val (w4k, h4k) = 2160 to 3840
        val (w2k, h2k) = 1440 to 2560
        return DeviceProfile(
            ramMb = mem.totalMem / (1024 * 1024),
            lowRam = am.isLowRamDevice,
            sdk = Build.VERSION.SDK_INT.toLong(),
            model = "${Build.MANUFACTURER} ${Build.MODEL}".take(60),
            encodes2k = encodes(w2k, h2k),
            encodes4k = encodes(w4k, h4k),
            network = network(context),
        )
    }

    /** True when a hardware H.264 encoder accepts [w]x[h] (either orientation) at 30 fps. */
    private fun encodes(w: Int, h: Int): Boolean = try {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { info ->
            info.isEncoder &&
                (Build.VERSION.SDK_INT < 29 || info.isHardwareAccelerated) &&
                info.supportedTypes.any { it.equals("video/avc", ignoreCase = true) } &&
                info.getCapabilitiesForType("video/avc").videoCapabilities.let { v ->
                    (v.isSizeSupported(w, h) && v.areSizeAndRateSupported(w, h, 30.0)) ||
                        (v.isSizeSupported(h, w) && v.areSizeAndRateSupported(h, w, 30.0))
                }
        }
    } catch (e: Exception) {
        false
    }

    /**
     * The phone's heat level (`PowerManager.getCurrentThermalStatus()`, 0 = none ... 3 = severe,
     * 6 = shutdown). Below Android 10 the phone does not say, so this reports 0 (no check).
     */
    fun thermalStatus(context: Context): Int {
        if (Build.VERSION.SDK_INT < 29) return 0
        return try {
            (context.getSystemService(Context.POWER_SERVICE) as PowerManager).currentThermalStatus
        } catch (e: Exception) {
            0
        }
    }

    /** Battery charge in percent (-1 when unknown) and whether the phone is charging. */
    fun batteryState(context: Context): BatteryState {
        val bm = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val percent = try {
            bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        } catch (e: Exception) {
            -1
        }
        return BatteryState(percent = (if (percent in 0..100) percent else -1).toLong(), charging = bm.isCharging)
    }

    /** "wifi" (unmetered), "cellular" (metered) or "none". */
    private fun network(context: Context): String {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return "none"
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return "none"
        return if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)) "wifi" else "cellular"
    }
}

/**
 * Copies the video track of [uri] between [startMs] and [endMs] into an MP4 at [outPath], without
 * re-encoding (no quality loss, a few seconds even for long clips). The cut starts on the key
 * frame at or before [startMs]; the result says where it really starts. No sound is copied.
 */
internal object VideoCut {
    suspend fun run(context: Context, uri: android.net.Uri, startMs: Long, endMs: Long, outPath: String): VideoCutResult =
        withContext(Dispatchers.IO) {
            val out = File(outPath)
            out.parentFile?.mkdirs()
            val tmp = File("$outPath.part")
            tmp.delete()
            val ex = MediaExtractor()
            var muxer: MediaMuxer? = null
            try {
                ex.setDataSource(context, uri, null)
                val track = (0 until ex.trackCount).firstOrNull {
                    ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
                } ?: throw FlutterError("CUT_NO_VIDEO", "This clip has no picture to enhance.", null)
                val format = ex.getTrackFormat(track)
                ex.selectTrack(track)
                ex.seekTo(startMs * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                val m = MediaMuxer(tmp.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                muxer = m
                if (format.containsKey(MediaFormat.KEY_ROTATION)) m.setOrientationHint(format.getInteger(MediaFormat.KEY_ROTATION))
                val outTrack = m.addTrack(format)
                m.start()
                val cap = if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 4 shl 20
                val buf = ByteBuffer.allocate(maxOf(cap, 1 shl 20))
                val info = android.media.MediaCodec.BufferInfo()
                var first = -1L
                var last = 0L
                var frames = 0L
                while (true) {
                    val size = ex.readSampleData(buf, 0)
                    if (size < 0) break
                    val t = ex.sampleTime
                    if (t > endMs * 1000) break
                    if (first < 0) first = t
                    info.set(0, size, maxOf(0L, t - first), if (ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) android.media.MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    m.writeSampleData(outTrack, buf, info)
                    last = t
                    frames++
                    ex.advance()
                }
                if (frames == 0L) throw FlutterError("CUT_EMPTY", "Nothing to enhance in this part of the clip.", null)
                m.stop()
                m.release()
                muxer = null
                if (!tmp.renameTo(out)) throw FlutterError("CUT_FAILED", "Couldn't save the clip copy.", null)
                VideoCutResult(
                    path = out.absolutePath,
                    startMs = first / 1000,
                    startUs = first,
                    durationMs = (last - first) / 1000,
                    frames = frames,
                    bytes = out.length(),
                )
            } catch (e: FlutterError) {
                tmp.delete()
                throw e
            } catch (e: Exception) {
                tmp.delete()
                throw FlutterError("CUT_FAILED", "Couldn't read this clip to enhance it.", e.message)
            } finally {
                runCatching { muxer?.release() }
                ex.release()
            }
        }
}
