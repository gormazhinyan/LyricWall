package app.lyricwall

import android.content.Context
import android.content.SharedPreferences

enum class Look { COVER, LINES, BIG }
enum class Backdrop { LIVE, STILL, BLACK }
enum class Quality { AUTO, SMOOTH, LIGHT }

object Prefs {
    private lateinit var store: SharedPreferences

    @Volatile var look = Look.COVER
        private set
    @Volatile var carLook = Look.COVER
        private set
    @Volatile var backdrop = Backdrop.LIVE
        private set
    @Volatile var quality = Quality.AUTO
        private set
    @Volatile var size = 1f
        private set
    @Volatile var offset = 0.0
        private set
    @Volatile var carOffset = 0.0
        private set
    @Volatile var awake = true
        private set
    @Volatile var besideMap = false
        private set
    @Volatile var revision = 0
        private set

    fun init(context: Context) {
        store = context.getSharedPreferences("wall", Context.MODE_PRIVATE)
        look = pick("look", Look.COVER)
        carLook = pick("carLook", Look.COVER)
        backdrop = pick("backdrop", Backdrop.LIVE)
        quality = pick("quality", Quality.AUTO)
        size = store.getFloat("size", 1f).coerceIn(0.7f, 1.5f)
        offset = store.getFloat("offset", 0f).toDouble()
        carOffset = store.getFloat("carOffset", 0f).toDouble()
        awake = store.getBoolean("awake", true)
        besideMap = store.getBoolean("besideMap", false)
    }

    private inline fun <reified T : Enum<T>> pick(key: String, other: T): T =
        enumValues<T>().firstOrNull { it.name == store.getString(key, null) } ?: other

    private fun save(change: SharedPreferences.Editor.() -> Unit) {
        store.edit().apply(change).apply()
        revision++
        Engine.poke()
    }

    fun set(value: Look) { look = value; save { putString("look", value.name) } }
    fun setCar(value: Look) { carLook = value; save { putString("carLook", value.name) } }
    fun set(value: Backdrop) { backdrop = value; save { putString("backdrop", value.name) } }
    fun set(value: Quality) { quality = value; save { putString("quality", value.name) } }
    fun setSize(value: Float) { size = value.coerceIn(0.7f, 1.5f); save { putFloat("size", size) } }
    fun setOffset(value: Double) { offset = round(value); save { putFloat("offset", offset.toFloat()) } }
    fun setCarOffset(value: Double) { carOffset = round(value); save { putFloat("carOffset", carOffset.toFloat()) } }
    fun setAwake(value: Boolean) { awake = value; save { putBoolean("awake", value) } }
    fun setBesideMap(value: Boolean) { besideMap = value; save { putBoolean("besideMap", value) } }

    private fun round(value: Double) = Math.round(value.coerceIn(-10.0, 10.0) * 10) / 10.0
}
