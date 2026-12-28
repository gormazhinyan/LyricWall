package app.lyricwall.car

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaDescription
import android.media.MediaMetadata
import android.media.browse.MediaBrowser.MediaItem
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.service.media.MediaBrowserService
import app.lyricwall.Engine
import app.lyricwall.LyricText
import app.lyricwall.NowPlaying
import app.lyricwall.Prefs
import app.lyricwall.R

class LineService : MediaBrowserService(), Engine.Watcher {
    private lateinit var session: MediaSession
    private val handler = Handler(Looper.getMainLooper())
    private val tick = Runnable { update() }
    private var shown = ""

    private val hosts = setOf(
        "com.google.android.projection.gearhead", "com.google.android.apps.automotive.templates.host",
        "com.google.android.carassistant", "com.google.android.googlequicksearchbox", "com.android.car.media",
        "com.google.android.autosimulator",
    )

    override fun onCreate() {
        super.onCreate()
        session = MediaSession(this, "LyricWall")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() { if (!Engine.clock.playing) NowPlaying.toggle() }
            override fun onPause() { if (Engine.clock.playing) NowPlaying.toggle() }
            override fun onSkipToNext() { NowPlaying.next() }
            override fun onSkipToPrevious() { NowPlaying.previous() }
            override fun onSeekTo(pos: Long) { NowPlaying.seek(pos / 1000.0) }
            override fun onPlayFromMediaId(id: String?, extras: Bundle?) { if (!Engine.clock.playing) NowPlaying.toggle() }
        })
        sessionToken = session.sessionToken
        session.isActive = true
        Engine.watch(this)
        update()
    }

    override fun onDestroy() {
        handler.removeCallbacks(tick)
        Engine.unwatch(this)
        session.isActive = false
        session.release()
        super.onDestroy()
    }

    override fun onGetRoot(name: String, uid: Int, hints: Bundle?): BrowserRoot? {
        val real = packageManager.getPackagesForUid(uid)?.contains(name) == true
        val known = uid == Process.myUid() || uid == Process.SYSTEM_UID || real && name in hosts
        return if (known) BrowserRoot("root", null) else null
    }

    override fun onLoadChildren(parent: String, result: Result<MutableList<MediaItem>>) {
        val about = MediaDescription.Builder().setMediaId("now").setTitle(getString(R.string.lines_now)).setSubtitle(Engine.scene.track?.title).build()
        result.sendResult(mutableListOf(MediaItem(about, MediaItem.FLAG_PLAYABLE)))
    }

    override fun changed() = update()

    private fun update() {
        handler.removeCallbacks(tick)
        val scene = Engine.scene
        val clock = Engine.clock
        val t = scene.track
        val lines = scene.lyrics.lines
        val real = clock.position(Engine.now)
        val pos = real + Prefs.carOffset + LEAD
        val i = LyricText.index(lines, pos)
        val song = if (t == null) getString(R.string.app_name) else if (t.artist.isEmpty()) t.title else "${t.artist} — ${t.title}"
        val line = lines.getOrNull(i)?.text.orEmpty()
        val next = lines.drop(i + 1).firstOrNull { it.words.isNotEmpty() }?.text.orEmpty()
        val title = line.ifEmpty { if (t == null) getString(R.string.play_something) else if (next.isEmpty()) t.title else "♪" }
        val under = next.ifEmpty { t?.artist.orEmpty() }
        val cover = scene.art.plain
        val stamp = "$title|$under|$song|${t?.duration}|${scene.art.signature}"
        if (stamp != shown) {
            shown = stamp
            session.setMetadata(
                MediaMetadata.Builder()
                    .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                    .putString(MediaMetadata.METADATA_KEY_ARTIST, under)
                    .putString(MediaMetadata.METADATA_KEY_ALBUM, song)
                    .putLong(MediaMetadata.METADATA_KEY_DURATION, ((t?.duration ?: 0.0) * 1000).toLong())
                    .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, cover)
                    .build(),
            )
        }
        val actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS or PlaybackState.ACTION_SEEK_TO or
            PlaybackState.ACTION_PLAY_FROM_MEDIA_ID
        val state = if (clock.playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
        session.setPlaybackState(
            PlaybackState.Builder().setActions(actions)
                .setState(state, (real * 1000).toLong(), if (clock.playing) 1f else 0f, SystemClock.elapsedRealtime()).build(),
        )
        if (!clock.playing) return
        val upcoming = lines.getOrNull(i + 1)?.time ?: return
        handler.postDelayed(tick, ((upcoming - pos) * 1000).toLong().coerceIn(60, 20_000))
    }

    companion object {
        private const val LEAD = 0.25

        fun choose(context: Context, beside: Boolean) {
            val manager = context.packageManager
            fun turn(name: Class<*>, on: Boolean) = manager.setComponentEnabledSetting(
                ComponentName(context, name),
                if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
            turn(LineService::class.java, beside)
            turn(WallCarService::class.java, !beside)
            Prefs.setBesideMap(beside)
        }
    }
}
