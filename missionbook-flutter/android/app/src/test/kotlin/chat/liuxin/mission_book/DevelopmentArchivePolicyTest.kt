package chat.liuxin.mission_book

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DevelopmentArchivePolicyTest {
    @Test
    fun parseListingReadsTypesPathsAndLinks() {
        val text = """
            drwxr-xr-x root/root         0 2024-01-01 00:00 ./
            -rw-r--r-- root/root      1234 2024-01-01 00:00 ./usr/local/bin/dsh
            lrwxrwxrwx root/root         0 2024-01-01 00:00 ./usr/local/bin/python -> python3.12
            hrw-r--r-- root/root         0 2024-01-01 00:00 ./usr/local/bin/dsh2 -> ./usr/local/bin/dsh
            tar: removing leading '/' from member names
        """.trimIndent()

        val entries = DevelopmentArchivePolicy.parseListing(text)

        assertEquals(4, entries.size)
        assertEquals('d', entries[0].type)
        assertEquals("./", entries[0].path)
        assertEquals('-', entries[1].type)
        assertEquals("./usr/local/bin/dsh", entries[1].path)
        assertNull(entries[1].linkTarget)
        assertEquals('l', entries[2].type)
        assertEquals("./usr/local/bin/python", entries[2].path)
        assertEquals("python3.12", entries[2].linkTarget)
        assertEquals('h', entries[3].type)
        assertEquals("./usr/local/bin/dsh2", entries[3].path)
        assertEquals("./usr/local/bin/dsh", entries[3].linkTarget)
    }

    @Test
    fun parseListingPreservesNamesContainingSpaces() {
        val text = """
            -rw-r--r-- root/root 0 2024-01-01 00:00 ./usr/share/My File.txt
            lrwxrwxrwx root/root 0 2024-01-01 00:00 ./usr/local/bin/my link -> My File.txt
        """.trimIndent()

        val entries = DevelopmentArchivePolicy.parseListing(text)

        assertEquals(2, entries.size)
        assertEquals("./usr/share/My File.txt", entries[0].path)
        assertEquals("./usr/local/bin/my link", entries[1].path)
        assertEquals("My File.txt", entries[1].linkTarget)
    }

    @Test
    fun validateAcceptsGuestAbsoluteSymlinkWhenTargetExistsInArchive() {
        val entries = listOf(
            entry("./", 'd'),
            entry("./opt/dsh/node_modules/@vscode/ripgrep-linux-x64/bin/rg"),
            entry(
                "./usr/local/bin/rg",
                'l',
                "/opt/dsh/node_modules/@vscode/ripgrep-linux-x64/bin/rg",
            ),
        )
        assertNull(DevelopmentArchivePolicy.validate(entries))
    }

    @Test
    fun validateAcceptsToyboxCompatibleArchive() {
        val entries = listOf(
            entry("./", 'd'),
            entry("./usr/local/bin/dsh"),
            entry("./usr/local/bin/python", 'l', "python3.12"),
            entry("./usr/local/bin/python3", 'h', "./usr/local/bin/python"),
        )
        assertNull(DevelopmentArchivePolicy.validate(entries))
    }

    @Test
    fun validateAcceptsDotFirstEntry() {
        assertNull(DevelopmentArchivePolicy.validate(listOf(entry(".", 'd'), entry("./usr"))))
    }

    @Test
    fun validateRejectsEmptyArchive() {
        assertNotNull(DevelopmentArchivePolicy.validate(emptyList()))
    }

    @Test
    fun validateRejectsAbsoluteEntryPath() {
        val reason = DevelopmentArchivePolicy.validate(
            listOf(entry("./", 'd'), entry("/etc/passwd")),
        )
        assertNotNull(reason)
    }

    @Test
    fun validateRejectsParentSegmentEntry() {
        val reason = DevelopmentArchivePolicy.validate(
            listOf(entry("./", 'd'), entry("./usr/../../etc/passwd")),
        )
        assertNotNull(reason)
    }

    @Test
    fun validateAcceptsArchiveWithoutDotFirstEntry() {
        assertNull(DevelopmentArchivePolicy.validate(listOf(entry("bin", 'l', "usr/bin"), entry("usr/bin"))))
    }

    @Test
    fun isRootAnchoredOnlyAcceptsDotFirstEntry() {
        assertTrue(DevelopmentArchivePolicy.isRootAnchored(listOf(entry("./", 'd'), entry("./usr"))))
        assertTrue(DevelopmentArchivePolicy.isRootAnchored(listOf(entry(".", 'd'))))
        assertFalse(DevelopmentArchivePolicy.isRootAnchored(listOf(entry("bin", 'l', "usr/bin"))))
        assertFalse(DevelopmentArchivePolicy.isRootAnchored(emptyList()))
    }

    @Test
    fun validateRejectsAbsoluteSymlinkTarget() {
        val reason = DevelopmentArchivePolicy.validate(
            listOf(entry("./", 'd'), entry("./link", 'l', "/etc/passwd")),
        )
        assertNotNull(reason)
    }

    @Test
    fun validateRejectsEscapingSymlinkTarget() {
        val reason = DevelopmentArchivePolicy.validate(
            listOf(entry("./", 'd'), entry("./usr/bin/link", 'l', "../../../../etc/passwd")),
        )
        assertNotNull(reason)
    }

    @Test
    fun validateAcceptsLegalRelativeSymlink() {
        val entries = listOf(
            entry("./", 'd'),
            entry("./usr/bin/python", 'l', "python3.12"),
            entry("./usr/bin/foo", 'l', "../lib/foo"),
        )
        assertNull(DevelopmentArchivePolicy.validate(entries))
    }

    @Test
    fun validateRejectsHardlinkEscapeAndAbsoluteTarget() {
        assertNotNull(
            DevelopmentArchivePolicy.validate(
                listOf(entry("./", 'd'), entry("./h", 'h', "../outside")),
            ),
        )
        assertNotNull(
            DevelopmentArchivePolicy.validate(
                listOf(entry("./", 'd'), entry("./h", 'h', "/abs/target")),
            ),
        )
    }

    private fun entry(path: String, type: Char = '-', link: String? = null): DevelopmentArchiveEntry =
        DevelopmentArchiveEntry(path, type, link)
}