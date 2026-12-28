package app.lyricwall.car

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import app.lyricwall.Engine
import app.lyricwall.Look
import app.lyricwall.NowPlaying
import app.lyricwall.Prefs
import app.lyricwall.R
import androidx.car.app.AppManager
import androidx.car.app.CarAppService
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.SurfaceCallback
import androidx.car.app.SurfaceContainer
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.CarIcon
import androidx.car.app.model.Template
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.validation.HostValidator
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

class WallCarService : CarAppService() {
    override fun createHostValidator(): HostValidator =
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        else HostValidator.Builder(applicationContext).addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample).build()

    override fun onCreateSession(): Session = object : Session() {
        override fun onCreateScreen(intent: Intent): Screen = WallScreen(carContext)
    }
}

class WallScreen(context: CarContext) : Screen(context), SurfaceCallback, DefaultLifecycleObserver, Engine.Watcher {
    private val main = Handler(Looper.getMainLooper())
    private val loop = CarLoop(context) { tries -> main.post { stuck(tries) } }
    private var playing = false
    private var gone = false

    init {
        lifecycle.addObserver(this)
    }

    override fun onCreate(owner: LifecycleOwner) {
        carContext.getCarService(AppManager::class.java).setSurfaceCallback(this)
    }

    override fun onStart(owner: LifecycleOwner) {
        Engine.watch(this)
        loop.run(true)
    }

    override fun onStop(owner: LifecycleOwner) {
        loop.run(false)
        Engine.unwatch(this)
    }

    override fun onDestroy(owner: LifecycleOwner) {
        gone = true
        loop.quit()
    }

    private fun stuck(tries: Int) {
        if (gone) return
        if (tries == ASK_AGAIN) carContext.getCarService(AppManager::class.java).setSurfaceCallback(this)
        if (tries == GIVE_UP) carContext.finishCarApp()
    }

    override fun changed() {
        loop.wake()
        if (playing != Engine.clock.playing) invalidate()
    }

    override fun onSurfaceAvailable(container: SurfaceContainer) {
        loop.surface(container.surface, container.width, container.height, container.dpi)
    }

    override fun onVisibleAreaChanged(area: Rect) = loop.visible(area)

    override fun onStableAreaChanged(area: Rect) = loop.stable(area)

    override fun onSurfaceDestroyed(container: SurfaceContainer) = loop.surface(null, 0, 0, 0)

    private fun button(icon: Int, action: () -> Unit) = Action.Builder()
        .setIcon(CarIcon.Builder(IconCompat.createWithResource(carContext, icon)).build())
        .setOnClickListener(action)
        .build()

    private fun shift(by: Double) {
        Prefs.setCarOffset(Prefs.carOffset + by)
        CarToast.makeText(carContext, carContext.getString(R.string.offset_now, Prefs.carOffset), CarToast.LENGTH_SHORT).show()
    }

    override fun onGetTemplate(): Template {
        playing = Engine.clock.playing
        val main = ActionStrip.Builder()
            .addAction(button(R.drawable.ic_prev) { NowPlaying.previous() })
            .addAction(button(if (playing) R.drawable.ic_pause else R.drawable.ic_play) { NowPlaying.toggle() })
            .addAction(button(R.drawable.ic_next) { NowPlaying.next() })
            .addAction(button(R.drawable.ic_style) { Prefs.setCar(Look.entries[(Prefs.carLook.ordinal + 1) % Look.entries.size]) })
            .build()
        val template = NavigationTemplate.Builder().setActionStrip(main)
        if (carContext.carAppApiLevel >= 2) template.setMapActionStrip(
            ActionStrip.Builder()
                .addAction(button(R.drawable.ic_later) { shift(0.2) })
                .addAction(button(R.drawable.ic_earlier) { shift(-0.2) })
                .build(),
        )
        return template.build()
    }

    private companion object {
        const val ASK_AGAIN = 3
        const val GIVE_UP = 10
    }
}
