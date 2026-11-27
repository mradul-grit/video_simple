package dev.storyforge.media_engine

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** Flutter entry point. All media work lives in [Probe], [AudioExtractor] and [Thumbnails]. */
class MediaEnginePlugin : FlutterPlugin, MediaEngineHostApi {
    private lateinit var context: Context
    private lateinit var flutterApi: MediaEngineFlutterApi
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val tasks = TaskRegistry()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        flutterApi = MediaEngineFlutterApi(binding.binaryMessenger)
        MediaEngineHostApi.setUp(binding.binaryMessenger, this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        MediaEngineHostApi.setUp(binding.binaryMessenger, null)
        tasks.cancelAll()
        scope.cancel()
    }

    override suspend fun probe(uri: String): ClipInfo = Probe.run(context, Uris.parse(uri), uri)

    override fun takePersistablePermission(uri: String): Boolean = Uris.persist(context, uri)

    override suspend fun extractAudio(uri: String, outPath: String, taskId: String): String =
        AudioExtractor(context).run(Uris.parse(uri), outPath, taskId, tasks) { p -> progress(taskId, p) }

    override suspend fun thumbnails(uri: String, count: Long, maxSize: Long, outDir: String): List<String> =
        Thumbnails.run(context, Uris.parse(uri), count.toInt(), maxSize.toInt(), outDir)

    override fun cancel(taskId: String) = tasks.cancel(taskId)

    private fun progress(taskId: String, value: Double) {
        scope.launch { runCatching { flutterApi.onProgress(taskId, value) } }
    }
}

/** Running cancellable tasks by id. Main thread only. */
internal class TaskRegistry {
    private val cancels = mutableMapOf<String, () -> Unit>()

    fun put(id: String, cancel: () -> Unit) { cancels[id] = cancel }
    fun remove(id: String) { cancels.remove(id) }
    fun cancel(id: String) { cancels.remove(id)?.invoke() }
    fun cancelAll() { cancels.values.toList().forEach { it() }; cancels.clear() }
}
