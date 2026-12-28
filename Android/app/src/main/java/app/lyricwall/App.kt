package app.lyricwall

import android.app.Application

class App : Application() {
    override fun onCreate() {
        super.onCreate()
        Prefs.init(this)
        Net.init(this)
        Engine.init(this)
    }
}
