package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File

/** Thermal rule, progress pacing, temp-file budget and log scrubbing for reference analysis. */
class ReferenceGuardsTest {
    @Test
    fun severeHeatAndWorseStopTheAnalysis() {
        // 0 none, 1 light, 2 moderate, 3 severe, 4 critical, 5 emergency, 6 shutdown
        assertEquals(listOf(false, false, false, true, true, true, true), (0..6).map { ThermalPolicy.isTooWarm(it) })
    }

    @Test
    fun pacerRepeatsLastProgressAfterOneSecondOfSilence() {
        var clock = 0L
        val seen = mutableListOf<Pair<String, Double>>()
        val pacer = ProgressPacer({ clock }, { s, p -> seen += s to p })

        assertFalse(pacer.tick(), "nothing to repeat before the first report")
        pacer.report("Finding the cuts", 0.25)
        clock = 999
        assertFalse(pacer.tick())
        clock = 1000
        assertTrue(pacer.tick())
        clock = 1500
        assertFalse(pacer.tick(), "the repeat counts as a report")
        clock = 2000
        assertTrue(pacer.tick())

        assertEquals(listOf("Finding the cuts" to 0.25, "Finding the cuts" to 0.25, "Finding the cuts" to 0.25), seen)
    }

    @Test
    fun pacerKeepsProgressInRange() {
        val seen = mutableListOf<Double>()
        val pacer = ProgressPacer({ 0L }, { _, p -> seen += p })
        pacer.report("a", -0.5)
        pacer.report("b", 1.5)
        assertEquals(listOf(0.0, 1.0), seen)
    }

    @Test
    fun tempBudgetCountsFilesAndDeletesEverything(@TempDir root: File) {
        val budget = TempBudget(File(root, "run"), limitBytes = 100)
        assertEquals(0L, budget.usedBytes())
        budget.newFile().writeBytes(ByteArray(60))
        assertFalse(budget.overLimit())
        budget.newFile().writeBytes(ByteArray(60))
        assertEquals(120L, budget.usedBytes())
        assertTrue(budget.overLimit())

        assertTrue(budget.deleteAll())
        assertFalse(File(root, "run").exists())
        assertTrue(budget.deleteAll(), "deleting twice is fine")
    }

    @Test
    fun tempFilesNeverCarryTheReferenceName(@TempDir root: File) {
        val budget = TempBudget(File(root, "run"))
        val name = budget.newFile().name
        assertTrue(Regex("ref-\\d+\\.tmp").matches(name), name)
    }

    @Test
    fun sweepRemovesFoldersLeftByAKilledApp(@TempDir cache: File) {
        val root = File(cache, TempBudget.ROOT_NAME)
        File(root, "old-run").mkdirs()
        File(root, "old-run/ref-0.tmp").writeBytes(ByteArray(5))
        TempBudget.sweepStale(root)
        assertFalse(root.exists())
    }

    @Test
    fun fiftyMegabyteCap() {
        assertEquals(50L * 1024 * 1024, TempBudget.MAX_BYTES)
    }

    @Test
    fun scrubRemovesUriNameAndPaths() {
        val uri = "content://com.android.providers.media.documents/document/video%3A1234/My%20Secret%20Reel.mp4"
        val text = "open failed for $uri; also My Secret Reel.mp4 at /storage/emulated/0/DCIM/My Secret Reel.mp4 and file:///sdcard/x.mp4"
        val out = ReferenceLog.scrub(text, uri)
        for (leak in listOf("com.android", "Secret", "Reel", "DCIM", "/sdcard", "file://", "content://")) {
            assertFalse(out.contains(leak), "leaked '$leak' in: $out")
        }
        assertTrue(out.contains("open failed"))
    }

    @Test
    fun describeGivesTypeAndScrubbedMessageOnly() {
        val uri = "content://media/external/video/media/777"
        val out = ReferenceLog.describe(IllegalStateException("bad $uri"), uri)
        assertEquals("IllegalStateException: bad <ref>", out)
    }

    @Test
    fun scrubWithoutUriStillRemovesPaths() {
        assertEquals("x <ref> y", ReferenceLog.scrub("x /data/user/0/dev.x/cache/a.mp4 y", null))
    }
}
