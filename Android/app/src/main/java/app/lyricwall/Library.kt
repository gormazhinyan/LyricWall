package app.lyricwall

import android.content.Context
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.security.MessageDigest

class Library(private val cache: File, private val mine: File) {
    constructor(context: Context) : this(File(context.filesDir, "lyrics"), File(context.filesDir, "mine"))

    private fun file(folder: File, t: Track): File {
        val name = MessageDigest.getInstance("SHA-1").digest(t.key.toByteArray()).joinToString("") { "%02x".format(it) }
        return File(folder, "$name.json")
    }

    private fun load(f: File): Stored? = runCatching { if (f.exists()) Stored.from(f.readText()) else null }.getOrNull()

    private fun save(f: File, lyrics: Stored) {
        runCatching {
            f.parentFile?.mkdirs()
            val draft = File(f.path + ".new")
            draft.writeText(lyrics.json())
            if (!draft.renameTo(f)) draft.delete()
        }
    }

    fun own(t: Track): Stored? {
        val name = LyricText.normalize(t.artist + t.title)
        return load(File(mine, "${hash(name)}.json"))
    }

    fun setOwn(t: Track, lyrics: Stored?) {
        val f = File(mine, "${hash(LyricText.normalize(t.artist + t.title))}.json")
        if (lyrics == null) f.delete() else save(f, lyrics)
    }

    private fun hash(s: String) = MessageDigest.getInstance("SHA-1").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }

    fun read(t: Track): Stored? {
        val f = file(cache, t)
        val found = load(f)?.takeIf { it.fits(t.duration) } ?: return null
        f.setLastModified(System.currentTimeMillis())
        return found
    }

    fun write(t: Track, lyrics: Stored) {
        save(file(cache, t), lyrics)
        trim()
    }

    fun forget(t: Track) {
        file(cache, t).delete()
    }

    private fun trim(limit: Int = 1500) {
        val files = cache.listFiles() ?: return
        if (files.size <= limit) return
        files.sortedBy { it.lastModified() }.take(files.size - limit * 9 / 10).forEach { it.delete() }
    }

    companion object {
        fun decode(data: ByteArray): String? {
            fun strict(name: String) = runCatching {
                Charset.forName(name).newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(data)).toString()
            }.getOrNull()
            val wide = data.size >= 2 && (data[0].toInt() and 0xFF) + (data[1].toInt() and 0xFF) == 0x1FD && data[0].toInt() and 0xFF >= 0xFE
            val text = if (wide) strict("UTF-16") else strict("UTF-8") ?: strict("windows-1251")
            return text?.takeIf { !it.contains('\u0000') }?.removePrefix("\uFEFF")
        }

        fun parse(data: ByteArray, duration: Double): Stored? {
            val text = decode(data) ?: return null
            if (LyricText.parse(text).any { it.words.isNotEmpty() }) return Stored(Kind.SYNCED, Source.MINE, text, duration)
            return if (LyricText.plainRows(text).isEmpty()) null else Stored(Kind.PLAIN, Source.MINE, text, duration)
        }
    }
}
