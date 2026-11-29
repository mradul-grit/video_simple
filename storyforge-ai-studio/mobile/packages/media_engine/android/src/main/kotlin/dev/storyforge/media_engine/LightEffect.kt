package dev.storyforge.media_engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import kotlin.math.pow

/** Brightness and colour cast of a clip, measured on the phone from its thumbnail (0..1). */
internal data class ClipStats(val luma: Double, val r: Double, val g: Double, val b: Double)

/**
 * Virtual lighting for a sit-down speaker, in one shader pass after framing (output coordinates).
 *
 * - auto: exposure lift and white balance from the clip's stats (every preset starts from this)
 * - ring: soft radial glow centred on the face area, like a ring light in front of the speaker
 * - soft_left / soft_right: directional key light from one side
 *
 * All lifts use a highlight-protecting curve, c + (1 - c) * amount, so skin and windows never clip.
 */
@UnstableApi
internal class LightEffect(
    private val preset: String,
    private val strength: Float,
    private val stats: ClipStats?,
    private val faceX: Float,
    private val faceY: Float,
) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        LightShaderProgram(useHdr, preset, strength, stats, faceX, faceY)
}

@UnstableApi
private class LightShaderProgram(
    useHdr: Boolean,
    preset: String,
    strength: Float,
    stats: ClipStats?,
    private val faceX: Float,
    private val faceY: Float,
) : BaseGlShaderProgram(useHdr, 1) {
    private val program: GlProgram
    private var aspect = 9f / 16f
    private val mode = when (preset) {
        "ring" -> 1
        "soft_left" -> 2
        "soft_right" -> 3
        else -> 0
    }
    private val k = strength.coerceIn(0f, 1f)

    // Auto exposure: aim the mean at 0.45, never more than about +0.9 / -0.3 stops.
    private val exposure: Float = stats?.let { (0.45 / it.luma.coerceIn(0.05, 0.95)).coerceIn(0.8, 1.9).pow(k.toDouble()).toFloat() } ?: 1f

    // Grey-world white balance, half strength, limited to +-12 % per channel.
    private val balance: FloatArray = stats?.let {
        val mean = (it.r + it.g + it.b) / 3
        fun ch(v: Double) = (1 + ((mean / v.coerceAtLeast(0.02)) - 1) * 0.5 * k).coerceIn(0.88, 1.12).toFloat()
        floatArrayOf(ch(it.r), ch(it.g), ch(it.b))
    } ?: floatArrayOf(1f, 1f, 1f)

    init {
        try {
            program = GlProgram(VERTEX, FRAGMENT)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
    }

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        aspect = inputWidth.toFloat() / inputHeight
        return Size(inputWidth, inputHeight)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        try {
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            program.setIntUniform("uMode", mode)
            program.setFloatUniform("uStrength", k)
            program.setFloatUniform("uExposure", exposure)
            program.setFloatsUniform("uBalance", balance)
            // Texture y runs bottom-up; face y is measured from the top.
            program.setFloatsUniform("uFace", floatArrayOf(faceX, 1f - faceY))
            program.setFloatUniform("uAspect", aspect)
            program.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e, presentationTimeUs)
        }
    }

    override fun release() {
        super.release()
        try {
            program.delete()
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
    }

    private companion object {
        const val VERTEX = """
attribute vec4 aFramePosition;
varying vec2 vTexSamplingCoord;
void main() {
  gl_Position = aFramePosition;
  vTexSamplingCoord = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
}
"""

        const val FRAGMENT = """
precision mediump float;
uniform sampler2D uTexSampler;
uniform int uMode;
uniform float uStrength;
uniform float uExposure;
uniform vec3 uBalance;
uniform vec2 uFace;
uniform float uAspect;
varying vec2 vTexSamplingCoord;

vec3 lift(vec3 c, float amount) { return c + (1.0 - c) * amount; }

void main() {
  vec4 src = texture2D(uTexSampler, vTexSamplingCoord);
  vec3 c = clamp(src.rgb * uBalance, 0.0, 1.0);
  // Exposure as a curve: brightens shadows and mids, leaves highlights alone.
  c = 1.0 - pow(1.0 - c, vec3(uExposure));

  vec2 d = (vTexSamplingCoord - uFace) * vec2(uAspect, 1.0);
  if (uMode == 1) {
    // Ring light: wide soft glow on the face, a touch of falloff towards the edges.
    float glow = exp(-dot(d, d) / (2.0 * 0.24 * 0.24));
    c = lift(c, 0.30 * uStrength * glow);
    float edge = smoothstep(0.55, 1.05, length(d));
    c *= 1.0 - 0.12 * uStrength * edge;
  } else if (uMode == 2 || uMode == 3) {
    // Soft key light from one side, strongest at face height.
    float side = uMode == 2 ? 1.0 - vTexSamplingCoord.x : vTexSamplingCoord.x;
    float key = pow(clamp(side, 0.0, 1.0), 1.6) * exp(-(d.y * d.y) / (2.0 * 0.32 * 0.32));
    c = lift(c, 0.32 * uStrength * key);
    c *= 1.0 - 0.10 * uStrength * (1.0 - side);
  }
  gl_FragColor = vec4(clamp(c, 0.0, 1.0), src.a);
}
"""
    }
}
