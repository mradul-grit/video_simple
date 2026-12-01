package dev.storyforge.media_engine

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.media3.common.util.Size
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.CompositionPlayer
import io.flutter.view.TextureRegistry

/** Live preview: a CompositionPlayer drawing into a Flutter texture. Main thread only. */
@UnstableApi
internal class PreviewController(
    private val context: Context,
    private val textures: TextureRegistry,
    private val onState: (positionMs: Long, durationMs: Long, playing: Boolean, ended: Boolean) -> Unit,
    private val onError: (String) -> Unit,
) {
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var player: CompositionPlayer? = null
    private var size = Size(540, 960)
    private var durationMs = 0L
    private val handler = Handler(Looper.getMainLooper())

    private val ticker = object : Runnable {
        override fun run() {
            emit()
            if (player?.isPlaying == true) handler.postDelayed(this, TICK_MS)
        }
    }

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            emit()
            if (isPlaying) { handler.removeCallbacks(ticker); handler.post(ticker) }
        }

        override fun onPlaybackStateChanged(playbackState: Int) = emit()
        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) = emit()

        override fun onPlayerError(error: PlaybackException) {
            onError("Preview failed: ${error.errorCodeName} ${error.message ?: ""}".trim())
        }
    }

    /** Creates the player and texture. Returns the texture id. */
    fun create(width: Int, height: Int): Long {
        dispose()
        size = Size(width, height)
        val p = textures.createSurfaceProducer()
        p.setSize(width, height)
        p.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            // The surface is recreated when the app returns from the background.
            override fun onSurfaceAvailable() = attach()

            // Android trims the surface when the app is in the background and memory is short:
            // stop drawing into it, or the player keeps a dead surface (black preview on return).
            override fun onSurfaceCleanup() {
                player?.clearVideoSurface()
            }
        })
        producer = p
        player = CompositionPlayer.Builder(context).build().also { it.addListener(listener) }
        attach()
        return p.id()
    }

    fun setPlan(plan: Plan, keepPosition: Boolean) {
        val p = player ?: throw FlutterError("PREVIEW_NOT_CREATED", "The preview was not created.", null)
        val composition = try {
            PlanComposition.build(context, plan)
        } catch (e: Exception) {
            throw FlutterError("PLAN_UNSUPPORTED", "This edit can't be previewed.", describe(e))
        }
        val wasPlaying = p.playWhenReady
        val position = if (keepPosition) p.currentPosition.coerceIn(0, (plan.durationMs - 1).coerceAtLeast(0)) else 0L
        durationMs = plan.durationMs
        p.setComposition(composition, position)
        p.prepare()
        p.playWhenReady = wasPlaying
        emit()
    }

    fun play() {
        val p = player ?: return
        if (p.playbackState == Player.STATE_ENDED) p.seekTo(0)
        p.playWhenReady = true
    }

    fun pause() {
        player?.playWhenReady = false
    }

    fun seekTo(ms: Long) {
        player?.seekTo(ms.coerceIn(0, durationMs))
        emit()
    }

    fun dispose() {
        handler.removeCallbacks(ticker)
        player?.run { removeListener(listener); release() }
        player = null
        producer?.release()
        producer = null
    }

    private fun attach() {
        val surface = producer?.surface ?: return
        player?.setVideoSurface(surface, size)
    }

    private fun emit() {
        val p = player ?: return
        onState(p.currentPosition.coerceAtLeast(0), durationMs, p.isPlaying, p.playbackState == Player.STATE_ENDED)
    }

    private fun describe(e: Exception): String =
        e.toString() + " @ " + e.stackTrace.take(4).joinToString(" < ") { "${it.fileName}:${it.lineNumber}" }

    private companion object {
        const val TICK_MS = 100L
    }
}
