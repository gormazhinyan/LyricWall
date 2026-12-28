package app.lyricwall

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSession
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.service.notification.NotificationListenerService

class SessionWatcher : NotificationListenerService() {
    override fun onListenerConnected() = NowPlaying.refresh()
}

@SuppressLint("StaticFieldLeak")
object NowPlaying {
    private lateinit var app: Context
    private lateinit var sessions: MediaSessionManager
    private lateinit var watcher: ComponentName
    private val main = Handler(Looper.getMainLooper())
    private val held = HashMap<MediaSession.Token, Held>()
    private var chosen: Held? = null
    private var running = false
    private var listening = false
    private var songKey: String? = null

    private class Held(val control: MediaController) : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) = choose()

        override fun onPlaybackStateChanged(state: PlaybackState?) = choose()

        override fun onSessionDestroyed() {
            control.unregisterCallback(this)
            held.values.remove(this)
            if (chosen === this) chosen = null
            choose()
        }

        val playing: Boolean
            get() = when (control.playbackState?.state) {
                PlaybackState.STATE_PLAYING, PlaybackState.STATE_FAST_FORWARDING, PlaybackState.STATE_REWINDING -> true
                else -> false
            }

        val titled: Boolean get() = !title(control.metadata).isNullOrBlank()
    }

    fun init(context: Context) {
        app = context
        sessions = context.getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
        watcher = ComponentName(context, SessionWatcher::class.java)
    }

    val allowed: Boolean
        get() = Settings.Secure.getString(app.contentResolver, "enabled_notification_listeners").orEmpty()
            .split(':').any { ComponentName.unflattenFromString(it) == watcher }

    val control: MediaController? get() = chosen?.control

    private val changes = MediaSessionManager.OnActiveSessionsChangedListener { update(it) }

    fun start() {
        running = true
        val filter = IntentFilter().apply {
            for (name in listOf("com.spotify.music", "com.android.music")) {
                addAction("$name.metadatachanged")
                addAction("$name.metachanged")
                addAction("$name.playbackstatechanged")
                addAction("$name.playstatechanged")
            }
        }
        if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(broadcasts, filter, Context.RECEIVER_EXPORTED)
        else @SuppressLint("UnspecifiedRegisterReceiverFlag") app.registerReceiver(broadcasts, filter)
        refresh()
    }

    fun stop() {
        running = false
        runCatching { app.unregisterReceiver(broadcasts) }
        if (listening) sessions.removeOnActiveSessionsChangedListener(changes)
        listening = false
        for (h in held.values) h.control.unregisterCallback(h)
        held.clear()
        chosen = null
    }

    fun refresh() {
        if (!running) return
        if (Looper.myLooper() != Looper.getMainLooper()) {
            main.post { refresh() }
            return
        }
        try {
            if (!listening) {
                sessions.addOnActiveSessionsChangedListener(changes, watcher, main)
                listening = true
            }
            update(sessions.getActiveSessions(watcher))
        } catch (e: SecurityException) {
            listening = false
            Engine.poke()
        }
    }

    private fun update(list: List<MediaController>?) {
        if (!running) return
        val fresh = list.orEmpty().filter { !it.packageName.contains("lyric") }
        val tokens = fresh.map { it.sessionToken }.toSet()
        held.keys.filter { it !in tokens }.forEach { key -> held.remove(key)?.let { it.control.unregisterCallback(it) } }
        for (c in fresh) if (c.sessionToken !in held) {
            val h = Held(c)
            held[c.sessionToken] = h
            c.registerCallback(h, main)
        }
        if (chosen !in held.values) chosen = null
        order = fresh.map { it.sessionToken }
        choose()
    }

    private var order: List<MediaSession.Token> = emptyList()

    private fun choose() {
        val ranked = order.mapNotNull { held[it] }
        val now = chosen?.takeIf { it.playing && it.titled }
            ?: ranked.firstOrNull { it.playing && it.titled }
            ?: chosen?.takeIf { it.titled }
            ?: ranked.firstOrNull { it.titled }
        chosen = now
        if (now == null) {
            if (!heard) {
                songKey = null
                Engine.song(null)
            }
            return
        }
        heard = false
        publish(now)
    }

    private fun title(m: MediaMetadata?): String? =
        m?.getString(MediaMetadata.METADATA_KEY_TITLE)?.takeIf { it.isNotBlank() } ?: m?.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE)

    private fun publish(h: Held) {
        val m = h.control.metadata ?: return
        val artist = m.getString(MediaMetadata.METADATA_KEY_ARTIST)?.takeIf { it.isNotBlank() }
            ?: m.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST)?.takeIf { it.isNotBlank() }
            ?: m.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE)
        val t = Track.of(title(m), artist, m.getString(MediaMetadata.METADATA_KEY_ALBUM), m.getLong(MediaMetadata.METADATA_KEY_DURATION) / 1000.0, h.control.packageName)
            ?: return
        val same = songKey == t.key
        songKey = t.key
        Engine.song(t)
        val link = address(m)
        if (link == null || !Engine.hasCover(link)) {
            val given = picture(m)
            given?.let { Engine.cover(it) }
            if (link != null && (given == null || minOf(given.width, given.height) < 600)) Engine.cover(link)
        }
        val s = h.control.playbackState ?: return
        val shift = SystemClock.elapsedRealtime() - SystemClock.uptimeMillis()
        val at = if (s.lastPositionUpdateTime > 0) (s.lastPositionUpdateTime - shift) / 1000.0 else Engine.now
        Engine.time(s.position.coerceAtLeast(0) / 1000.0, at, s.playbackSpeed.toDouble(), h.playing, same)
    }

    private fun picture(m: MediaMetadata): Bitmap? =
        m.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART) ?: m.getBitmap(MediaMetadata.METADATA_KEY_ART) ?: m.getBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON)

    private fun address(m: MediaMetadata): String? =
        (m.getString(MediaMetadata.METADATA_KEY_ALBUM_ART_URI) ?: m.getString(MediaMetadata.METADATA_KEY_ART_URI) ?: m.getString(MediaMetadata.METADATA_KEY_DISPLAY_ICON_URI))
            ?.takeIf { it.startsWith("content://") || it.startsWith("https://") || it.startsWith("http://") }

    private var heard = false

    private val broadcasts = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (chosen != null || !running) return
            fun number(vararg keys: String): Double? = keys.firstNotNullOfOrNull { k ->
                @Suppress("DEPRECATION") (intent.extras?.get(k) as? Number)?.toDouble()
            }
            val length = (number("length", "duration") ?: 0.0) / 1000
            val t = Track.of(intent.getStringExtra("track"), intent.getStringExtra("artist"), intent.getStringExtra("album"), length, intent.action.orEmpty())
            val same = t == null || t.key == songKey
            if (t != null) {
                heard = true
                songKey = t.key
                Engine.song(t)
            }
            val place = number("playbackPosition", "position") ?: return
            val playing = intent.getBooleanExtra("playing", intent.getBooleanExtra("isplaying", false))
            Engine.time(place / 1000, Engine.now, 1.0, playing, same)
        }
    }

    fun toggle() {
        val c = control ?: return
        if (Engine.clock.playing) c.transportControls.pause() else c.transportControls.play()
    }

    fun next() = control?.transportControls?.skipToNext()

    fun previous() = control?.transportControls?.skipToPrevious()

    fun seek(seconds: Double) = control?.transportControls?.seekTo((seconds * 1000).toLong().coerceAtLeast(0))
}
