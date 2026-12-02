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
 * On-phone video enhancement, live in the preview and identical in the export.
 *
 * Chosen by benchmark against QuickSRNet (on-device AI) and Real-ESRGAN (cloud) on real phone
 * footage (docs/ENHANCEMENT.md): on low-quality clips this pipeline looked sharper and cleaner
 * than QuickSRNet after denoising, at a tiny fraction of the cost, on every GPU.
 *
 * [EnhanceEffect] runs at the clip's own size, before framing:
 *  1. noise: 5x5 cross-bilateral (edge-preserving) blended with the previous frame where the
 *     picture did not move (motion-gated recursive average: steady, no ghosting on motion);
 *  2. detail: an unsharp mask of the cleaned frame, gated so flat areas (skin, walls) stay clean.
 * [SharpenEffect] runs at the output size, after scaling: AMD FidelityFX RCAS (MIT licence),
 * contrast-adaptive sharpening that never overshoots the local min/max (no halos).
 */
internal data class EnhanceLevel(
    val sigmaR: Float,
    val temporal: Float,
    val detail: Float,
    val sharpen: Float,
) {
    companion object {
        /** Tuned in tools/enhance_bench (natural2 / strong2). */
        fun of(name: String): EnhanceLevel? = when (name) {
            "natural" -> EnhanceLevel(sigmaR = 0.03f, temporal = 0.5f, detail = 0.35f, sharpen = 0.8f)
            "strong" -> EnhanceLevel(sigmaR = 0.045f, temporal = 0.6f, detail = 0.6f, sharpen = 1.0f)
            else -> null
        }
    }
}

@UnstableApi
internal class EnhanceEffect(private val level: EnhanceLevel) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        EnhanceShaderProgram(useHdr, level)
}

@UnstableApi
internal class SharpenEffect(private val amount: Float) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        SharpenShaderProgram(useHdr, amount)
}

@UnstableApi
private class EnhanceShaderProgram(useHdr: Boolean, private val level: EnhanceLevel) : BaseGlShaderProgram(useHdr, 1) {
    private val denoise: GlProgram
    private val detail: GlProgram
    private var width = 0
    private var height = 0
    /** Two history buffers: one holds the previous cleaned frame, the other receives this one. */
    private val tex = IntArray(2) { C_UNSET }
    private val fbo = IntArray(2) { C_UNSET }
    private var current = 0
    private var hasPrev = false
    private var lastPtsUs = Long.MIN_VALUE

    init {
        try {
            denoise = GlProgram(VERTEX, DENOISE)
            detail = GlProgram(VERTEX, DETAIL)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        for (p in listOf(denoise, detail)) {
            p.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
    }

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        if (inputWidth != width || inputHeight != height) {
            freeBuffers()
            width = inputWidth
            height = inputHeight
            try {
                for (i in 0..1) {
                    tex[i] = GlUtil.createTexture(width, height, false)
                    fbo[i] = GlUtil.createFboForTexture(tex[i])
                }
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e)
            }
            hasPrev = false
        }
        return Size(inputWidth, inputHeight)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        // A seek or a jump: the previous frame belongs to another moment, start fresh.
        if (lastPtsUs == Long.MIN_VALUE || presentationTimeUs < lastPtsUs || presentationTimeUs - lastPtsUs > MAX_GAP_US) {
            hasPrev = false
        }
        lastPtsUs = presentationTimeUs
        try {
            // The base class has bound its output framebuffer; remember it for the second pass.
            val bound = IntArray(1)
            GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, bound, 0)
            val viewport = IntArray(4)
            GLES20.glGetIntegerv(GLES20.GL_VIEWPORT, viewport, 0)

            val prev = 1 - current
            GlUtil.focusFramebufferUsingCurrentContext(fbo[current], width, height)
            denoise.use()
            denoise.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            denoise.setSamplerTexIdUniform("uPrev", if (hasPrev) tex[prev] else inputTexId, 1)
            denoise.setFloatsUniform("uTexel", floatArrayOf(1f / width, 1f / height))
            denoise.setFloatUniform("uSigmaR", level.sigmaR)
            denoise.setFloatUniform("uTemporal", if (hasPrev) level.temporal else 0f)
            denoise.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, bound[0])
            GLES20.glViewport(viewport[0], viewport[1], viewport[2], viewport[3])
            detail.use()
            detail.setSamplerTexIdUniform("uTexSampler", tex[current], 0)
            detail.setFloatsUniform("uTexel", floatArrayOf(1f / width, 1f / height))
            detail.setFloatUniform("uDetail", level.detail)
            detail.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

            hasPrev = true
            current = prev
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e, presentationTimeUs)
        }
    }

    override fun flush() {
        hasPrev = false
        lastPtsUs = Long.MIN_VALUE
        super.flush()
    }

    override fun release() {
        super.release()
        try {
            denoise.delete()
            detail.delete()
            freeBuffers()
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
    }

    private fun freeBuffers() {
        for (i in 0..1) {
            if (fbo[i] != C_UNSET) GlUtil.deleteFbo(fbo[i])
            if (tex[i] != C_UNSET) GlUtil.deleteTexture(tex[i])
            fbo[i] = C_UNSET
            tex[i] = C_UNSET
        }
    }

    private companion object {
        const val C_UNSET = -1
        const val MAX_GAP_US = 250_000L

        const val DENOISE = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
uniform sampler2D uPrev;
uniform vec2 uTexel;
uniform float uSigmaR;
uniform float uTemporal;
varying vec2 vTexSamplingCoord;

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void main() {
  vec2 uv = vTexSamplingCoord;
  vec4 src = texture2D(uTexSampler, uv);
  float y0 = luma(src.rgb);
  float inv = 1.0 / (2.0 * uSigmaR * uSigmaR);
  vec3 acc = vec3(0.0);
  float wsum = 0.0;
  vec3 mean = vec3(0.0);
  for (int dy = -2; dy <= 2; dy++) {
    for (int dx = -2; dx <= 2; dx++) {
      vec2 o = vec2(float(dx), float(dy));
      vec3 n = texture2D(uTexSampler, uv + o * uTexel).rgb;
      float d = luma(n) - y0;
      float w = exp(-dot(o, o) / 4.5 - d * d * inv);
      acc += n * w;
      wsum += w;
      if (abs(o.x) < 1.5 && abs(o.y) < 1.5) mean += n;
    }
  }
  vec3 cur = acc / wsum;
  if (uTemporal > 0.0) {
    // Motion test on 3x3 means, so grain alone does not count as movement.
    vec3 pm = vec3(0.0);
    for (int dy = -1; dy <= 1; dy++) {
      for (int dx = -1; dx <= 1; dx++) {
        pm += texture2D(uPrev, uv + vec2(float(dx), float(dy)) * uTexel).rgb;
      }
    }
    float m = abs(luma(mean) - luma(pm)) / 9.0;
    float a = uTemporal * clamp(1.0 - m / 0.06, 0.0, 1.0);
    cur = mix(cur, texture2D(uPrev, uv).rgb, a);
  }
  gl_FragColor = vec4(cur, src.a);
}
"""

        const val DETAIL = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
uniform vec2 uTexel;
uniform float uDetail;
varying vec2 vTexSamplingCoord;

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void main() {
  vec2 uv = vTexSamplingCoord;
  vec4 c = texture2D(uTexSampler, uv);
  // 5x5 Gaussian, sigma 1.2.
  vec3 blur = vec3(0.0);
  float wsum = 0.0;
  for (int dy = -2; dy <= 2; dy++) {
    for (int dx = -2; dx <= 2; dx++) {
      vec2 o = vec2(float(dx), float(dy));
      float w = exp(-dot(o, o) / 2.88);
      blur += texture2D(uTexSampler, uv + o * uTexel).rgb * w;
      wsum += w;
    }
  }
  vec3 hp = c.rgb - blur / wsum;
  // Only real edges and texture get the boost; noise-level wiggles and flat areas do not.
  float g = clamp((abs(luma(hp)) - 0.004) / 0.02, 0.0, 1.0);
  gl_FragColor = vec4(clamp(c.rgb + uDetail * hp * g, 0.0, 1.0), c.a);
}
"""
    }
}

@UnstableApi
private class SharpenShaderProgram(useHdr: Boolean, private val amount: Float) : BaseGlShaderProgram(useHdr, 1) {
    private val program: GlProgram
    private var texel = floatArrayOf(0f, 0f)

    init {
        try {
            program = GlProgram(VERTEX, RCAS)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
    }

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        texel = floatArrayOf(1f / inputWidth, 1f / inputHeight)
        return Size(inputWidth, inputHeight)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        try {
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            program.setFloatsUniform("uTexel", texel)
            program.setFloatUniform("uSharp", amount)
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
        // Port of AMD FidelityFX RCAS (MIT licence, Copyright (c) 2021 Advanced Micro Devices, Inc.).
        const val RCAS = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
uniform vec2 uTexel;
uniform float uSharp;
varying vec2 vTexSamplingCoord;

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void main() {
  vec2 uv = vTexSamplingCoord;
  vec4 src = texture2D(uTexSampler, uv);
  vec3 e = src.rgb;
  vec3 b = texture2D(uTexSampler, uv + vec2(0.0, -uTexel.y)).rgb;
  vec3 h = texture2D(uTexSampler, uv + vec2(0.0, uTexel.y)).rgb;
  vec3 d = texture2D(uTexSampler, uv + vec2(-uTexel.x, 0.0)).rgb;
  vec3 f = texture2D(uTexSampler, uv + vec2(uTexel.x, 0.0)).rgb;
  vec3 mn = min(min(b, h), min(d, f));
  vec3 mx = max(max(b, h), max(d, f));
  vec3 hitMin = mn / (4.0 * mx + 1e-5);
  vec3 hitMax = (1.0 - mx) / (4.0 * mn - 4.0 - 1e-5);
  vec3 lobeRgb = max(-hitMin, hitMax);
  float lobe = max(-0.1875, min(max(lobeRgb.r, max(lobeRgb.g, lobeRgb.b)), 0.0)) * uSharp;
  // Noise detection: soften the lobe where the centre is an isolated outlier.
  float lb = luma(b), lh = luma(h), ld = luma(d), lf = luma(f), le = luma(e);
  float nz = abs(0.25 * (lb + lh + ld + lf) - le);
  float rng = max(max(max(lb, lh), max(ld, lf)), le) - min(min(min(lb, lh), min(ld, lf)), le);
  nz = clamp(nz / (rng + 1e-5), 0.0, 1.0);
  lobe *= 1.0 - 0.5 * nz;
  vec3 c = (lobe * (b + h + d + f) + e) / (4.0 * lobe + 1.0);
  gl_FragColor = vec4(clamp(c, 0.0, 1.0), src.a);
}
"""
    }
}

private const val VERTEX = """
attribute vec4 aFramePosition;
varying vec2 vTexSamplingCoord;
void main() {
  gl_Position = aFramePosition;
  vTexSamplingCoord = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
}
"""

