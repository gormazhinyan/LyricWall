package app.lyricwall.car

import android.content.Context
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import android.os.Process
import android.util.Log
import android.view.Choreographer
import android.view.Surface
import app.lyricwall.Engine
import app.lyricwall.Pace
import app.lyricwall.Prefs
import app.lyricwall.Quality
import app.lyricwall.Stage
import app.lyricwall.Tier
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class CarLoop(context: Context, private val stuck: (Int) -> Unit) : Choreographer.FrameCallback {
    private val thread = HandlerThread("car", Process.THREAD_PRIORITY_DISPLAY).apply { start() }
    private val handler = Handler(thread.looper)
    private val stage = Stage(context, true) { wake() }
    private val start = if (Engine.modest) Tier.LIGHT else Tier.BALANCED
    private val pace = Pace(start)
    private val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager

    private var surface: Surface? = null
    private var trusted = false
    private var refusals = 0
    private var width = 0
    private var height = 0
    private var dpi = 160
    private val seen = Rect()
    private val steady = Rect()
    private var running = false
    private var waiting = false
    private var checked = 0L
    private var hot = false
    private var frames = 0
    private var countedAt = 0L

    fun wake() {
        handler.post(::plan)
    }

    private fun plan() {
        if (!running || waiting || surface == null) return
        waiting = true
        Choreographer.getInstance().postFrameCallback(this)
    }

    fun run(on: Boolean) {
        handler.post {
            running = on
            pace.rest()
            stage.pause()
            if (!on) {
                waiting = false
                Choreographer.getInstance().removeFrameCallback(this)
            } else plan()
        }
    }

    fun surface(next: Surface?, w: Int, h: Int, density: Int) {
        val done = CountDownLatch(1)
        handler.post {
            val old = surface
            if (old != null && old !== next) old.release()
            if (old !== next) trusted = false
            surface = next
            if (next != null) {
                width = w
                height = h
                dpi = if (density > 0) density else 160
                place()
            }
            done.countDown()
        }
        if (next == null) done.await(700, TimeUnit.MILLISECONDS)
    }

    fun visible(area: Rect) {
        val copy = Rect(area)
        handler.post {
            seen.set(copy)
            place()
        }
    }

    fun stable(area: Rect) {
        val copy = Rect(area)
        handler.post {
            steady.set(copy)
            place()
        }
    }

    private fun place() {
        if (width <= 0 || height <= 0) return
        val whole = width.toLong() * height
        fun share(r: Rect) = r.width().coerceAtLeast(0).toLong() * r.height().coerceAtLeast(0) * 100 / whole
        val area = if (share(seen) >= 35) seen else if (share(steady) >= 35) steady else Rect(0, 0, width, height)
        stage.resize(width, height, area, dpi / 160f)
        plan()
    }

    private fun claim(target: Surface): Boolean {
        trusted = Build.VERSION.SDK_INT < 23 || SurfaceCheck.isFree(target)
        if (trusted) {
            if (refusals > 0) Log.i("LyricWall", "car surface is free after $refusals tries")
            refusals = 0
            return true
        }
        waiting = false
        refusals++
        if (refusals == 1) Log.w("LyricWall", "car surface is busy")
        stuck(refusals)
        handler.postDelayed(::plan, 400)
        return false
    }

    private fun heat(nanos: Long) {
        if (Build.VERSION.SDK_INT < 29 || nanos - checked < 5_000_000_000L) return
        checked = nanos
        val now = power.currentThermalStatus >= PowerManager.THERMAL_STATUS_MODERATE
        if (now == hot) return
        hot = now
        pace.use(if (hot) Tier.LIGHT else start)
    }

    override fun doFrame(nanos: Long) {
        val target = surface
        if (!running || target == null || !target.isValid) {
            waiting = false
            return
        }
        if (!trusted && !claim(target)) return
        if (!pace.due(nanos)) {
            Choreographer.getInstance().postFrameCallback(this)
            return
        }
        waiting = false
        heat(nanos)
        if (!hot) when (Prefs.quality) {
            Quality.AUTO -> {}
            Quality.SMOOTH -> pace.use(Tier.SMOOTH)
            Quality.LIGHT -> pace.use(Tier.LIGHT)
        }
        if (pace.frame(nanos, Prefs.quality == Quality.AUTO && !hot)) Log.i("LyricWall", "car ${width}x$height ${pace.tier}")
        val more = try {
            val canvas = if (Build.VERSION.SDK_INT >= 23) target.lockHardwareCanvas() else target.lockCanvas(null)
            try {
                stage.draw(canvas, nanos, pace.tier)
            } finally {
                target.unlockCanvasAndPost(canvas)
            }
        } catch (e: RuntimeException) {
            Log.w("LyricWall", "car frame: ${e.javaClass.simpleName}")
            handler.postDelayed(::plan, 500)
            return
        }
        count(nanos)
        if (more) plan() else {
            stage.pause()
            pace.rest()
        }
    }

    private fun count(nanos: Long) {
        if (!Log.isLoggable("LyricWall", Log.DEBUG)) return
        frames++
        val passed = nanos - countedAt
        if (passed < 5_000_000_000L) return
        if (countedAt > 0) Log.d("LyricWall", "car ${width}x$height ${pace.tier} ${frames * 10_000_000_000L / passed / 10.0} fps")
        frames = 0
        countedAt = nanos
    }

    fun quit() {
        run(false)
        thread.quitSafely()
    }
}
