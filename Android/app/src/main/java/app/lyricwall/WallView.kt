package app.lyricwall

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Rect
import android.util.Log
import android.view.Choreographer
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.View

@SuppressLint("ViewConstructor")
class WallView(context: Context, private val tapped: () -> Unit) : View(context), Choreographer.FrameCallback, Engine.Watcher {
    private val stage = Stage(context, false) { postInvalidateOnAnimation() }
    private val pace = Pace(if (Engine.modest) Tier.BALANCED else Tier.SMOOTH)
    private val inner = Rect()
    private val margins = Rect()
    private var waiting = false
    private var running = false
    private var frame = 0L

    private val gestures = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(e: MotionEvent) = true

        override fun onScroll(a: MotionEvent?, b: MotionEvent, dx: Float, dy: Float): Boolean {
            stage.drag(dy)
            wake()
            return true
        }

        override fun onFling(a: MotionEvent?, b: MotionEvent, vx: Float, vy: Float): Boolean {
            stage.release(-vy)
            wake()
            return true
        }

        override fun onSingleTapUp(e: MotionEvent): Boolean {
            if (stage.isBrowsing) {
                stage.lineAt(e.x, e.y)?.let { NowPlaying.seek(it.time - Prefs.offset) }
                stage.backToSong()
                wake()
            } else tapped()
            return true
        }
    })

    fun margins(left: Int, top: Int, right: Int, bottom: Int) {
        margins.set(left, top, right, bottom)
        place()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) = place()

    private fun place() {
        if (width == 0 || height == 0) return
        inner.set(margins.left, margins.top, width - margins.right, height - margins.bottom)
        stage.resize(width, height, inner)
        wake()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        val used = gestures.onTouchEvent(event)
        if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) {
            if (!used) stage.release(0f)
            wake()
        }
        return true
    }

    override fun changed() = wake()

    fun start() {
        running = true
        @Suppress("DEPRECATION")
        val rate = display?.refreshRate ?: 60f
        pace.period = (1e9 / rate).toLong()
        pace.rest()
        stage.pause()
        wake()
    }

    fun stop() {
        running = false
        waiting = false
        Choreographer.getInstance().removeFrameCallback(this)
    }

    fun wake() {
        if (!running || waiting) return
        waiting = true
        Choreographer.getInstance().postFrameCallback(this)
    }

    override fun doFrame(nanos: Long) {
        if (!running) return
        if (!pace.due(nanos)) {
            Choreographer.getInstance().postFrameCallback(this)
            return
        }
        waiting = false
        frame = nanos
        when (Prefs.quality) {
            Quality.AUTO -> {}
            Quality.SMOOTH -> pace.use(Tier.SMOOTH)
            Quality.LIGHT -> pace.use(Tier.LIGHT)
        }
        if (pace.frame(nanos, Prefs.quality == Quality.AUTO)) Log.i("LyricWall", "wall ${width}x$height ${pace.tier}")
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        if (frame == 0L) frame = System.nanoTime()
        if (stage.draw(canvas, frame, pace.tier)) wake() else {
            stage.pause()
            pace.rest()
        }
    }

    val tier: Tier get() = pace.tier
}
