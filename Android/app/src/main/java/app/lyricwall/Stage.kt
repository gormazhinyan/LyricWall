package app.lyricwall

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.text.TextPaint
import android.text.TextUtils
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

class Stage(context: Context, private val car: Boolean, private val refresh: () -> Unit) {
    private val strings = context.resources
    private var density = context.resources.displayMetrics.density

    private var width = 0
    private var height = 0
    private val safe = Rect()

    private var scene: Scene = Engine.scene
    private var oldArt: Art? = null
    private var artFade = 1f
    private var lyricsFade = 1f
    private var layout: Layout? = null
    @Volatile private var ready: Layout? = null
    private var asked: LayoutKey? = null

    private var offsets = FloatArray(0)
    private var speeds = FloatArray(0)
    private var bases = FloatArray(0)
    private var glows = FloatArray(0)
    private var settled = false

    private val area = RectF()
    private val small = RectF()
    private val large = RectF()
    private val box = RectF()
    private var wide = false
    private var textSize = 40f
    private var focus = 0f
    private var centered = false
    private var showCover = true
    private var headX = 0f
    private var headY = 0f
    private var headWidth = 0f
    private var headCentered = false
    private var bare = 0f
    private var laidLook: Look? = null
    private var laidSize = 0f

    private var last = 0L
    private var drift = 0f

    var browse = 0f
        private set
    private var browsing = false
    private var fling = 0f
    private var browsedAt = 0L

    private val image = Paint(Paint.FILTER_BITMAP_FLAG)
    private val text = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply { typeface = Layout.bold; color = Color.WHITE }
    private val glow = TextPaint(text)
    private val head = TextPaint(text)
    private val sub = TextPaint(text).apply { typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL) }
    private val note = TextPaint(sub)
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val move = Matrix()
    private val sweep = Matrix()
    private var edge = 1f
    private var edgeShader: LinearGradient? = null
    private var shadow: Bitmap? = null
    private val shadowBox = RectF()

    private var headTitle = ""
    private var headArtist = ""
    private var headFor: Track? = null
    private var headFitted = 0f
    private var message = emptyArray<String>()
    private var messageFor: Status? = null
    private var messageAllowed = false
    private var messageWidth = 0f

    fun resize(w: Int, h: Int, inner: Rect, scale: Float = density) {
        if (w == width && h == height && inner == safe && scale == density) return
        density = scale
        width = w
        height = h
        safe.set(inner)
        laidLook = null
    }

    private fun arrange(look: Look) {
        laidLook = look
        laidSize = Prefs.size
        val w = safe.width().toFloat()
        val h = safe.height().toFloat()
        wide = w > h * if (car) 1.45f else 1.15f
        val unit = min(w, h * if (wide) 1.6f else 0.62f)
        showCover = look == Look.COVER
        centered = look != Look.COVER
        val pad = max(unit * 0.045f, 14 * density * if (car) 0.8f else 1f)
        val scale = Prefs.size * if (look == Look.BIG) 1.5f else 1f
        if (wide) {
            textSize = h * (if (car) 0.105f else 0.088f) * scale
            val side = min(h * (if (car) 0.5f else 0.56f), w * 0.32f)
            if (showCover) {
                val x = safe.left + pad * 1.6f
                val block = side + h * 0.17f
                val y = safe.top + (h - block) / 2
                small.set(x, y, x + side, y + side)
                area.set(x + side + pad * 1.6f, safe.top.toFloat(), safe.right - pad, safe.bottom.toFloat())
                headX = x
                headY = y + side + h * 0.028f
                headWidth = side
            } else {
                area.set(safe.left + pad * 2, safe.top.toFloat(), safe.right - pad * 2, safe.bottom.toFloat())
                small.setEmpty()
                headX = safe.left + pad
                headWidth = 0f
            }
            headCentered = false
            head.textSize = h * 0.05f
            sub.textSize = h * 0.04f
            large.set(small)
        } else {
            textSize = min(w * 0.082f, h * if (h < w * 1.2f) 0.1f else 0.06f) * scale
            val side = min(w * 0.17f, h * 0.14f)
            val x = safe.left + pad
            val y = safe.top + pad * 0.8f
            small.set(x, y, x + side, y + side)
            head.textSize = side * 0.29f
            sub.textSize = side * 0.24f
            headX = x + side + pad * 0.7f
            headY = y + side * 0.14f
            headWidth = safe.right - pad - headX
            area.set(x, if (showCover) y + side + pad * 0.6f else safe.top.toFloat(), safe.right - pad, safe.bottom - if (showCover) 22 * density else 0f)
            val big = min(w * 0.68f, h * 0.42f)
            large.set(safe.exactCenterX() - big / 2, safe.top + h * 0.16f, safe.exactCenterX() + big / 2, safe.top + h * 0.16f + big)
        }
        text.textSize = textSize
        glow.textSize = textSize
        note.textSize = min(textSize * 0.62f, unit * 0.055f)
        focus = if (wide || centered) 0.46f else 0.24f
        edge = textSize * 0.9f
        edgeShader = LinearGradient(0f, 0f, edge, 0f, Color.WHITE, 0x00FFFFFF, Shader.TileMode.CLAMP)
        glow.shader = edgeShader
        headFor = null
        messageFor = null
        asked = null
        settled = false
    }

    private fun approach(value: Float, target: Float, rate: Float, dt: Float): Float {
        val next = target + (value - target) * exp(-rate * dt)
        return if (abs(next - target) < 0.003f) target else next
    }

    fun draw(canvas: Canvas, nanos: Long, tier: Tier): Boolean {
        if (safe.isEmpty) return false
        val dt = if (last == 0L) 0f else ((nanos - last) / 1e9f).coerceIn(0f, 0.1f)
        last = nanos
        val look = if (car) Prefs.carLook else Prefs.look
        if (laidLook != look || laidSize != Prefs.size) arrange(look)
        swap(Engine.scene)

        val clock = Engine.clock
        val playing = clock.playing
        var busy = false

        if (artFade < 1f) {
            artFade = min(1f, artFade + dt / 0.7f)
            if (artFade >= 1f) oldArt = null
            busy = true
        }
        val live = Prefs.backdrop == Backdrop.LIVE && tier != Tier.LIGHT
        if (live && playing) drift += dt
        drawBackdrop(canvas, live, tier)

        val lyrics = scene.lyrics
        val hasLines = lyrics.lines.isNotEmpty()
        val bareTarget = if (hasLines || lyrics.status == Status.SEARCHING && bare < 0.5f) 0f else 1f
        val nextBare = approach(bare, bareTarget, 7f, dt)
        if (nextBare != bare) busy = true
        bare = nextBare

        val pos = clock.position(nanos / 1e9) + if (car) Prefs.carOffset else Prefs.offset
        if (hasLines) {
            pickLayout(lyrics)
            if (lyricsFade < 1f && layout != null) {
                lyricsFade = min(1f, lyricsFade + dt / 0.45f)
                busy = true
            }
            if (drawLines(canvas, lyrics, pos, dt)) busy = true
        } else drawMessage(canvas, lyrics.status)
        if (showCover) drawHead(canvas, clock.position(nanos / 1e9))
        return busy || playing && (live || hasLines || showCover)
    }

    private fun swap(next: Scene) {
        if (next === scene) return
        if (next.art !== scene.art) {
            oldArt = scene.art
            artFade = 0f
        }
        if (next.lyrics !== scene.lyrics) {
            layout = null
            asked = null
            lyricsFade = 0f
            settled = false
            stopBrowsing()
        }
        scene = next
    }

    private fun drawBackdrop(c: Canvas, live: Boolean, tier: Tier) {
        if (Prefs.backdrop == Backdrop.BLACK) {
            c.drawColor(Color.BLACK)
            return
        }
        val old = oldArt
        if (old != null && artFade < 1f) backdrop(c, old.backdrop, 255, live, 0f)
        backdrop(c, scene.art.backdrop, if (old == null) 255 else (artFade * 255).toInt(), live, 0f)
        if (live && tier == Tier.SMOOTH) backdrop(c, scene.art.backdrop, (artFade * 120).toInt(), true, 2.4f)
        if (car) c.drawColor(0x38000000)
    }

    private fun backdrop(c: Canvas, b: Bitmap, alpha: Int, live: Boolean, phase: Float) {
        val side = max(width, height).toFloat()
        val scale = side / b.width * if (live) 1.5f else 1.02f
        move.reset()
        move.postTranslate(-b.width / 2f, -b.height / 2f)
        if (live) {
            move.postRotate(drift * (if (phase > 0) -2.6f else 1.9f) + phase * 57)
            move.postScale(scale, scale)
            val sway = side * 0.055f
            move.postTranslate(sin(drift * 0.17f + phase) * sway, cos(drift * 0.13f + phase) * sway)
        } else move.postScale(scale, scale)
        move.postTranslate(width / 2f, height / 2f)
        image.alpha = alpha
        c.drawBitmap(b, move, image)
        image.alpha = 255
    }

    private fun pickLayout(lyrics: Lyrics) {
        val done = ready
        val wanted = asked
        if (done != null && wanted != null && done !== layout && done.key == wanted) {
            layout = done
            if (offsets.size != done.blocks.size) {
                val n = done.blocks.size
                offsets = FloatArray(n)
                speeds = FloatArray(n)
                bases = FloatArray(n)
                glows = FloatArray(n)
            }
            settled = false
        }
        if (wanted == null || wanted.lyrics !== lyrics) {
            val key = LayoutKey(lyrics, area.width(), textSize)
            asked = key
            if (layout?.key == key) return
            Engine.shaper.execute {
                ready = Layout.make(key)
                refresh()
            }
        }
    }

    private fun drawLines(c: Canvas, lyrics: Lyrics, pos: Double, dt: Float): Boolean {
        val layout = layout ?: return false
        if (layout.key.lyrics !== lyrics) return false
        val lines = lyrics.lines
        val anchor = LyricText.index(lines, pos)
        var active = anchor
        if (anchor >= 0) {
            val next = if (anchor + 1 < lines.size) lines[anchor + 1].time else Double.MAX_VALUE
            if (pos > lines[anchor].end + 1.2 && next - pos > 2) active = -1
        }
        val blocks = layout.blocks
        val center = max(0, anchor)
        val target = blocks[center].top + if (wide || centered) blocks[center].height / 2 else 0f
        val focusY = area.top + area.height() * focus
        var busy = moveBrowse(dt, blocks, target)
        val fade = textSize * 1.3f
        val dim = if (centered && laidLook == Look.BIG) 0.16f else 0.42f

        for (i in blocks.indices) {
            val b = blocks[i]
            val yNow = b.top - offsets[i] + focusY - browse
            val yThen = b.top - target + focusY - browse
            val unseen = (yNow > area.bottom && yThen > area.bottom) || (yNow + b.height < area.top && yThen + b.height < area.top)
            val goal = if (laidLook == Look.BIG && i == center) 0.4f
            else if (i == active) dim
            else if (browsing) 0.6f
            else dim * max(0.45f, 1f - 0.17f * abs(i - center))
            if (!settled || unseen) {
                offsets[i] = target
                speeds[i] = 0f
                bases[i] = goal
                glows[i] = if (i == active) 1f else 0f
                if (unseen) continue
            } else {
                val lag = (i - center + 1).coerceIn(0, 6)
                val w = 11.5f / (1 + 0.13f * lag)
                val x = offsets[i] - target
                val v = speeds[i]
                val e = exp(-w * dt)
                val k = (v + w * x) * dt
                offsets[i] = target + (x + k) * e
                speeds[i] = (v - w * k) * e
                if (abs(offsets[i] - target) < 0.15f && abs(speeds[i]) < 2f) {
                    offsets[i] = target
                    speeds[i] = 0f
                } else busy = true
                bases[i] = approach(bases[i], goal, 8f, dt)
                glows[i] = approach(glows[i], if (i == active) 1f else 0f, if (i == active) 14f else 6f, dt)
                if (bases[i] != goal) busy = true
            }
            val y = b.top - offsets[i] + focusY - browse
            val top = if (wide || !showCover) (y + b.height - area.top) / fade else (y - area.top) / fade + 0.35f
            val bottom = (area.bottom - y) / fade
            val rim = min(1f, max(0f, min(top, bottom))) * lyricsFade
            if (rim <= 0.01f) continue
            if (b.wordless) drawPause(c, lines, i, pos, y, layout.lineHeight, rim)
            else drawBlock(c, layout, b, lines[i], i == active, pos, y, rim, i)
        }
        settled = true
        return busy
    }

    private fun drawBlock(c: Canvas, layout: Layout, b: Block, line: LyricLine, active: Boolean, pos: Double, y: Float, rim: Float, i: Int) {
        val lit = glows[i]
        text.alpha = (255 * bases[i] * rim).toInt()
        val whole = b.backwards || line.approximate || !active
        val progress = if (whole) Float.MAX_VALUE else line.progress(pos).toFloat()
        var row = y + layout.ascent
        for (r in b.rows) {
            val x = if (centered) area.centerX() - r.width / 2 else area.left
            c.drawText(r.text, x, row, text)
            if (lit > 0.01f && progress > r.begins) {
                val reach = if (whole) r.width else r.reach(progress)
                if (reach >= r.width) {
                    text.alpha = (255 * lit * rim).toInt()
                    c.drawText(r.text, x, row, text)
                    text.alpha = (255 * bases[i] * rim).toInt()
                } else {
                    sweep.setTranslate(x - edge + (r.width + edge) * (reach / r.width), 0f)
                    edgeShader?.setLocalMatrix(sweep)
                    glow.shader = edgeShader
                    glow.alpha = (255 * lit * rim).toInt()
                    c.drawText(r.text, x, row, glow)
                }
            }
            row += layout.lineHeight
        }
    }

    private fun drawPause(c: Canvas, lines: List<LyricLine>, i: Int, pos: Double, y: Float, lineHeight: Float, rim: Float) {
        val from = lines[i].time
        val to = if (i + 1 < lines.size) lines[i + 1].time else return
        if (to - from < 3 || pos < from || pos > to) return
        val part = ((pos - from) / (to - from)).toFloat() * 3
        val size = textSize * 0.13f
        val step = size * 3.4f
        val x = if (centered) area.centerX() - step else area.left + size
        val ends = min(1f, min(((pos - from) / 0.4).toFloat(), ((to - pos) / 0.4).toFloat()))
        fill.color = Color.WHITE
        for (k in 0..2) {
            fill.alpha = (255 * rim * ends * (0.3f + 0.7f * (part - k).coerceIn(0f, 1f))).toInt()
            c.drawCircle(x + step * k, y + lineHeight / 2, size, fill)
        }
    }

    private fun drawHead(c: Canvas, pos: Double) {
        val t = scene.track ?: return
        val m = if (wide) 0f else bare
        val cover = scene.art.cover
        box.set(
            small.left + (large.left - small.left) * m, small.top + (large.top - small.top) * m,
            small.right + (large.right - small.right) * m, small.bottom + (large.bottom - small.bottom) * m,
        )
        if (cover != null) {
            val old = oldArt?.cover
            drawShadow(c)
            if (old != null && artFade < 1f) c.drawBitmap(old, null, box, image)
            image.alpha = (255 * artFade).toInt()
            c.drawBitmap(cover, null, box, image)
            image.alpha = 255
        } else drawNoCover(c)
        if (headFor != t || headFitted != headWidth) {
            headFor = t
            headFitted = headWidth
            headTitle = TextUtils.ellipsize(t.title, head, headWidth, TextUtils.TruncateAt.END).toString()
            headArtist = TextUtils.ellipsize(t.artist, sub, headWidth, TextUtils.TruncateAt.END).toString()
        }
        if (m < 0.98f) {
            head.alpha = (255 * (1 - m)).toInt()
            sub.alpha = (165 * (1 - m)).toInt()
            var y = headY - head.fontMetricsInt.ascent * 0.86f
            c.drawText(headTitle, headX, y, head)
            y += sub.textSize * 1.35f
            c.drawText(headArtist, headX, y, sub)
            if (wide) bar(c, headX, y + sub.textSize * 0.9f, headWidth, pos, t.duration, 1f)
        }
        if (m > 0.02f) {
            head.alpha = (255 * m).toInt()
            sub.alpha = (165 * m).toInt()
            val y = large.bottom + head.textSize * 2.1f
            c.drawText(headTitle, safe.exactCenterX() - head.measureText(headTitle) / 2, y, head)
            c.drawText(headArtist, safe.exactCenterX() - sub.measureText(headArtist) / 2, y + sub.textSize * 1.5f, sub)
        }
        if (!wide) bar(c, small.left, safe.bottom - 14 * density, area.width(), pos, t.duration, 0.6f)
    }

    private fun drawNoCover(c: Canvas) {
        fill.color = Color.WHITE
        fill.alpha = 26
        c.drawRoundRect(box, box.width() * 0.06f, box.width() * 0.06f, fill)
        fill.color = scene.art.accent
        val s = box.width()
        fill.alpha = 210
        c.drawCircle(box.left + s * 0.40f, box.top + s * 0.68f, s * 0.095f, fill)
        c.drawRect(box.left + s * 0.455f, box.top + s * 0.30f, box.left + s * 0.495f, box.top + s * 0.68f, fill)
        c.drawRect(box.left + s * 0.455f, box.top + s * 0.27f, box.left + s * 0.66f, box.top + s * 0.36f, fill)
    }

    private fun drawShadow(c: Canvas) {
        val b = shadow ?: Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888).also {
            val p = Paint(Paint.ANTI_ALIAS_FLAG)
            p.color = Color.BLACK
            p.maskFilter = BlurMaskFilter(9f, BlurMaskFilter.Blur.NORMAL)
            Canvas(it).drawRoundRect(RectF(14f, 14f, 50f, 50f), 3f, 3f, p)
            shadow = it
        }
        val grow = box.width() * 14f / 36f
        shadowBox.set(box.left - grow, box.top - grow + box.height() * 0.04f, box.right + grow, box.bottom + grow + box.height() * 0.04f)
        image.alpha = 130
        c.drawBitmap(b, null, shadowBox, image)
        image.alpha = 255
    }

    private fun bar(c: Canvas, x: Float, y: Float, w: Float, pos: Double, duration: Double, strength: Float) {
        if (duration <= 0) return
        val h = max(3f, (if (car) 2f else 3f) * density)
        fill.color = Color.WHITE
        fill.alpha = (60 * strength).toInt()
        box.set(x, y, x + w, y + h)
        c.drawRoundRect(box, h / 2, h / 2, fill)
        fill.alpha = (235 * strength).toInt()
        box.right = x + max(h, w * (pos / duration).toFloat().coerceIn(0f, 1f))
        c.drawRoundRect(box, h / 2, h / 2, fill)
    }

    private fun drawMessage(c: Canvas, status: Status) {
        val allowed = scene.track != null || NowPlaying.allowed
        val space = if (wide && showCover && scene.track != null) area.width() else safe.width() * 0.84f
        if (messageFor != status || messageAllowed != allowed || messageWidth != space) {
            messageFor = status
            messageAllowed = allowed
            messageWidth = space
            val id = when (status) {
                Status.IDLE -> if (allowed) R.string.play_something else if (car) R.string.allow_on_phone else 0
                Status.SEARCHING -> R.string.searching
                Status.MISSING -> R.string.missing
                Status.OFFLINE -> R.string.offline
                Status.INSTRUMENTAL -> R.string.instrumental
                Status.READY -> 0
            }
            message = if (id == 0) emptyArray() else wrap(strings.getString(id), note, space)
        }
        if (message.isEmpty()) return
        note.color = Color.WHITE
        note.alpha = 190
        val step = note.textSize * 1.35f
        val left = wide && showCover && scene.track != null
        var y = if (left || scene.track == null || !showCover) safe.exactCenterY() - step * (message.size - 1) / 2 + note.textSize * 0.35f
        else if (wide || bare < 0.5f) safe.exactCenterY() else large.bottom + head.textSize * 2.1f + sub.textSize * 1.5f + step * 1.9f
        for (s in message) {
            c.drawText(s, if (left) area.left else safe.exactCenterX() - note.measureText(s) / 2, y, note)
            y += step
        }
    }

    private fun wrap(s: String, p: Paint, space: Float): Array<String> {
        val out = ArrayList<String>()
        var row = ""
        for (w in s.split(' ')) {
            val longer = if (row.isEmpty()) w else "$row $w"
            if (row.isNotEmpty() && p.measureText(longer) > space) {
                out.add(row)
                row = w
            } else row = longer
        }
        if (row.isNotEmpty()) out.add(row)
        return out.toTypedArray()
    }

    private fun moveBrowse(dt: Float, blocks: Array<Block>, target: Float): Boolean {
        if (!browsing) {
            if (browse == 0f) return false
            browse = approach(browse / textSize, 0f, 9f, dt) * textSize
            return true
        }
        browse += fling * dt
        fling *= exp(-3.2f * dt)
        if (abs(fling) < 12f) fling = 0f
        browse = browse.coerceIn(-target, max(0f, blocks.last().top - target))
        if (!held && last - browsedAt > 3_500_000_000L) browsing = false
        return true
    }

    private var held = false

    fun drag(dy: Float) {
        if (layout == null) return
        held = true
        browsing = true
        browse += dy
        fling = 0f
        browsedAt = last
    }

    fun release(speed: Float) {
        if (!browsing) return
        held = false
        fling = speed
        browsedAt = last
    }

    private fun stopBrowsing() {
        browsing = false
        held = false
        fling = 0f
        browse = 0f
    }

    val isBrowsing: Boolean get() = browsing

    fun lineAt(x: Float, y: Float): LyricLine? {
        val layout = layout ?: return null
        if (!area.contains(x, y)) return null
        val focusY = area.top + area.height() * focus
        for (i in layout.blocks.indices) {
            val b = layout.blocks[i]
            val top = b.top - offsets[i] + focusY - browse
            if (y >= top - textSize * 0.3f && y <= top + b.height + textSize * 0.3f && !b.wordless) return scene.lyrics.lines[i]
        }
        return null
    }

    fun backToSong() {
        browsing = false
        held = false
    }

    fun pause() {
        last = 0
    }
}
