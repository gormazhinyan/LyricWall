package app.lyricwall

import android.app.Activity
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.StateListDrawable
import android.graphics.drawable.RippleDrawable
import android.content.res.ColorStateList
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import app.lyricwall.car.LineService
import java.net.Inet4Address
import java.net.NetworkInterface
import kotlin.math.min

class MainActivity : Activity(), Engine.Watcher {
    private lateinit var root: FrameLayout
    private lateinit var wall: WallView
    private lateinit var controls: LinearLayout
    private lateinit var play: ImageView
    private var setup: View? = null
    private var panel: View? = null
    private var shade: View? = null
    private val hide = Runnable { showControls(false) }
    private var controlsShown = false
    private var noSettingsPage = false
    private val stops = ArrayList<View>()

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
    private val landscape get() = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
    private val accent get() = Engine.scene.art.accent
    private val tv by lazy {
        (getSystemService(Context.UI_MODE_SERVICE) as UiModeManager).currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature("android.software.leanback")
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        root = FrameLayout(this)
        wall = WallView(this) { showControls(!controlsShown) }
        root.addView(wall, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        makeControls()
        setContentView(root)
        if (tv) wall.margins(dp(32), dp(18), dp(32), dp(18))
        else if (Build.VERSION.SDK_INT >= 28) {
            window.attributes = window.attributes.apply { layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES }
            root.setOnApplyWindowInsetsListener { _, insets ->
                insets.displayCutout.let { c ->
                    wall.margins(c?.safeInsetLeft ?: 0, c?.safeInsetTop ?: 0, c?.safeInsetRight ?: 0, c?.safeInsetBottom ?: 0)
                }
                insets
            }
        }
    }

    override fun onStart() {
        super.onStart()
        Engine.watch(this)
        wall.start()
        changed()
    }

    override fun onStop() {
        wall.stop()
        Engine.unwatch(this)
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        NowPlaying.refresh()
        checkSetup()
        immersive()
    }

    override fun onWindowFocusChanged(focused: Boolean) {
        super.onWindowFocusChanged(focused)
        if (focused) immersive()
    }

    override fun onConfigurationChanged(next: Configuration) {
        super.onConfigurationChanged(next)
        if (panel != null) openPanel()
        if (setup != null) {
            root.removeView(setup)
            setup = null
            checkSetup()
        }
    }

    @Suppress("DEPRECATION")
    private fun immersive() {
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.run {
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                hide(WindowInsets.Type.systemBars())
            }
        } else window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_FULLSCREEN or
            View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
    }

    override fun changed() {
        wall.changed()
        val playing = Engine.clock.playing
        play.setImageResource(if (playing) R.drawable.ic_pause else R.drawable.ic_play)
        if (Prefs.awake && playing) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (setup != null) checkSetup()
        if (panel != null && panelFor !== Engine.scene.lyrics) openPanel()
    }

    private fun rounded(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(radius).toFloat()
    }

    private fun pressable(color: Int, radius: Int): RippleDrawable {
        val ring = rounded(0, radius).apply { setStroke(dp(3), Color.WHITE) }
        val focus = StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_focused), ring)
            addState(intArrayOf(), rounded(0, radius))
        }
        return RippleDrawable(ColorStateList.valueOf(0x40FFFFFF), LayerDrawable(arrayOf(rounded(color, radius), focus)), rounded(Color.WHITE, radius))
    }

    private val address: String?
        get() = runCatching {
            NetworkInterface.getNetworkInterfaces().toList().filter { it.isUp && !it.isLoopback }
                .flatMap { it.inetAddresses.toList() }.firstOrNull { it is Inet4Address && it.isSiteLocalAddress }?.hostAddress
        }.getOrNull()

    private fun makeControls() {
        controls = LinearLayout(this).apply {
            gravity = Gravity.CENTER
            visibility = View.GONE
            alpha = 0f
            setPadding(dp(16), dp(52), dp(16), dp(30))
            background = GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, intArrayOf(0xF2000000.toInt(), 0xCC000000.toInt(), 0))
        }
        fun button(icon: Int, size: Int, action: () -> Unit) = ImageView(this).apply {
            setImageResource(icon)
            scaleType = ImageView.ScaleType.FIT_CENTER
            val pad = dp(size / 4)
            setPadding(pad, pad, pad, pad)
            background = pressable(0x24FFFFFF, size / 2)
            isFocusable = true
            setOnClickListener {
                action()
                stayShown()
            }
            controls.addView(this, LinearLayout.LayoutParams(dp(size), dp(size)).apply { setMargins(dp(9), 0, dp(9), 0) })
        }
        button(R.drawable.ic_prev, 60) { NowPlaying.previous() }
        play = button(R.drawable.ic_play, 72) { NowPlaying.toggle() }
        button(R.drawable.ic_next, 60) { NowPlaying.next() }
        button(R.drawable.ic_tune, 60) {
            showControls(false)
            openPanel()
        }
        root.addView(controls, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, Gravity.BOTTOM))
    }

    private fun stayShown() {
        root.removeCallbacks(hide)
        if (controlsShown) root.postDelayed(hide, if (tv) 7000 else 4000)
    }

    private fun showControls(on: Boolean) {
        if (on && setup != null) return
        controlsShown = on
        controls.animate().cancel()
        if (on) {
            controls.visibility = View.VISIBLE
            if (!root.isInTouchMode) play.requestFocus()
        }
        controls.animate().alpha(if (on) 1f else 0f).setDuration(180).withEndAction { if (!on) controls.visibility = View.GONE }
        stayShown()
    }

    private fun label(s: String, size: Float, alpha: Int = 255, bold: Boolean = false) = TextView(this).apply {
        text = s
        textSize = size
        setTextColor(Color.argb(alpha, 255, 255, 255))
        if (bold) typeface = Typeface.create("sans-serif", Typeface.BOLD)
        setLineSpacing(0f, 1.12f)
    }

    private fun key(s: String, chosen: Boolean, action: () -> Unit) = label(s, 15f, bold = chosen).apply {
        gravity = Gravity.CENTER
        minHeight = dp(48)
        setPadding(dp(10), dp(6), dp(10), dp(6))
        background = pressable(if (chosen) accent else 0x1FFFFFFF, 14)
        if (chosen) setTextColor(0xFF120C1E.toInt())
        isFocusable = true
        setOnClickListener { action() }
        stops.add(this)
    }

    private fun seconds(v: Double) = if (v == 0.0) getString(R.string.no_shift) else getString(R.string.seconds, v)

    private fun checkSetup() {
        val ready = NowPlaying.allowed || Engine.scene.track != null
        if (ready) {
            setup?.let(root::removeView)
            setup = null
            return
        }
        if (setup != null) return
        val list = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24), dp(24), dp(24), dp(24))
            background = rounded(0xE61A1329.toInt(), 24)
        }
        fun add(v: View, above: Int) = list.addView(v, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(above) })
        add(label(getString(R.string.setup_title), 24f, bold = true), 0)
        add(label(getString(R.string.setup_text), 16f, 210), 10)
        if (noSettingsPage) add(label((address?.let { getString(R.string.setup_wireless, it) + "\n" } ?: "") + getString(R.string.setup_adb, ComponentName(this, SessionWatcher::class.java).flattenToString()), 14f, 210).apply { setTextIsSelectable(true) }, 14)
        else add(key(getString(R.string.setup_open), true, ::openAccess), 18)
        if (Build.VERSION.SDK_INT >= 33 && !tv) {
            add(label(getString(R.string.setup_blocked), 14f, 170), 18)
            add(key(getString(R.string.setup_app), false) {
                open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
            }, 10)
        }
        val scroll = ScrollView(this).apply {
            isFillViewport = false
            addView(list)
        }
        val width = min(dp(480), resources.displayMetrics.widthPixels - dp(32))
        setup = scroll
        root.addView(scroll, FrameLayout.LayoutParams(width, WRAP_CONTENT, Gravity.CENTER))
        if (!root.isInTouchMode) list.requestFocus()
    }

    private fun open(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (e: ActivityNotFoundException) {
        false
    } catch (e: SecurityException) {
        false
    }

    private fun openAccess() {
        val name = ComponentName(this, SessionWatcher::class.java).flattenToString()
        if (Build.VERSION.SDK_INT >= 30 && open(Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, name))) return
        if (open(Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS"))) return
        noSettingsPage = true
        setup?.let(root::removeView)
        setup = null
        checkSetup()
    }

    private var panelFor: Lyrics? = null

    private fun openPanel() {
        val place = (panel as? ScrollView)?.scrollY ?: 0
        val again = panel != null
        val focused = stops.indexOfFirst { it.isFocused }
        closePanel()
        stops.clear()
        panelFor = Engine.scene.lyrics
        shade = View(this).apply {
            setBackgroundColor(0x59000000)
            setOnClickListener { closePanel() }
        }.also { root.addView(it, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT)) }

        val list = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(12), dp(20), dp(28))
        }
        fill(list)
        val metrics = resources.displayMetrics
        val scroll = ScrollView(this).apply {
            background = rounded(0xFF171124.toInt(), 24)
            isClickable = true
            addView(list)
        }
        val spot = if (landscape) FrameLayout.LayoutParams(min(dp(440), metrics.widthPixels * 7 / 10), MATCH_PARENT, Gravity.END).apply { setMargins(0, dp(10), dp(10), dp(10)) }
        else FrameLayout.LayoutParams(MATCH_PARENT, metrics.heightPixels * 7 / 10, Gravity.BOTTOM).apply { setMargins(dp(8), 0, dp(8), dp(8)) }
        panel = scroll
        root.addView(scroll, spot)
        if (again) scroll.post {
            scroll.scrollTo(0, place)
            stops.getOrNull(focused)?.requestFocus()
        }
        else {
            scroll.alpha = 0f
            scroll.translationY = if (landscape) 0f else dp(40).toFloat()
            scroll.translationX = if (landscape) dp(40).toFloat() else 0f
            scroll.animate().alpha(1f).translationX(0f).translationY(0f).setDuration(180)
            if (!root.isInTouchMode) stops.firstOrNull()?.requestFocus()
        }
    }

    private fun closePanel() {
        shade?.let(root::removeView)
        panel?.let(root::removeView)
        shade = null
        panel = null
    }

    private fun fill(list: LinearLayout) {
        fun add(v: View, above: Int) = list.addView(v, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(above) })
        fun title(id: Int) = add(label(getString(id), 15f, 255, true), 18)
        fun hint(s: String) = add(label(s, 13f, 160), 6)

        fun row(vararg keys: View) {
            val line = LinearLayout(this)
            keys.forEachIndexed { i, k ->
                line.addView(k, LinearLayout.LayoutParams(0, MATCH_PARENT, 1f).apply { if (i > 0) leftMargin = dp(8) })
            }
            add(line, 8)
        }

        fun <T> choice(names: List<Pair<T, Int>>, now: T, pick: (T) -> Unit) = row(
            *names.map { (value, id) ->
                key(getString(id), value == now) {
                    pick(value)
                    openPanel()
                }
            }.toTypedArray(),
        )

        fun step(now: String, less: () -> Unit, more: () -> Unit) {
            fun change(f: () -> Unit) = {
                f()
                openPanel()
            }
            row(key("−", false, change(less)), label(now, 17f, bold = true).apply { gravity = Gravity.CENTER }, key("+", false, change(more)))
        }

        val looks = listOf(Look.COVER to R.string.look_cover, Look.LINES to R.string.look_lines, Look.BIG to R.string.look_big)

        val head = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL }
        head.addView(label(getString(R.string.app_name), 22f, bold = true), LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        head.addView(ImageView(this).apply {
            setImageResource(R.drawable.ic_close)
            setPadding(dp(12), dp(12), dp(12), dp(12))
            background = pressable(0x14FFFFFF, 24)
            isFocusable = !tv
            setOnClickListener { closePanel() }
        }, LinearLayout.LayoutParams(dp(48), dp(48)))
        add(head, 4)

        title(R.string.style)
        choice(looks, Prefs.look, Prefs::set)
        title(R.string.size)
        step("${Math.round(Prefs.size * 100)} %", { Prefs.setSize(Prefs.size - 0.1f) }, { Prefs.setSize(Prefs.size + 0.1f) })
        title(R.string.backdrop)
        choice(listOf(Backdrop.LIVE to R.string.back_live, Backdrop.STILL to R.string.back_still, Backdrop.BLACK to R.string.back_black), Prefs.backdrop, Prefs::set)
        title(R.string.offset)
        step(seconds(Prefs.offset), { Prefs.setOffset(Prefs.offset - 0.1) }, { Prefs.setOffset(Prefs.offset + 0.1) })
        hint(getString(R.string.offset_hint))
        title(R.string.quality)
        choice(listOf(Quality.AUTO to R.string.quality_auto, Quality.SMOOTH to R.string.quality_smooth, Quality.LIGHT to R.string.quality_light), Prefs.quality, Prefs::set)
        hint(getString(R.string.quality_hint))
        title(R.string.awake)
        choice(listOf(true to R.string.yes, false to R.string.no), Prefs.awake, Prefs::setAwake)

        val lyrics = Engine.scene.lyrics
        if (Engine.scene.track != null) {
            title(R.string.this_song)
            lyrics.source?.let { source ->
                val timing = if (lyrics.approximate) R.string.words_none else if (lyrics.exactWords) R.string.words_exact else R.string.words_lines
                val from = if (source == Source.MINE) getString(R.string.from_mine) else getString(R.string.from, source.title)
                hint(if (lyrics.lines.isEmpty()) from else from + "\n" + getString(timing))
            }
            val again = key(getString(R.string.again), false) { Engine.again() }
            if (tv) row(again) else row(key(getString(R.string.own_file), false, ::pickFile), again)
        }

        if (tv) {
            hint(getString(R.string.version, BuildConfig.VERSION_NAME))
            return
        }
        title(R.string.car)
        choice(listOf(false to R.string.car_full, true to R.string.car_beside), Prefs.besideMap) { LineService.choose(this, it) }
        hint(getString(if (Prefs.besideMap) R.string.car_beside_hint else R.string.car_full_hint))
        if (!Prefs.besideMap) choice(looks, Prefs.carLook, Prefs::setCar)
        title(R.string.car_offset)
        step(seconds(Prefs.carOffset), { Prefs.setCarOffset(Prefs.carOffset - 0.1) }, { Prefs.setCarOffset(Prefs.carOffset + 0.1) })
        hint(getString(R.string.car_how))
        hint(getString(R.string.version, BuildConfig.VERSION_NAME))
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action != KeyEvent.ACTION_DOWN || panel != null || setup != null) return super.dispatchKeyEvent(event)
        when (event.keyCode) {
            KeyEvent.KEYCODE_MENU, KeyEvent.KEYCODE_SETTINGS -> {
                showControls(false)
                openPanel()
                return true
            }
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> {
                if (!controlsShown) {
                    showControls(true)
                    return true
                }
                stayShown()
            }
        }
        return super.dispatchKeyEvent(event)
    }

    @Suppress("DEPRECATION")
    private fun pickFile() {
        val ask = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
        try {
            startActivityForResult(ask, 1)
        } catch (e: ActivityNotFoundException) {
            Toast.makeText(this, R.string.no_files, Toast.LENGTH_LONG).show()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        val file = data?.data
        if (request != 1 || result != RESULT_OK || file == null) return
        val bytes = runCatching {
            contentResolver.openInputStream(file)?.use { input ->
                val part = ByteArray(1_000_001)
                var n = 0
                while (n < part.size) {
                    val k = input.read(part, n, part.size - n)
                    if (k < 0) break
                    n += k
                }
                if (n in 1..1_000_000) part.copyOf(n) else null
            }
        }.getOrNull()
        if (bytes == null || !Engine.add(bytes)) Toast.makeText(this, R.string.bad_file, Toast.LENGTH_LONG).show()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (panel != null) closePanel()
        else if (controlsShown) showControls(false)
        else @Suppress("DEPRECATION") super.onBackPressed()
    }
}
