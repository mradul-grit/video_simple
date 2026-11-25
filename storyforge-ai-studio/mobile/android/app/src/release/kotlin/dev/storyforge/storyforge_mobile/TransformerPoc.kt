package dev.storyforge.storyforge_mobile

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine

/** Release builds do not include the Media3 Transformer proof of concept. */
object TransformerPoc {
    @Suppress("UNUSED_PARAMETER")
    fun register(engine: FlutterEngine, context: Context) = Unit
}
