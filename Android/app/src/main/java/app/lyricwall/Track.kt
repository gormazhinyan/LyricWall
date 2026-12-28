package app.lyricwall

import kotlin.math.abs
import kotlin.math.max

data class Track(val title: String, val artist: String, val album: String, val duration: Double) {
    val key: String get() = "${title.lowercase()}|${artist.lowercase()}|${album.lowercase()}"

    companion object {
        private val videoApps = listOf("youtube", "chrome", "browser", "firefox", "opera", "vivaldi", "newpipe", "webview")
        private val noise = Regex(
            """[(\[][^()\[\]]{0,80}?(official|video|audio|lyric|clip|клип|премьера|текст|visuali[sz]er|mood|hd|4k)[^()\[\]]{0,80}[)\]]""",
            RegexOption.IGNORE_CASE,
        )
        private val channel = Regex("""\s*(- Topic|VEVO)$""", RegexOption.IGNORE_CASE)
        private val gaps = Regex("""\s{2,}""")
        private const val MAX_NAME = 300
        private val dash = Regex("""\s+[-–—]\s+""")

        fun of(title: String?, artist: String?, album: String?, duration: Double, app: String): Track? {
            val name = title?.take(MAX_NAME)?.trim().orEmpty()
            if (name.isEmpty()) return null
            val by = artist?.take(MAX_NAME)?.trim().orEmpty()
            val disc = album?.take(MAX_NAME)?.trim().orEmpty()
            val length = if (duration.isFinite() && duration in 1.0..86_400.0) duration else 0.0
            val music = app.contains("music")
            if (music || videoApps.none { app.contains(it) }) return Track(name, by, disc, length)
            val clean = name.replace(noise, " ").replace(gaps, " ").trim().ifEmpty { name }
            val halves = clean.split(dash, limit = 2)
            val owner = by.replace(channel, "").trim()
            if (halves.size == 2 && !channel.containsMatchIn(by)) return Track(halves[1].trim(), halves[0].trim(), "", length)
            return Track(clean, owner, "", length)
        }
    }
}

class SongClock private constructor(
    val playing: Boolean,
    private val base: Double,
    private val at: Double,
    private val speed: Double,
    private val slip: Double,
) {
    fun position(now: Double): Double {
        if (!playing) return base
        val passed = max(0.0, now - at)
        return base + passed * speed + slip * max(0.0, 1 - passed / SLEW)
    }

    fun moved(position: Double, at: Double, speed: Double, playing: Boolean, now: Double, sameSong: Boolean): SongClock {
        val pace = if (speed > 0) speed else 1.0
        if (!playing) return SongClock(false, max(0.0, position), now, pace, 0.0)
        val fresh = max(0.0, position) + max(0.0, now - at) * pace
        val gap = if (sameSong && this.playing) position(now) - fresh else 0.0
        return SongClock(true, fresh, now, pace, if (abs(gap) <= SMOOTH) gap else 0.0)
    }

    companion object {
        private const val SLEW = 0.9
        private const val SMOOTH = 0.35
        val STOPPED = SongClock(false, 0.0, 0.0, 1.0, 0.0)
    }
}
