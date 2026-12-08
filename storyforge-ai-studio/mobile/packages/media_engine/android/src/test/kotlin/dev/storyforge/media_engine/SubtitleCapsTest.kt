package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class SubtitleCapsTest {
    @Test
    fun noCapitalsLeavesTextAlone() {
        assertEquals("make more", SubtitleLook().caps("make more"))
    }

    @Test
    fun presetCapitalsChangeEveryCasedLetter() {
        assertEquals("MAKE ΑΒΓ", SubtitleLook(uppercase = true).caps("make αβγ"))
    }

    @Test
    fun latinOnlyCapitalsLeaveOtherScriptsAlone() {
        val look = SubtitleLook(uppercase = true, latinOnlyCaps = true)
        assertEquals("MAKE αβγ नमस्ते É", look.caps("make αβγ नमस्ते é"))
    }
}
