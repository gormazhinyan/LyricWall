package app.lyricwall

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.util.concurrent.Executors
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

enum class Status { IDLE, SEARCHING, READY, MISSING, OFFLINE, INSTRUMENTAL }

class Lyrics(
    val lines: List<LyricLine>,
    val status: Status,
    val source: Source? = null,
    val approximate: Boolean = false,
    val exactWords: Boolean = false,
)

class Scene(val track: Track?, val lyrics: Lyrics, val art: Art)

@SuppressLint("StaticFieldLeak")
object Engine {
    interface Watcher { fun changed() }

    private lateinit var app: Context
    private lateinit var library: Library
    private val main = Handler(Looper.getMainLooper())
    private val seekers = Executors.newFixedThreadPool(2) { Thread(it, "lyrics").apply { priority = Thread.MIN_PRIORITY + 2 } }
    private val painter = Executors.newSingleThreadExecutor { Thread(it, "art").apply { priority = Thread.MIN_PRIORITY + 2 } }
    private val loaders = ThreadPoolExecutor(0, 3, 10, TimeUnit.SECONDS, SynchronousQueue(), { Thread(it, "cover").apply { isDaemon = true } }, ThreadPoolExecutor.DiscardPolicy())
    val shaper = Executors.newSingleThreadExecutor { Thread(it, "layout") }

    private val nothing = Lyrics(emptyList(), Status.IDLE)
    @Volatile lateinit var scene: Scene
        private set
    @Volatile var clock = SongClock.STOPPED
        private set
    @Volatile private var ticket = 0
    @Volatile private var artTicket = 0

    private val watchers = LinkedHashSet<Watcher>()
    private var loadedKey: String? = null
    private var tries = 0

    var modest = false
        private set
    private var largest = 640

    val now: Double get() = SystemClock.uptimeMillis() / 1000.0

    fun init(context: Context) {
        app = context.applicationContext
        library = Library(app)
        scene = Scene(null, nothing, ArtMaker.without(null))
        val memory = app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        modest = memory.isLowRamDevice || memory.memoryClass <= 128 || Runtime.getRuntime().availableProcessors() <= 4 || Build.VERSION.SDK_INT < 24
        val screen = app.resources.displayMetrics
        largest = (minOf(screen.widthPixels, screen.heightPixels) * 0.7f).toInt().coerceIn(360, 900)
        NowPlaying.init(app)
    }

    fun watch(w: Watcher) {
        val first = watchers.isEmpty()
        watchers.add(w)
        if (first) {
            NowPlaying.start()
            load(false)
        }
    }

    fun unwatch(w: Watcher) {
        watchers.remove(w)
        if (watchers.isEmpty()) {
            NowPlaying.stop()
            main.removeCallbacksAndMessages(RETRY)
        }
    }

    fun poke() {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            main.post { poke() }
            return
        }
        for (w in watchers.toTypedArray()) w.changed()
    }

    fun song(t: Track?) {
        val old = scene.track
        if (t == old) return
        val same = t != null && old != null && t.key == old.key
        if (same && (t!!.duration <= 0 || LyricsFinder.close(t.duration, old!!.duration) && old.duration > 0)) return
        if (!same) {
            artTicket++
            clock = SongClock.STOPPED
        }
        ticket++
        loadedKey = null
        scene = Scene(t, if (same) scene.lyrics else Lyrics(emptyList(), if (t == null) Status.IDLE else Status.SEARCHING), if (same) scene.art else ArtMaker.without(t))
        poke()
        load(false)
    }

    fun time(position: Double, at: Double, speed: Double, playing: Boolean, sameSong: Boolean) {
        clock = clock.moved(position, at, speed, playing, now, sameSong)
        poke()
    }

    fun cover(bitmap: Bitmap) {
        val t = scene.track ?: return
        val mark = artTicket
        painter.execute {
            val signature = ArtMaker.signature(bitmap)
            if (mark != artTicket || signature == scene.art.signature) return@execute
            val art = runCatching { ArtMaker.from(bitmap, signature, largest) }.getOrNull() ?: return@execute
            main.post {
                if (mark == artTicket && scene.track?.key == t.key) {
                    scene = Scene(scene.track, scene.lyrics, art)
                    poke()
                }
            }
        }
    }

    private var askedLink: String? = null
    private var linkArt: Pair<String, Art>? = null

    fun hasCover(link: String) = linkArt?.let { it.first == link && scene.art === it.second } == true

    fun cover(link: String) {
        linkArt?.let {
            if (it.first == link) {
                artTicket++
                scene = Scene(scene.track, scene.lyrics, it.second)
                poke()
                return
            }
        }
        if (askedLink == link) return
        askedLink = link
        val key = scene.track?.key
        loaders.execute {
            val image = listOf(CoverLink.larger(link), link).distinct().firstNotNullOfOrNull { runCatching { load(it) }.getOrNull() }
            val art = image?.let { runCatching { ArtMaker.from(it, ArtMaker.signature(it), largest) }.getOrNull() }
            main.post {
                if (askedLink == link) askedLink = null
                if (art == null || scene.track?.key != key) return@post
                linkArt = link to art
                artTicket++
                scene = Scene(scene.track, scene.lyrics, art)
                poke()
            }
        }
    }

    private fun load(address: String): Bitmap? {
        val data = (if (address.startsWith("https://") || address.startsWith("http://")) Net.bytes(address)
        else app.contentResolver.openInputStream(Uri.parse(address))?.use(Net::read)) ?: return null
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, size)
        if (size.outWidth <= 0 || size.outHeight <= 0) return null
        var step = 1
        while (minOf(size.outWidth, size.outHeight) / (step * 2) >= largest || size.outWidth.toLong() * size.outHeight / step / step > 4_000_000) step *= 2
        return BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inSampleSize = step })
    }

    private val RETRY = Any()

    private fun load(fresh: Boolean) {
        val t = scene.track ?: return
        if (watchers.isEmpty() || !fresh && loadedKey == t.key) return
        loadedKey = t.key
        val mark = ++ticket
        main.removeCallbacksAndMessages(RETRY)
        seekers.execute {
            fun current() = mark == ticket
            if (!current()) return@execute
            library.own(t)?.let {
                if (show(mark, it, t)) return@execute
                library.setOwn(t, null)
            }
            if (fresh) library.forget(t)
            val known = library.read(t)?.takeIf { stored -> show(mark, stored, t).also { if (!it) library.forget(t) } }
            if (known != null) {
                if (!known.isStale()) return@execute
            } else Thread.sleep(250)
            if (!current()) return@execute
            val found = runCatching { LyricsFinder(::current, Net::text).find(t) }.getOrElse { LyricsFinder.Found(null, false) }
            if (!current()) return@execute
            val lyrics = found.lyrics?.takeIf { lines(it, t) != null }
            if (lyrics != null) {
                if (known?.kind == Kind.SYNCED && !lyrics.hasWords) return@execute
                if (t.duration > 0) library.write(t, lyrics)
                show(mark, lyrics, t)
            } else if (known == null) {
                main.post {
                    if (mark != ticket) return@post
                    publish(Lyrics(emptyList(), if (found.offline) Status.OFFLINE else Status.MISSING))
                    if (found.offline) retry(mark)
                }
            }
        }
    }

    private fun retry(mark: Int) {
        tries = minOf(tries + 1, 6)
        val wait = SystemClock.uptimeMillis() + 5000L * tries
        main.postAtTime({
            if (mark == ticket && watchers.isNotEmpty()) {
                loadedKey = null
                load(false)
            }
        }, RETRY, wait)
    }

    private fun lines(s: Stored, t: Track): List<LyricLine>? = runCatching {
        when (s.kind) {
            Kind.SYNCED -> LyricText.build(LyricText.parse(s.text))
            Kind.PLAIN -> LyricText.plain(s.text, t.duration)
            Kind.INSTRUMENTAL -> emptyList()
        }
    }.getOrNull()

    private fun show(mark: Int, s: Stored, t: Track): Boolean {
        val lines = lines(s, t) ?: return false
        val status = if (s.kind == Kind.INSTRUMENTAL) Status.INSTRUMENTAL else if (lines.isEmpty()) Status.MISSING else Status.READY
        main.post {
            if (mark != ticket) return@post
            tries = 0
            publish(Lyrics(lines, status, s.source, s.kind == Kind.PLAIN, s.hasWords))
        }
        return true
    }

    private fun publish(lyrics: Lyrics) {
        scene = Scene(scene.track, lyrics, scene.art)
        poke()
    }

    fun again() {
        val t = scene.track ?: return
        seekers.execute { library.setOwn(t, null) }
        publish(Lyrics(emptyList(), Status.SEARCHING))
        load(true)
    }

    fun add(data: ByteArray): Boolean {
        val t = scene.track ?: return false
        val lyrics = Library.parse(data, t.duration) ?: return false
        val mark = ++ticket
        loadedKey = t.key
        seekers.execute {
            if (show(mark, lyrics, t)) library.setOwn(t, lyrics)
        }
        return true
    }
}
