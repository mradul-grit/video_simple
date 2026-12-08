package dev.storyforge.storyforge_mobile

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

class ShareIntentParserTest {
    private val send = "android.intent.action.SEND"
    private val sendMultiple = "android.intent.action.SEND_MULTIPLE"

    @Test
    fun oneVideo() {
        val r = ShareIntentParser.parse(send, "video/mp4", listOf("content://x/1"), null)
        assertEquals(ShareResult(listOf("content://x/1"), null), r)
    }

    @Test
    fun manyVideos() {
        val r = ShareIntentParser.parse(sendMultiple, "video/*", listOf("content://x/1", "content://x/2", "content://x/1"), null)
        assertEquals(listOf("content://x/1", "content://x/2"), r?.videoUris)
    }

    @Test
    fun textOnlyIsALink() {
        val r = ShareIntentParser.parse(send, "text/plain", emptyList(), "  https://example.com/reel  ")
        assertEquals(ShareResult(emptyList(), "https://example.com/reel"), r)
    }

    @Test
    fun textShareIgnoresAttachedStream() {
        val r = ShareIntentParser.parse(send, "text/plain", listOf("content://x/notes.txt"), "hello")
        assertEquals(emptyList<String>(), r?.videoUris)
    }

    @Test
    fun noExtrasGivesNothing() {
        assertNull(ShareIntentParser.parse(send, "video/mp4", emptyList(), null))
        assertNull(ShareIntentParser.parse(send, "text/plain", emptyList(), "   "))
        assertNull(ShareIntentParser.parse(send, null, emptyList(), null))
    }

    @Test
    fun otherActionsAreIgnored() {
        assertNull(ShareIntentParser.parse("android.intent.action.VIEW", "video/mp4", listOf("content://x/1"), null))
        assertNull(ShareIntentParser.parse(null, "video/mp4", listOf("content://x/1"), null))
    }

    @Test
    fun imageShareIsIgnored() {
        assertNull(ShareIntentParser.parse(send, "image/png", listOf("content://x/1"), null))
    }
}
