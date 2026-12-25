package com.navis.app.navis

import java.io.ByteArrayInputStream
import org.junit.Assert.assertEquals
import org.junit.Test

class NavisFlacIdentityTest {
    /** Android below 13 has no `InputStream.readNBytes`; reads may also be short. */
    private class OldAndroidStream(bytes: ByteArray) : ByteArrayInputStream(bytes) {
        override fun read(b: ByteArray, off: Int, len: Int): Int = super.read(b, off, minOf(len, 3))
        override fun readNBytes(len: Int): ByteArray = throw NoSuchMethodError("readNBytes")
    }

    private fun le32(value: Int) = ByteArray(4) { (value shr (8 * it)).toByte() }

    private fun comments(vararg entries: String): ByteArray = entries.fold(le32(0) + le32(entries.size)) { out, entry ->
        out + le32(entry.length) + entry.toByteArray()
    }

    private fun block(type: Int, body: ByteArray) =
        byteArrayOf(type.toByte(), 0, (body.size shr 8).toByte(), body.size.toByte()) + body

    private fun identity(bytes: ByteArray) = readNavisFlacIdentity(OldAndroidStream(bytes))

    private val flac = "fLaC".toByteArray() + block(0, ByteArray(34)) +
        block(0x84, comments("NAVIDROME_ID=abc", "title=Song"))

    @Test fun readsTheCommentsWithoutReadNBytes() {
        assertEquals(mapOf("NAVIDROME_ID" to "abc", "TITLE" to "Song"), identity(flac))
    }

    @Test fun shortAndTruncatedFilesAreNotErrors() {
        for (length in 0..8) assertEquals(emptyMap<String, String>(), identity(flac.copyOf(length)))
        // Cut inside the second comment: the complete first one is kept.
        assertEquals(mapOf("NAVIDROME_ID" to "abc"), identity(flac.copyOf(flac.size - 3)))
    }
}
