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
        byteArrayOf(type.toByte(), (body.size shr 16).toByte(), (body.size shr 8).toByte(), body.size.toByte()) + body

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

    @Test fun tagsBehindLargeCoversAreRead() {
        val cover = "METADATA_BLOCK_PICTURE=" + "A".repeat(700_000)
        val body = comments(cover, cover, "NAVIS_SONG_ID=abc")
        val file = "fLaC".toByteArray() + block(0x84, body)
        assertEquals(mapOf("NAVIS_SONG_ID" to "abc"), readNavisFlacIdentity(ByteArrayInputStream(file)))
    }

    @Test fun impossibleLengthsAreNotErrors() {
        for (length in listOf(Int.MAX_VALUE, Int.MAX_VALUE - 3, -1, Int.MIN_VALUE)) {
            val vendor = le32(length) + le32(1) + ByteArray(8)
            val entry = le32(0) + le32(1) + le32(length) + ByteArray(8)
            for (body in listOf(vendor, entry)) {
                val file = "fLaC".toByteArray() + block(0x84, body)
                assertEquals(emptyMap<String, String>(), identity(file))
            }
        }
    }
}
