package dev.storyforge.media_engine

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.media3.common.util.UnstableApi
import android.app.Activity
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import io.flutter.view.TextureRegistry
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

/** Flutter entry point. Media work lives in Probe, AudioExtractor, Thumbnails, PreviewController and Exporter. */
@UnstableApi
class MediaEnginePlugin : FlutterPlugin, ActivityAware, MediaEngineHostApi {
    private lateinit var context: Context
    private lateinit var textures: TextureRegistry
    private lateinit var flutterApi: MediaEngineFlutterApi
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val tasks = TaskRegistry()
    private var preview: PreviewController? = null
    private var activity: Activity? = null

    private var activityBinding: ActivityPluginBinding? = null
    private val pendingPermissions = mutableMapOf<Int, CancellableContinuation<Boolean>>()
    private var nextPermissionCode = 7300
    private val permissionResults = PluginRegistry.RequestPermissionsResultListener { code, _, results ->
        val cont = pendingPermissions.remove(code) ?: return@RequestPermissionsResultListener false
        if (cont.isActive) cont.resume(results.isNotEmpty() && results[0] == PackageManager.PERMISSION_GRANTED)
        true
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = attach(binding)
    override fun onDetachedFromActivityForConfigChanges() = detach()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = attach(binding)
    override fun onDetachedFromActivity() = detach()

    private fun attach(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(permissionResults)
    }

    private fun detach() {
        activityBinding?.removeRequestPermissionsResultListener(permissionResults)
        activityBinding = null
        activity = null
        pendingPermissions.values.forEach { if (it.isActive) it.resume(false) }
        pendingPermissions.clear()
    }

    /**
     * True when [permission] is granted, asking the user first if needed. Without a visible
     * Activity (or after "don't ask again") it answers false without a dialog.
     */
    private suspend fun ensurePermission(permission: String): Boolean {
        if (context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return true
        val act = activity ?: return false
        return suspendCancellableCoroutine { cont ->
            val code = nextPermissionCode++
            pendingPermissions[code] = cont
            cont.invokeOnCancellation { pendingPermissions.remove(code) }
            act.requestPermissions(arrayOf(permission), code)
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        textures = binding.textureRegistry
        flutterApi = MediaEngineFlutterApi(binding.binaryMessenger)
        MediaEngineHostApi.setUp(binding.binaryMessenger, this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        MediaEngineHostApi.setUp(binding.binaryMessenger, null)
        preview?.dispose()
        preview = null
        tasks.cancelAll()
        scope.cancel()
    }

    override suspend fun probe(uri: String): ClipInfo = Probe.run(context, Uris.parse(uri), uri)

    override fun freeBytes(path: String): Long = FileCopy.freeBytes(path)

    override fun deviceProfile(): DeviceProfile = DeviceInfo.profile(context)

    override fun batteryState(): BatteryState = DeviceInfo.batteryState(context)

    override suspend fun cutVideoTrack(uri: String, startMs: Long, endMs: Long, outPath: String): VideoCutResult =
        VideoCut.run(context, Uris.parse(uri), startMs, endMs, outPath)

    override suspend fun copyToApp(uri: String, outPath: String): String =
        FileCopy.run(context, Uris.parse(uri), outPath)

    override suspend fun importPhoto(uri: String, outPath: String, maxSize: Long): ClipInfo =
        PhotoImport.run(context, Uris.parse(uri), outPath, maxSize.toInt())

    override fun takePersistablePermission(uri: String): Boolean = Uris.persist(context, uri)

    override suspend fun extractAudio(uri: String, outPath: String, taskId: String): String =
        AudioExtractor(context).run(Uris.parse(uri), outPath, taskId, tasks) { p -> progress(taskId, p) }

    override suspend fun thumbnails(uri: String, count: Long, maxSize: Long, outDir: String): List<String> =
        Thumbnails.run(context, Uris.parse(uri), count.toInt(), maxSize.toInt(), outDir)

    override fun cancel(taskId: String) = tasks.cancel(taskId)

    override suspend fun detectFace(uri: String, samples: Long): FaceInfo =
        FaceFinder.run(context, Uris.parse(uri), samples.toInt())

    override suspend fun analyzeReference(uri: String, taskId: String): StyleMeasurement =
        ReferenceAnalyzer.run(context, Uris.parse(uri), taskId, tasks) { stage, p ->
            // Only the fixed stage name and a fraction leave this call; never the video's Uri or name.
            progress(taskId, p)
            referenceProgress(taskId, stage, p)
        }

    override suspend fun createPreview(width: Long, height: Long): Long {
        preview?.dispose()
        val controller = PreviewController(
            context = context,
            textures = textures,
            onState = { pos, dur, playing, ended ->
                scope.launch { runCatching { flutterApi.onPreviewState(pos, dur, playing, ended) } }
            },
            onError = { message -> scope.launch { runCatching { flutterApi.onPreviewError(message) } } },
        )
        preview = controller
        return controller.create(width.toInt(), height.toInt())
    }

    override suspend fun setPlan(planJson: String, keepPosition: Boolean) {
        val controller = preview ?: throw FlutterError("PREVIEW_NOT_CREATED", "The preview was not created.", null)
        controller.setPlan(PlanParser.parse(planJson), keepPosition)
    }

    override fun play() { preview?.play() }

    override fun pause() { preview?.pause() }

    override fun seekTo(outputMs: Long) { preview?.seekTo(outputMs) }

    override fun disposePreview() {
        preview?.dispose()
        preview = null
    }

    override suspend fun exportPlan(planJson: String, outPath: String, taskId: String): String {
        // Android 13+: the progress and "ready" notifications need permission. Exporting works without it.
        if (Build.VERSION.SDK_INT >= 33) ensurePermission(Manifest.permission.POST_NOTIFICATIONS)
        return Exporter(context).run(PlanParser.parse(planJson), outPath, taskId, tasks) { p -> progress(taskId, p) }
    }

    override suspend fun saveToGallery(path: String, displayName: String): String {
        // Android 9 and older write to the shared gallery only with storage permission.
        if (Build.VERSION.SDK_INT < 29 && !ensurePermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)) {
            throw FlutterError(
                "SAVE_NO_PERMISSION",
                "Allow storage access in Settings > Apps > StoryForge to save videos to the gallery.",
                null,
            )
        }
        return Sharing.saveToGallery(context, path, displayName)
    }

    override fun shareVideo(uri: String, title: String) = Sharing.shareVideo(context, activity, uri, title)

    override fun canShareToReels(): Boolean = Sharing.canShareToReels(context)

    override fun shareToReels(uri: String, appId: String) = Sharing.shareToReels(context, activity, uri, appId)

    private fun referenceProgress(taskId: String, stage: String, value: Double) {
        scope.launch { runCatching { flutterApi.onReferenceProgress(taskId, stage, value) } }
    }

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
