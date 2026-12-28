package app.lyricwall

import org.json.JSONTokener
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToLong

object WordSync {
    class Word(var text: String = "", var start: Double? = null)
    class Line(var text: String = "", var start: Double? = null, var end: Double? = null, val words: ArrayList<Word> = ArrayList())

    private const val LONGEST = 86_400_000.0

    fun lrc(file: String): String? {
        val lines = parse(file)
        if (lines.count { it.words.size > 1 } < 4) return null
        val out = StringBuilder()
        for (line in lines) {
            val start = line.start ?: return null
            if (out.isNotEmpty()) out.append('\n')
            out.append('[').append(stamp(start)).append(']')
            val timed = line.words.isNotEmpty() && line.words.all { it.start != null }
            if (timed && LyricText.normalize(line.words.joinToString("") { it.text }) == LyricText.normalize(line.text)) {
                for (w in line.words) out.append('<').append(stamp(w.start ?: start)).append('>').append(w.text)
                val end = line.end
                if (end != null && end > (line.words.last().start ?: start)) out.append(" <").append(stamp(end)).append('>')
            } else out.append(line.text)
        }
        return out.toString()
    }

    private fun time(value: String): Double? = value.toDoubleOrNull()?.takeIf { it.isFinite() && it >= 0 && it <= LONGEST }

    fun stamp(ms: Double): String {
        val total = if (ms.isFinite()) ms.coerceIn(0.0, LONGEST).roundToLong() else 0
        return String.format(Locale.ROOT, "%02d:%02d.%03d", total / 60_000, total / 1000 % 60, total % 1000)
    }

    fun parse(file: String): List<Line> {
        val lines = ArrayList<Line>()
        var inside = false
        var inWords = false
        for (raw in file.lineSequence()) {
            if (lines.size > 2_000) break
            var body = raw.trimStart(' ')
            val indent = raw.length - body.length
            if (indent == 0 && body.isNotEmpty() && !body.startsWith("-")) {
                inside = body.startsWith("lines:")
                continue
            }
            if (!inside || body.isEmpty()) continue
            if (body.startsWith("- ")) {
                body = body.substring(2)
                if (indent == 0) {
                    lines.add(Line())
                    inWords = false
                } else if (inWords) lines.lastOrNull()?.words?.let { if (it.size < 200) it.add(Word()) }
            }
            val line = lines.lastOrNull() ?: continue
            val colon = body.indexOf(':')
            if (colon < 0) continue
            val key = body.substring(0, colon)
            val value = body.substring(colon + 1).trimStart(' ')
            val word = line.words.lastOrNull()
            if (key == "words") inWords = true
            else if (inWords && indent >= 2 && word != null) {
                if (key == "text") word.text = scalar(value)
                if (key == "start_ms") word.start = time(value)
            } else {
                if (key == "text") line.text = scalar(value)
                if (key == "start_ms") line.start = time(value)
                if (key == "end_ms") line.end = time(value)
            }
        }
        return lines
    }

    private fun scalar(value: String): String {
        if (value.length < 2 || value.first() != value.last()) return value
        val inner = value.substring(1, value.length - 1)
        return when (value.first()) {
            '\'' -> inner.replace("''", "'")
            '"' -> runCatching { JSONTokener(value).nextValue() as? String }.getOrNull() ?: inner
            else -> value
        }
    }

    fun shift(words: String, lines: String): Double? {
        fun starts(s: String) = LyricText.parse(s).map { LyricText.normalize(it.words.joinToString("")) to it.time }.filter { it.first.isNotEmpty() }
        var left = starts(words)
        val base = starts(lines)
        val gaps = ArrayList<Double>()
        for ((text, time) in base) {
            val i = left.indexOfFirst { it.first == text }
            if (i < 0) continue
            gaps.add(time - left[i].second)
            left = left.subList(i + 1, left.size)
        }
        if (gaps.size < 5 || gaps.size * 2 < base.size) return null
        val middle = gaps.sorted()[gaps.size / 2]
        val spread = gaps.map { abs(it - middle) }.sorted()[gaps.size * 3 / 4]
        return if (spread <= 0.6 && abs(middle) <= 5) middle else null
    }

    fun moved(lrc: String, seconds: Double): String =
        if (abs(seconds) < 0.05) lrc else "[offset:${(-seconds * 1000).roundToLong()}]\n$lrc"
}
