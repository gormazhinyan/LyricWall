package app.lyricwall

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlin.math.abs

class LyricTest {
    private val song = Track("Песня", "Певец", "Альбом", 200.0)
    private val lrc = (0 until 8).joinToString("\n") { "[00:${10 + it * 5}.00]строка номер $it тут" }

    @Test fun linesAndOffset() {
        val lines = LyricText.build(LyricText.parse("[offset:500]\n[00:10.00]Раз два три\n[00:14.50][00:30.00]Припев тут\n[00:20.00]\nмусор"))
        assertEquals(4, lines.size)
        assertEquals(9.5, lines[0].time, 1e-9)
        assertEquals(29.5, lines[3].time, 1e-9)
        assertTrue(lines[2].words.isEmpty())
        assertEquals(-1, LyricText.index(lines, 9.0))
        assertEquals(1, LyricText.index(lines, 15.0))
    }

    @Test fun wordTags() {
        val line = LyricText.build(LyricText.parse("[00:10.00]<00:10.00>Мед<00:10.40>лен<00:11.00>но <00:14.00>тя <00:14.20>нет <00:16.00>"))[0]
        assertEquals(listOf("Медленно", "тя", "нет"), line.words)
        assertEquals(14.0, line.starts[1], 1e-9)
        assertEquals(16.0, line.end, 1e-9)
        assertEquals(0.5, line.progress(12.0), 0.01)
        assertEquals(3.0, line.progress(99.0), 1e-9)
    }

    @Test fun progressNeverGoesBack() {
        for (line in LyricText.build(LyricText.parse(lrc))) {
            var last = -1.0
            var t = line.time - 1
            while (t < line.end + 1) {
                val p = line.progress(t)
                assertTrue(p >= last && p <= line.words.size)
                last = p
                t += 0.01
            }
        }
    }

    @Test fun hugeTimesAreBounded() {
        val lines = LyricText.build(LyricText.parse("[99999999999999999999:00.00]слово раз\n[00:01.00]<9999999999999999:01>два"))
        assertTrue(lines.all { it.time <= 86_400 && it.end.isFinite() })
        assertNull(WordSync.parse("lines:\n- text: a\n  start_ms: 1e300").first().start)
        assertNull(WordSync.parse("lines:\n- text: a\n  start_ms: NaN").first().start)
    }

    @Test fun plainFollowsLength() {
        val lines = LyricText.plain("[Куплет]\nпервая строка\nвторая\n\nтретья строка песни", 180.0)
        assertEquals(3, lines.size)
        assertTrue(lines[0].time > 5 && lines.last().end <= 180)
        assertTrue(lines.all { it.approximate })
    }

    private fun record(duration: Double, synced: String?, plain: String? = null, instrumental: Boolean = false) =
        JSONObject().put("duration", duration).put("syncedLyrics", synced ?: JSONObject.NULL).put("plainLyrics", plain ?: JSONObject.NULL).put("instrumental", instrumental)

    private fun finder(exact: String?, search: String?, netease: String? = null, ovh: String? = null) = LyricsFinder { url ->
        when {
            url.contains("lrclib.net/api/get") -> exact
            url.contains("lrclib.net/api/search") -> search
            url.contains("163.com") -> netease
            else -> ovh
        }
    }

    @Test fun otherVersionIsRejected() {
        val all = JSONArray().put(record(230.0, lrc)).put(record(120.0, lrc)).toString()
        assertNull(finder(null, all).find(song).lyrics)
        val near = JSONArray().put(record(230.0, lrc)).put(record(201.0, lrc)).toString()
        assertEquals(Kind.SYNCED, finder(null, near).find(song).lyrics?.kind)
    }

    @Test fun falseInstrumentalIsChecked() {
        val marked = record(200.0, null, null, true).toString()
        val all = JSONArray().put(record(200.0, null, "раз\nдва")).toString()
        assertEquals(Kind.PLAIN, finder(marked, all).find(song).lyrics?.kind)
        assertEquals(Kind.INSTRUMENTAL, finder(marked, "[]").find(song).lyrics?.kind)
    }

    @Test fun offlineIsReported() {
        val found = LyricsFinder { throw IOException() }.find(song)
        assertNull(found.lyrics)
        assertTrue(found.offline)
    }

    @Test fun garbageIsSafe() {
        assertNull(finder("не json", "<html>", "{}", "[]").find(song).lyrics)
        assertNull(finder("{}", "{}", """{"result":{"songs":null}}""", """{"lyrics":null}""").find(song).lyrics)
    }

    @Test fun creditsAreRemoved() {
        assertEquals("[00:01.00]Слово\n[00:02.00]你好世界", LyricsFinder.withoutCredits("[00:00.00] 作词 : Someone\n[00:01.00]Слово\n[00:02.00]你好世界"))
    }

    @Test(timeout = 5000) fun hostileLyricsAreBounded() {
        val stamps = "[00:01.00]".repeat(100_000)
        val words = "слово ".repeat(100_000)
        assertTrue(LyricText.parse(stamps + words).size <= 40)
        assertTrue(LyricText.parse((stamps.take(400) + words.take(1500) + "\n").repeat(3000)).size <= 2040)
        assertTrue(LyricText.build(LyricText.parse("[00:01.00]" + words)).all { it.words.size <= 200 })
        assertTrue(LyricText.plain("а\n".repeat(400_000), 200.0).size <= 2000)
        assertTrue(LyricText.parse("[00:01.00]" + "<".repeat(300_000)).size == 1)
        assertTrue(WordSync.parse("lines:\n" + "- text: a\n".repeat(300_000)).size <= 2001)
    }

    @Test(timeout = 3000) fun hostileTitlesAreFast() {
        for (s in listOf("(".repeat(200_000), " ".repeat(200_000) + "(", "(video".repeat(50_000), "[" + "hd".repeat(100_000)))
            Track.of(s + "x", s, s, 100.0, "com.google.android.youtube")
        assertEquals("Осколки live", Track.of("MAYOT - Осколки (Official Video) live", "MAYOT", null, 1.0, "com.google.android.youtube")!!.title)
        assertEquals("Песня (live)", Track.of("Певец - Песня (live)", "x", null, 1.0, "com.google.android.youtube")!!.title)
    }

    @Test fun hostListIsRead() {
        val map = app.lyricwall.car.Caller.allowed(arrayOf("AA:bb,com.a", "cc,com.a", "мусор", "dd,com.b"))
        assertEquals(setOf("aabb", "cc"), map["com.a"])
        assertEquals(2, map.size)
    }

    @Test fun coverLinksGrow() {
        assertEquals("https://image-cdn.spotifycdn.com/image/ab67616d0000b273c8b444df", CoverLink.larger("https://image-cdn.spotifycdn.com/image/ab67616d00001e02c8b444df"))
        assertEquals("https://i.scdn.co/image/ab67616d0000b273aa", CoverLink.larger("https://i.scdn.co/image/ab67616d00004851aa"))
        assertEquals("https://lh3.googleusercontent.com/abc=w720-h720-l90-rj", CoverLink.larger("https://lh3.googleusercontent.com/abc=w60-h60-l90-rj"))
        assertEquals("https://avatars.yandex.net/get-music-content/1/2.a/600x600", CoverLink.larger("https://avatars.yandex.net/get-music-content/1/2.a/200x200"))
        for (s in listOf("content://media/1", "https://example.com/a.jpg", "https://evil.com/i.scdn.co/image/ab67616d00001e02aa")) assertEquals(s, CoverLink.larger(s))
    }

    @Test fun storedRoundTrip() {
        val s = Stored(Kind.SYNCED, Source.LRCLIB, lrc, 200.0)
        val back = Stored.from(s.json())!!
        assertEquals(lrc, back.text)
        assertFalse(back.fits(210.0))
        assertNull(Stored.from("{"))
    }

    @Test fun libraryKeepsAndForgets() {
        val dir = Files.createTempDirectory("wall").toFile()
        val library = Library(File(dir, "a"), File(dir, "b"))
        assertNull(library.read(song))
        library.write(song, Stored(Kind.SYNCED, Source.LRCLIB, lrc, 200.0))
        assertNotNull(library.read(song))
        assertNull(library.read(song.copy(duration = 260.0)))
        library.setOwn(song, Library.parse("[00:01.00]моя строка".toByteArray(charset("windows-1251")), 200.0))
        assertEquals("[00:01.00]моя строка", library.own(song.copy(album = "Другой"))?.text)
        library.setOwn(song, null)
        assertNull(library.own(song))
        dir.deleteRecursively()
    }

    @Test fun fileEncodings() {
        assertEquals("привет", Library.decode("привет".toByteArray(Charsets.UTF_16)))
        assertEquals("привет", Library.decode("\uFEFFпривет".toByteArray()))
        assertNull(Library.decode(byteArrayOf(65, 0, 66)))
    }

    @Test fun clockIsSmooth() {
        var c = SongClock.STOPPED.moved(10.0, 100.0, 1.0, true, 100.0, false)
        assertEquals(12.0, c.position(102.0), 1e-9)
        c = c.moved(12.2, 102.0, 1.0, true, 102.0, true)
        var last = c.position(102.0)
        assertEquals(12.0, last, 1e-9)
        var t = 102.0
        while (t < 104) {
            t += 0.016
            val p = c.position(t)
            assertTrue(p > last && p - last < 0.03)
            last = p
        }
        assertEquals(12.2 + t - 102, last, 1e-6)
        c = c.moved(60.0, 104.0, 1.0, true, 104.0, true)
        assertEquals(60.0, c.position(104.0), 1e-9)
        c = c.moved(61.0, 105.0, 0.0, false, 105.0, true)
        assertEquals(61.0, c.position(500.0), 1e-9)
    }

    @Test fun videoTitles() {
        val t = Track.of("MAYOT - Осколки (Official Video)", "MAYOT", null, 150.0, "com.google.android.youtube")!!
        assertEquals("Осколки", t.title)
        assertEquals("MAYOT", t.artist)
        assertEquals("Осколки", Track.of("Осколки", "MAYOT - Topic", null, 150.0, "com.google.android.youtube")!!.title)
        assertEquals("Любовь - это", Track.of("Любовь - это", "Кто-то", "", 1.0, "ru.yandex.music")!!.title)
        assertNull(Track.of(" ", "x", "", 1.0, "a"))
    }

    @Test fun paceDropsOnlyWhenLate() {
        val good = Pace(Tier.SMOOTH)
        var t = 1L
        repeat(1000) { t += 16_700_000; good.frame(t, true) }
        assertEquals(Tier.SMOOTH, good.tier)
        repeat(1000) { t += if (it % 10 == 0) 34_000_000 else 16_700_000; good.frame(t, true) }
        assertEquals(Tier.SMOOTH, good.tier)
        repeat(1000) { t += 40_000_000; good.frame(t, true) }
        assertEquals(Tier.LIGHT, good.tier)
        val fast = Pace(Tier.SMOOTH).apply { period = 1_000_000_000L / 120 }
        repeat(1000) { t += 11_000_000; fast.frame(t, true) }
        assertEquals(Tier.SMOOTH, fast.tier)
    }

    @Test fun paceRecoversButNotForever() {
        val p = Pace(Tier.SMOOTH)
        var t = 1L
        repeat(1000) { t += 45_000_000; p.frame(t, true) }
        assertEquals(Tier.LIGHT, p.tier)
        repeat(6000) { t += if (p.tier == Tier.LIGHT) 33_300_000 else 16_700_000; p.frame(t, true) }
        assertEquals(Tier.SMOOTH, p.tier)
        val weak = Pace(Tier.SMOOTH)
        var changes = 0
        repeat(60_000) {
            t += if (weak.tier == Tier.LIGHT) 33_300_000 else 30_000_000
            if (weak.frame(t, true)) changes++
        }
        assertTrue("$changes", changes <= 14)
        assertEquals(Tier.LIGHT, weak.tier)
    }

    @Test fun lightTierIsHalfRate() {
        val p = Pace(Tier.LIGHT)
        var t = 1_000_000_000L
        var drawn = 0
        repeat(600) {
            t += 16_666_667
            if (p.due(t)) {
                p.frame(t, true)
                drawn++
            }
        }
        assertTrue("$drawn", abs(drawn - 300) <= 2)
    }
}
