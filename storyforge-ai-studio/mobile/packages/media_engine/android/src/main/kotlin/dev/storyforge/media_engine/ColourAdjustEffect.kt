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

/**
 * Warmth, contrast and saturation change of a matched reference style, in one shader pass after
 * the light (output coordinates). Zero values leave every pixel as it was. It is added to the
 * plan only when the plan has a `colour_adjust`, so plans without one render as before.
 *
 * - warmth w: red +w, blue -w (a fraction of full scale)
 * - contrast k: distance from mid grey times (1 + k)
 * - saturation k: distance from the pixel's own grey times (1 + k)
 */
@UnstableApi
internal class ColourAdjustEffect(private val adjust: ColourAdjust) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        ColourAdjustShaderProgram(useHdr, adjust)
}

@UnstableApi
private class ColourAdjustShaderProgram(useHdr: Boolean, private val adjust: ColourAdjust) :
    BaseGlShaderProgram(useHdr, 1) {
    private val program: GlProgram

    init {
        try {
            program = GlProgram(VERTEX, FRAGMENT)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
    }

    override fun configure(inputWidth: Int, inputHeight: Int): Size = Size(inputWidth, inputHeight)

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        try {
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            program.setFloatUniform("uWarmth", adjust.warmth.toFloat())
            program.setFloatUniform("uContrast", adjust.contrast.toFloat())
            program.setFloatUniform("uSaturation", adjust.saturation.toFloat())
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
uniform float uWarmth;
uniform float uContrast;
uniform float uSaturation;
varying vec2 vTexSamplingCoord;

void main() {
  vec4 src = texture2D(uTexSampler, vTexSamplingCoord);
  vec3 c = src.rgb + vec3(uWarmth, 0.0, -uWarmth);
  c = (c - 0.5) * (1.0 + uContrast) + 0.5;
  float grey = dot(c, vec3(0.2126, 0.7152, 0.0722));
  c = grey + (c - grey) * (1.0 + uSaturation);
  gl_FragColor = vec4(clamp(c, 0.0, 1.0), src.a);
}
"""
    }
}
