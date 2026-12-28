package app.lyricwall

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class Art(val cover: Bitmap?, val plain: Bitmap?, val backdrop: Bitmap, val accent: Int, val signature: Long)

object ArtMaker {
    private const val SMALL = 40
    private const val WIDE = 160

    private fun readable(b: Bitmap): Bitmap? =
        if (b.isRecycled) null
        else if (b.config == Bitmap.Config.ARGB_8888 || b.config == Bitmap.Config.RGB_565) b
        else runCatching { b.copy(Bitmap.Config.ARGB_8888, false) }.getOrNull()

    private fun square(source: Bitmap, side: Int): Bitmap {
        val out = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val edge = min(source.width, source.height)
        val x = (source.width - edge) / 2
        val y = (source.height - edge) / 2
        var from = source
        var part = Rect(x, y, x + edge, y + edge)
        while (part.width() > side * 2) {
            val half = part.width() / 2
            val next = Bitmap.createBitmap(half, half, Bitmap.Config.ARGB_8888)
            Canvas(next).drawBitmap(from, part, Rect(0, 0, half, half), Paint(Paint.FILTER_BITMAP_FLAG))
            from = next
            part = Rect(0, 0, half, half)
        }
        Canvas(out).drawBitmap(from, part, Rect(0, 0, side, side), Paint(Paint.FILTER_BITMAP_FLAG))
        return out
    }

    fun signature(source: Bitmap): Long {
        val b = readable(source) ?: return 0
        val tiny = Bitmap.createScaledBitmap(b, 8, 8, true)
        val px = IntArray(64)
        tiny.getPixels(px, 0, 8, 0, 0, 8, 8)
        return px.fold(1125899906842597L) { h, p -> h * 31 + (p and 0xF0F0F0) } xor source.width.toLong()
    }

    fun from(source: Bitmap, signature: Long, largest: Int): Art? {
        val b = readable(source) ?: return null
        val side = min(largest, min(b.width, b.height))
        if (side < 16) return null
        val plain = square(b, side)
        val cover = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        paint.shader = BitmapShader(plain, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        Canvas(cover).drawRoundRect(RectF(0f, 0f, side.toFloat(), side.toFloat()), side * 0.06f, side * 0.06f, paint)
        val px = IntArray(SMALL * SMALL)
        square(plain, SMALL).getPixels(px, 0, SMALL, 0, 0, SMALL, SMALL)
        return Art(cover, plain, backdrop(px), accent(px), signature)
    }

    fun without(t: Track?): Art {
        val seed = (t?.let { it.artist + it.title } ?: "LyricWall").fold(7) { h, c -> h * 31 + c.code }
        val hue = if (t == null) 265f else ((seed ushr 3) % 360).toFloat()
        val hsv = FloatArray(3)
        val px = IntArray(SMALL * SMALL)
        for (y in 0 until SMALL) for (x in 0 until SMALL) {
            val u = x / (SMALL - 1f)
            val v = y / (SMALL - 1f)
            hsv[0] = (hue + 70 * u * (1 - v) + 40 * v) % 360
            hsv[1] = 0.62f
            hsv[2] = 0.30f + 0.45f * (1 - ((u - 0.7f) * (u - 0.7f) + (v - 0.75f) * (v - 0.75f)).coerceAtMost(1f))
            px[y * SMALL + x] = Color.HSVToColor(hsv)
        }
        return Art(null, null, backdrop(px), Color.HSVToColor(floatArrayOf((hue + 30) % 360, 0.4f, 1f)), seed.toLong())
    }

    private fun accent(px: IntArray): Int {
        val hsv = FloatArray(3)
        val weight = FloatArray(12)
        val hue = FloatArray(12)
        val sat = FloatArray(12)
        for (p in px) {
            Color.colorToHSV(p, hsv)
            if (hsv[1] < 0.18f || hsv[2] < 0.15f) continue
            val k = min(11, (hsv[0] / 30).toInt())
            val w = hsv[1] * hsv[2]
            weight[k] += w
            hue[k] += hsv[0] * w
            sat[k] += hsv[1] * w
        }
        val k = weight.indices.maxByOrNull { weight[it] } ?: 0
        if (weight[k] < 4f) return Color.WHITE
        return Color.HSVToColor(floatArrayOf(hue[k] / weight[k], min(0.55f, max(0.3f, sat[k] / weight[k])), 1f))
    }

    private fun backdrop(small: IntArray): Bitmap {
        val r = FloatArray(small.size)
        val g = FloatArray(small.size)
        val b = FloatArray(small.size)
        var light = 0f
        for (i in small.indices) {
            val cr = Color.red(small[i]) / 255f
            val cg = Color.green(small[i]) / 255f
            val cb = Color.blue(small[i]) / 255f
            val y = 0.3f * cr + 0.59f * cg + 0.11f * cb
            r[i] = (y + (cr - y) * 1.35f).coerceIn(0f, 1f)
            g[i] = (y + (cg - y) * 1.35f).coerceIn(0f, 1f)
            b[i] = (y + (cb - y) * 1.35f).coerceIn(0f, 1f)
            light += y
        }
        val scale = min(0.8f, 0.2f / max(0.05f, light / small.size))
        for (c in arrayOf(r, g, b)) repeat(3) { blur(c, SMALL, 4) }
        val big = Array(3) { FloatArray(WIDE * WIDE) }
        for (y in 0 until WIDE) for (x in 0 until WIDE) {
            val fx = x * (SMALL - 1f) / (WIDE - 1)
            val fy = y * (SMALL - 1f) / (WIDE - 1)
            val x0 = min(SMALL - 2, fx.toInt())
            val y0 = min(SMALL - 2, fy.toInt())
            val u = fx - x0
            val v = fy - y0
            val at = y0 * SMALL + x0
            for (k in 0..2) {
                val c = if (k == 0) r else if (k == 1) g else b
                big[k][y * WIDE + x] = (c[at] * (1 - u) + c[at + 1] * u) * (1 - v) + (c[at + SMALL] * (1 - u) + c[at + SMALL + 1] * u) * v
            }
        }
        for (c in big) blur(c, WIDE, 5)
        val noise = java.util.Random(1)
        val out = IntArray(WIDE * WIDE) { i ->
            val grain = noise.nextFloat() - 0.5f
            fun tone(c: Float): Int {
                val v = c * scale
                val soft = if (v > 0.32f) 0.32f + (v - 0.32f) * 0.25f else v
                return (soft * 255 + 4 + grain).roundToInt().coerceIn(0, 255)
            }
            Color.rgb(tone(big[0][i]), tone(big[1][i]), tone(big[2][i]))
        }
        return Bitmap.createBitmap(out, WIDE, WIDE, Bitmap.Config.ARGB_8888)
    }

    private fun blur(c: FloatArray, side: Int, radius: Int) {
        val line = FloatArray(side)
        fun pass(start: Int, step: Int) {
            var sum = 0f
            for (k in -radius..radius) sum += c[start + step * k.coerceIn(0, side - 1)]
            for (i in 0 until side) {
                line[i] = sum / (2 * radius + 1)
                sum += c[start + step * min(side - 1, i + radius + 1)] - c[start + step * max(0, i - radius)]
            }
            for (i in 0 until side) c[start + step * i] = line[i]
        }
        for (i in 0 until side) pass(i * side, 1)
        for (i in 0 until side) pass(i, side)
    }
}
