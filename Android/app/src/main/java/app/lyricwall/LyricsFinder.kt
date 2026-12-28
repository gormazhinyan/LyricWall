package app.lyricwall

import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.URLEncoder
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

enum class Kind { SYNCED, PLAIN, INSTRUMENTAL }

enum class Source(val title: String) { MINE(""), LRCLIB("LRCLIB"), NETEASE("NetEase"), OVH("lyrics.ovh") }

class Stored(
    val kind: Kind,
    val source: Source,
    val text: String,
    val duration: Double,
    val saved: Long = System.currentTimeMillis(),
    val complete: Boolean = true,
) {
    val hasWords: Boolean by lazy { kind == Kind.SYNCED && LyricText.hasWords(text) }

    fun isStale(now: Long = System.currentTimeMillis()): Boolean {
        val days = (now - saved) / 86_400_000.0
        return when (kind) {
            Kind.SYNCED -> !hasWords && (!complete || days > 7)
            Kind.PLAIN -> days > 7
            Kind.INSTRUMENTAL -> !complete || days > 30
        }
    }

    fun fits(other: Double) = kind != Kind.SYNCED || LyricsFinder.close(duration, other)

    fun json(): String = JSONObject()
        .put("kind", kind.name).put("source", source.name).put("text", text)
        .put("duration", duration).put("saved", saved).put("complete", complete).toString()

    companion object {
        fun from(json: String): Stored? = runCatching {
            val o = JSONObject(json)
            Stored(
                Kind.valueOf(o.getString("kind")), Source.valueOf(o.getString("source")), o.getString("text"),
                o.getDouble("duration"), o.getLong("saved"), o.getBoolean("complete"),
            )
        }.getOrNull()
    }
}

class LyricsFinder(private val alive: () -> Boolean = { true }, private val fetch: (String) -> String?) {
    class Found(val lyrics: Stored?, val offline: Boolean)

    private class Song(o: JSONObject) {
        val synced = o.text("syncedLyrics")
        val plain = o.text("plainLyrics")
        val instrumental = o.optBoolean("instrumental")
        val duration = o.optDouble("duration", -100.0).let { if (it.isNaN()) -100.0 else it }
        val timed: String? by lazy { if (o.optBoolean("hasWordSync")) o.text("lyricsfile")?.let(WordSync::lrc) else null }
    }

    companion object {
        private const val TOLERANCE = 3.0
        private val instrumentalName = Regex("instrumental|инструментал|karaoke|караоке|минус", RegexOption.IGNORE_CASE)
        private val credit = Regex("^[\u2E80-\u9FFF\uF900-\uFAFF][\u2E80-\u9FFF\uF900-\uFAFF\\s/]{0,11}\\s*[:\uFF1A]")
        private val tags = Regex("""\[[^\]]*]""")

        fun close(a: Double, b: Double) = a <= 0 || b <= 0 || abs(a - b) <= TOLERANCE

        private fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key).takeIf { it.isNotBlank() }

        fun withoutCredits(text: String): String = text.lineSequence().filter { line ->
            val body = line.replace(tags, "").trim()
            !credit.containsMatchIn(body) && !body.contains("纯音乐")
        }.joinToString("\n")

        private fun part(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

        fun address(base: String, vararg query: Pair<String, String>): String =
            base + query.joinToString("&", "?") { part(it.first) + "=" + part(it.second) }
    }

    private fun ask(address: String): String? {
        if (!alive()) throw IOException("stale")
        return fetch(address)
    }

    fun find(t: Track): Found {
        var offline = false
        var plain: Stored? = null
        var silent: Stored? = null

        fun synced(text: String) = Stored(Kind.SYNCED, Source.LRCLIB, text, t.duration)

        fun consider(r: Song): Stored? {
            if (r.instrumental) {
                silent = Stored(Kind.INSTRUMENTAL, Source.LRCLIB, "", t.duration)
                return null
            }
            (r.timed ?: r.synced)?.let { return synced(it) }
            if (plain == null) r.plain?.let { plain = Stored(Kind.PLAIN, Source.LRCLIB, it, t.duration) }
            return null
        }

        try {
            val direct = exact(t)?.let(::consider)
            if (direct != null && direct.hasWords) return Found(direct, false)
            if (silent != null && instrumentalName.containsMatchIn(t.title)) return Found(silent, false)
            val all = try {
                search(t)
            } catch (e: IOException) {
                if (direct == null) throw e
                return Found(direct, false)
            }
            if (direct != null) return Found(withWords(direct, all, t.duration)?.let(::synced) ?: direct, false)
            best(all, t.duration)?.let(::consider)?.let { return Found(it, false) }
            if (plain == null) all.firstOrNull { it.plain != null && (silent == null || close(it.duration, t.duration)) }?.plain?.let {
                plain = Stored(Kind.PLAIN, Source.LRCLIB, it, t.duration)
            }
        } catch (e: IOException) {
            offline = true
        }

        try {
            netease(t)?.let { return Found(Stored(Kind.SYNCED, Source.NETEASE, it, t.duration, complete = !offline), false) }
        } catch (e: IOException) {
            offline = true
        }

        plain?.let { return Found(it, false) }
        silent?.let { return Found(Stored(it.kind, it.source, "", it.duration, complete = !offline), false) }
        try {
            ovh(t)?.let { return Found(Stored(Kind.PLAIN, Source.OVH, it, t.duration), false) }
        } catch (e: IOException) {
            return Found(null, offline)
        }
        return Found(null, offline)
    }

    private fun best(all: List<Song>, duration: Double): Song? {
        val synced = all.filter { it.synced != null }
        if (duration <= 0) return synced.firstOrNull { it.timed != null } ?: synced.firstOrNull()
        val near = synced.filter { it.duration > 0 && abs(it.duration - duration) <= TOLERANCE }.sortedBy { abs(it.duration - duration) }
        return near.firstOrNull { abs(it.duration - duration) <= 1.5 && it.timed != null } ?: near.firstOrNull()
    }

    private fun withWords(direct: Stored, all: List<Song>, duration: Double): String? =
        all.filter { close(it.duration, duration) }.sortedBy { abs(it.duration - duration) }.take(6).firstNotNullOfOrNull { r ->
            val words = r.timed ?: return@firstNotNullOfOrNull null
            WordSync.shift(words, direct.text)?.let { WordSync.moved(words, it) }
        }

    private fun exact(t: Track): Song? {
        val query = arrayListOf("track_name" to t.title, "artist_name" to t.artist)
        if (t.album.isNotEmpty()) query.add("album_name" to t.album)
        if (t.duration > 0) query.add("duration" to min(t.duration, 172_800.0).roundToInt().toString())
        val body = ask(address("https://lrclib.net/api/get", *query.toTypedArray())) ?: return null
        return runCatching { Song(JSONObject(body)) }.getOrNull()
    }

    private fun search(t: Track): List<Song> {
        val body = ask(address("https://lrclib.net/api/search", "track_name" to LyricText.cleanTitle(t.title), "artist_name" to t.artist)) ?: return emptyList()
        return runCatching { JSONArray(body).let { a -> (0 until a.length()).map { Song(a.getJSONObject(it)) } } }.getOrDefault(emptyList())
    }

    private fun netease(t: Track): String? {
        val title = LyricText.normalize(LyricText.cleanTitle(t.title))
        val artist = LyricText.normalize(t.artist)
        if (title.isEmpty() || artist.isEmpty()) return null
        val body = ask(address("https://music.163.com/api/search/get", "s" to "${LyricText.cleanTitle(t.title)} ${t.artist}", "type" to "1", "limit" to "10")) ?: return null
        val songs = runCatching { JSONObject(body).getJSONObject("result").getJSONArray("songs") }.getOrNull() ?: return null
        val fitting = (0 until songs.length()).mapNotNull { songs.optJSONObject(it) }.filter { s ->
            val names = s.optJSONArray("artists")
            LyricText.normalize(LyricText.cleanTitle(s.optString("name"))) == title && close(s.optDouble("duration", 0.0) / 1000, t.duration) &&
                names != null && (0 until names.length()).any { i ->
                    val name = LyricText.normalize(names.optJSONObject(i)?.optString("name") ?: "")
                    name.isNotEmpty() && (artist.contains(name) || name.contains(artist))
                }
        }.sortedBy { abs(it.optDouble("duration", 0.0) / 1000 - t.duration) }
        for (s in fitting.take(3)) {
            val reply = ask(address("https://music.163.com/api/song/lyric", "id" to s.optLong("id").toString(), "lv" to "1")) ?: continue
            val text = runCatching { JSONObject(reply).getJSONObject("lrc").getString("lyric") }.getOrNull() ?: continue
            val clean = withoutCredits(text)
            if (LyricText.parse(clean).count { it.words.isNotEmpty() } >= 4) return clean
        }
        return null
    }

    private fun ovh(t: Track): String? {
        val title = LyricText.cleanTitle(t.title)
        if (t.artist.isEmpty() || title.isEmpty()) return null
        val body = ask("https://api.lyrics.ovh/v1/${part(t.artist)}/${part(title)}") ?: return null
        val text = runCatching { JSONObject(body).getString("lyrics") }.getOrNull() ?: return null
        return text.takeIf { LyricText.plainRows(it).isNotEmpty() }
    }
}
