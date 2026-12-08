package dev.storyforge.media_engine

import android.content.Context
import java.io.File
import java.net.URLDecoder

/**
 * The small, pure rules that keep a reference analysis safe: when the phone is too warm, how
 * often progress must be reported, how much temporary storage may be used, and how to keep the
 * reference's Uri and name out of log text. [ReferenceAnalyzer] wires them in.
 */
internal object ThermalPolicy {
    /** Same value as `PowerManager.THERMAL_STATUS_SEVERE` (API 29). */
    const val SEVERE = 3

    /** How often the analyzer reads the phone's heat level. */
    const val POLL_INTERVAL_MS = 2_000L

    /** True at the severe heat level or worse (severe, critical, emergency, shutdown). */
    fun isTooWarm(status: Int): Boolean = status >= SEVERE
}

/**
 * Remembers the last (stage, progress) and repeats it when nothing new was reported for a
 * second, so the screen's stage and percentage are refreshed at least once per second even
 * while one slow step is running. The clock is injected so this can be tested without waiting.
 */
internal class ProgressPacer(
    private val now: () -> Long,
    private val emit: (stage: String, progress: Double) -> Unit,
) {
    private var stage = ""
    private var progress = 0.0
    private var lastEmitMs = 0L
    private var started = false

    @Synchronized
    fun report(stage: String, progress: Double) {
        this.stage = stage
        this.progress = progress.coerceIn(0.0, 1.0)
        lastEmitMs = now()
        started = true
        emit(this.stage, this.progress)
    }

    /** Repeats the last report when [MAX_SILENCE_MS] passed without one. True when it emitted. */
    @Synchronized
    fun tick(): Boolean {
        if (!started) return false
        val t = now()
        if (t - lastEmitMs < MAX_SILENCE_MS) return false
        lastEmitMs = t
        emit(stage, progress)
        return true
    }

    companion object {
        const val MAX_SILENCE_MS = 1_000L
    }
}

/**
 * A private folder for any file made from the reference, capped at [limitBytes]. Everything in it
 * is deleted by [deleteAll] when the analysis finishes, fails or is cancelled. Folders left by a
 * killed app are removed by [sweepStale] on the next run.
 */
internal class TempBudget(val dir: File, private val limitBytes: Long = MAX_BYTES) {
    private var counter = 0

    /** A new, empty file name inside the folder (never derived from the reference's name). */
    @Synchronized
    fun newFile(): File {
        dir.mkdirs()
        return File(dir, "ref-${counter++}.tmp")
    }

    fun usedBytes(): Long = if (dir.exists()) dir.walkTopDown().filter { it.isFile }.sumOf { it.length() } else 0L

    fun overLimit(): Boolean = usedBytes() > limitBytes

    /** Deletes the folder and everything in it. True when nothing is left. */
    fun deleteAll(): Boolean {
        if (dir.exists()) dir.deleteRecursively()
        return !dir.exists()
    }

    companion object {
        /** Requirement 20.4: at most 50 MB of temporary storage. */
        const val MAX_BYTES = 50L * 1024 * 1024
        const val ROOT_NAME = "reference-analysis"

        /** A fresh folder for one analysis under the app's cache, after clearing old ones. */
        fun create(context: Context, runId: String): TempBudget {
            val root = File(context.cacheDir, ROOT_NAME)
            sweepStale(root)
            return TempBudget(File(root, runId))
        }

        /** Removes every analysis folder under [root] (none can be running: one analysis at a time). */
        fun sweepStale(root: File) {
            if (root.exists()) root.deleteRecursively()
        }
    }
}

/** Keeps the reference's Uri, file name and paths out of anything written to a log. */
internal object ReferenceLog {
    private val patterns = listOf(
        Regex("""(content|file)://\S+"""),
        Regex("""/(storage|sdcard|data|mnt|external_files|document)/\S*"""),
    )

    /** [text] with the [uri], its decoded form, its last segment (the name) and any path or Uri removed. */
    fun scrub(text: String, uri: String?): String {
        var out = text
        if (!uri.isNullOrEmpty()) {
            val decoded = runCatching { URLDecoder.decode(uri, "UTF-8") }.getOrDefault(uri)
            val tokens = buildSet {
                add(uri)
                add(decoded)
                add(uri.substringAfterLast('/'))
                add(decoded.substringAfterLast('/'))
                add(decoded.substringAfterLast(':'))
            }
            // Longest first so a whole Uri goes before the pieces inside it.
            for (t in tokens.filter { it.length >= 3 }.sortedByDescending { it.length }) out = out.replace(t, "<ref>")
        }
        for (p in patterns) out = p.replace(out, "<ref>")
        return out
    }

    /** One safe line for a failure: the exception type and its scrubbed message, never the stack. */
    fun describe(e: Throwable, uri: String?): String =
        "${e.javaClass.simpleName}: ${scrub(e.message ?: "", uri)}".trim()
}
