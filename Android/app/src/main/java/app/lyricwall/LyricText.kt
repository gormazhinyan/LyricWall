package app.lyricwall

import java.text.Normalizer
import kotlin.math.max
import kotlin.math.min

class LyricLine(
    val time: Double,
    val words: List<String>,
    val starts: DoubleArray,
    val end: Double,
    val approximate: Boolean = false,
) {
    val text: String = words.joinToString(" ")

    fun progress(pos: Double): Double {
        val n = starts.size
        if (n == 0 || pos < starts[0]) return 0.0
        if (approximate || pos >= end) return n.toDouble()
        var k = 0
        while (k + 1 < n && starts[k + 1] <= pos) k++
        val next = if (k + 1 < n) starts[k + 1] else end
        val span = max(0.05, next - starts[k])
        return k + min(1.0, max(0.0, (pos - starts[k]) / span))
    }
}

class RawLine(val time: Double, val words: List<String>, val tags: List<Double?>, val endTag: Double?)

object LyricText {
    private const val MAX_TEXT = 500_000
    private const val MAX_ROW = 2_000
    private const val MAX_ROWS = 2_000
    private const val MAX_STAMPS = 40
    private const val MAX_WORDS = 200

    private val vowels = "aeiouyаеёиоуыэюяàáâãäåèéêëìíîïòóôõöùúûüýæœіїєőűաեէըիոօ".toSet()
    private val lineTag = Regex("""\[(\d+):(\d+(?:[.:]\d+)?)]""")
    private val wordTag = Regex("""<(\d+):(\d+(?:[.:]\d+)?)>""")
    private val offsetTag = Regex("""\[offset:\s*([+-]?\d+)\s*]""", RegexOption.IGNORE_CASE)
    private val wholeTag = Regex("""^\[[^\]]*]$""")
    private val blanks = Regex("""[ \t]+""")

    fun index(lines: List<LyricLine>, pos: Double): Int {
        var lo = 0
        var hi = lines.size - 1
        var found = -1
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            if (lines[mid].time <= pos) {
                found = mid
                lo = mid + 1
            } else hi = mid - 1
        }
        return found
    }

    fun syllables(word: String): Int {
        var n = 0
        var inVowel = false
        for (ch in word.lowercase()) {
            val v = ch.code
            if (v in 0x3040..0x30FF || v in 0x3400..0x4DBF || v in 0x4E00..0x9FFF || v in 0xAC00..0xD7AF) {
                n++
                inVowel = false
            } else if (ch in vowels) {
                if (!inVowel) n++
                inVowel = true
            } else inVowel = false
        }
        return max(1, n)
    }

    fun normalize(s: String): String =
        Normalizer.normalize(s, Normalizer.Form.NFC).lowercase().filter { it.isLetterOrDigit() }

    fun cleanTitle(s: String): String {
        var r = s
        for (cut in listOf(" - ", " (", " [")) {
            val at = r.indexOf(cut)
            if (at > 0) r = r.substring(0, at)
        }
        return r.trim()
    }

    private fun split(s: String): List<String> = s.trim().splitToSequence(blanks).filter { it.isNotEmpty() }.take(MAX_WORDS).toList()

    private fun tagTime(m: MatchResult): Double {
        val minutes = m.groupValues[1].toDoubleOrNull() ?: 0.0
        val seconds = m.groupValues[2].replace(':', '.').toDoubleOrNull() ?: 0.0
        return min(86_400.0, minutes * 60 + seconds)
    }

    private fun parseWords(rest: String): Triple<List<String>, List<Double?>, Double?> {
        val tags = wordTag.findAll(rest).toList()
        if (tags.isEmpty()) return split(rest).let { Triple(it, List(it.size) { null }, null) }
        val words = ArrayList<String>()
        val times = ArrayList<Double?>()
        var afterSpace = true
        var endTag: Double? = null

        fun add(part: String, time: Double?) {
            if (part.isEmpty()) return
            val startsSpace = part[0] == ' '
            split(part).forEachIndexed { k, w ->
                if (k == 0 && !startsSpace && !afterSpace && words.isNotEmpty()) words[words.size - 1] += w
                else {
                    words.add(w)
                    times.add(if (k == 0) time else null)
                }
            }
            afterSpace = part.last() == ' '
        }

        add(rest.substring(0, tags[0].range.first), null)
        tags.forEachIndexed { i, m ->
            val to = if (i + 1 < tags.size) tags[i + 1].range.first else rest.length
            val part = rest.substring(m.range.last + 1, to)
            if (part.isBlank()) {
                if (i == tags.size - 1) endTag = tagTime(m)
                if (part.isNotEmpty()) afterSpace = true
            } else add(part, tagTime(m))
        }
        return Triple(words, times, endTag)
    }

    fun parse(lrc: String): List<RawLine> {
        val shift = (offsetTag.find(lrc)?.groupValues?.get(1)?.toDoubleOrNull() ?: 0.0).div(1000).coerceIn(-60.0, 60.0)
        val out = ArrayList<RawLine>()
        for (full in lrc.take(MAX_TEXT).lineSequence()) {
            if (out.size >= MAX_ROWS) break
            val raw = full.take(MAX_ROW)
            val stamps = lineTag.findAll(raw).take(MAX_STAMPS).toList()
            if (stamps.isEmpty()) continue
            val (words, times, end) = parseWords(raw.substring(stamps.last().range.last + 1))
            for (m in stamps) out.add(
                RawLine(max(0.0, tagTime(m) - shift), words, times.map { t -> t?.let { max(0.0, it - shift) } }, end?.let { max(0.0, it - shift) }),
            )
        }
        return out.sortedBy { it.time }
    }

    private fun rate(raw: List<RawLine>, syl: List<List<Int>>): Double {
        val ratios = ArrayList<Double>()
        for (i in 0 until raw.size - 1) {
            val gap = raw[i + 1].time - raw[i].time
            val s = syl[i].sum()
            if (gap in 0.3..10.0 && s >= 3) ratios.add(gap / s)
        }
        if (ratios.isEmpty()) return 0.22
        ratios.sort()
        return ratios[((ratios.size - 1) * 0.3).toInt()].coerceIn(0.11, 0.5)
    }

    fun build(raw: List<RawLine>): List<LyricLine> {
        val syl = raw.map { r -> r.words.map(::syllables) }
        val rate = rate(raw, syl)
        return raw.mapIndexed { i, r ->
            val next = if (i + 1 < raw.size) raw[i + 1].time else r.time + 8
            val n = r.words.size
            if (n == 0) return@mapIndexed LyricLine(r.time, emptyList(), DoubleArray(0), min(next, r.time + 2))
            val s = syl[i]
            if (r.endTag != null || r.tags.any { it != null }) {
                val starts = taggedStarts(r, s, rate)
                val last = starts[n - 1]
                val guess = min(last + s[n - 1] * rate + 0.25, max(r.time + 0.25, next - 0.08))
                return@mapIndexed LyricLine(r.time, r.words, starts, max(r.endTag ?: guess, last + 0.1))
            }
            val length = max(0.25, min(s.sum() * rate * 1.08 + 0.2, next - r.time - 0.08))
            val total = s.sumOf { it + 0.35 }
            var sum = 0.0
            val starts = DoubleArray(n) { k -> (r.time + length * sum / total).also { sum += s[k] + 0.35 } }
            LyricLine(r.time, r.words, starts, r.time + length)
        }
    }

    private fun taggedStarts(r: RawLine, s: List<Int>, rate: Double): DoubleArray {
        val n = r.words.size
        val st = arrayOfNulls<Double>(n)
        for (i in 0 until n) st[i] = r.tags.getOrNull(i)
        if (st[0] == null) st[0] = r.time
        var k = 1
        while (k < n) {
            if (st[k] != null) {
                k++
                continue
            }
            var j = k
            while (j < n && st[j] == null) j++
            val a = st[k - 1] ?: r.time
            val b = if (j < n) st[j] else null
            if (b != null) {
                val total = (k - 1 until j).sumOf { s[it] + 0.35 }
                var sum = 0.0
                for (m in k until j) {
                    sum += s[m - 1] + 0.35
                    st[m] = a + (b - a) * sum / total
                }
            } else {
                var at = a
                for (m in k until n) {
                    at += s[m - 1] * rate + 0.05
                    st[m] = at
                }
            }
            k = j
        }
        var prev = Double.NEGATIVE_INFINITY
        return DoubleArray(n) { i -> max(st[i] ?: prev, prev).also { prev = it } }
    }

    fun plainRows(text: String): List<String> =
        text.take(MAX_TEXT).lineSequence().map { it.take(MAX_ROW).trim() }.filter { it.isNotEmpty() && !wholeTag.matches(it) }.take(MAX_ROWS).toList()

    fun plain(text: String, duration: Double): List<LyricLine> {
        val rows = plainRows(text).map(::split)
        if (rows.isEmpty()) return emptyList()
        val weights = rows.map { r -> 4.0 + r.sumOf(::syllables) }
        val total = weights.sum()
        val start = if (duration > 0) min(15.0, duration * 0.07) else 8.0
        val finish = if (duration > 0) duration - min(12.0, duration * 0.06) else start + rows.size * 3.2
        var at = start
        return rows.mapIndexed { i, words ->
            val from = at
            at += (finish - start) * weights[i] / total
            LyricLine(from, words, DoubleArray(words.size) { from }, at, approximate = true)
        }
    }

    fun hasWords(lrc: String): Boolean = wordTag.containsMatchIn(lrc)
}
