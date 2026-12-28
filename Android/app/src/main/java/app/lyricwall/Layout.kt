package app.lyricwall

import android.graphics.Paint
import android.graphics.Typeface
import kotlin.math.max

class Row(val text: String, val width: Float, private val from: FloatArray, private val to: FloatArray, private val x0: FloatArray, private val x1: FloatArray) {
    val begins: Float get() = from.firstOrNull() ?: 0f

    fun reach(progress: Float): Float {
        var x = 0f
        for (i in from.indices) {
            if (progress >= to[i]) x = x1[i]
            else {
                if (progress > from[i]) x = x0[i] + (x1[i] - x0[i]) * (progress - from[i]) / (to[i] - from[i])
                break
            }
        }
        return x
    }
}

class Block(val rows: Array<Row>, val top: Float, val height: Float, val wordless: Boolean, val backwards: Boolean)

class LayoutKey(val lyrics: Lyrics, val width: Float, val size: Float) {
    override fun equals(other: Any?) = other is LayoutKey && other.lyrics === lyrics && other.width == width && other.size == size
    override fun hashCode() = (System.identityHashCode(lyrics) * 31 + width.toInt()) * 31 + size.toInt()
}

class Layout(val key: LayoutKey, val blocks: Array<Block>, val lineHeight: Float, val ascent: Float) {
    companion object {
        val bold: Typeface = Typeface.create("sans-serif", Typeface.BOLD)

        fun make(key: LayoutKey): Layout {
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG)
            paint.typeface = bold
            paint.textSize = key.size
            val metrics = paint.fontMetrics
            val lineHeight = key.size * 1.2f
            val gap = key.size * 0.62f
            var top = 0f
            val blocks = key.lyrics.lines.map { line ->
                val rows = if (line.words.isEmpty()) emptyArray() else rows(line, paint, key.width)
                val height = max(1, rows.size) * lineHeight
                Block(rows, top, height, line.words.isEmpty(), backwards(line.text)).also { top += height + gap }
            }
            val ascent = (lineHeight - (metrics.descent - metrics.ascent)) / 2 - metrics.ascent
            return Layout(key, blocks.toTypedArray(), lineHeight, ascent)
        }

        private fun backwards(s: String) = s.any {
            val d = Character.getDirectionality(it)
            d == Character.DIRECTIONALITY_RIGHT_TO_LEFT || d == Character.DIRECTIONALITY_RIGHT_TO_LEFT_ARABIC
        }

        private class Piece(val text: String, val from: Float, val to: Float)

        private fun rows(line: LyricLine, paint: Paint, width: Float): Array<Row> {
            val rows = ArrayList<Row>()
            val space = paint.measureText(" ")
            val pieces = ArrayList<Piece>()
            var used = 0f

            fun flush() {
                if (pieces.isEmpty()) return
                val text = StringBuilder()
                val n = pieces.size
                val x0 = FloatArray(n)
                val x1 = FloatArray(n)
                pieces.forEachIndexed { i, p ->
                    if (i > 0) text.append(' ')
                    x0[i] = paint.measureText(text.toString())
                    text.append(p.text)
                    x1[i] = paint.measureText(text.toString())
                }
                rows.add(Row(text.toString(), x1[n - 1], FloatArray(n) { pieces[it].from }, FloatArray(n) { pieces[it].to }, x0, x1))
                pieces.clear()
                used = 0f
            }

            line.words.forEachIndexed { i, word ->
                val w = paint.measureText(word)
                if (used > 0 && used + space + w > width) flush()
                if (w <= width) {
                    pieces.add(Piece(word, i.toFloat(), i + 1f))
                    used += w + if (used > 0) space else 0f
                } else {
                    var at = 0
                    while (at < word.length) {
                        val n = max(1, paint.breakText(word, at, word.length, true, width, null))
                        pieces.add(Piece(word.substring(at, at + n), i + at / word.length.toFloat(), i + (at + n) / word.length.toFloat()))
                        at += n
                        if (at < word.length) flush() else used = paint.measureText(pieces.last().text)
                    }
                }
            }
            flush()
            return rows.toTypedArray()
        }
    }
}
