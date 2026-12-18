package app.vezham.ark

import android.app.Application
import app.vezham.ark.browser.Browser
import app.vezham.ark.data.Bookmarks
import app.vezham.ark.data.FolderSync
import app.vezham.ark.data.Prefs
import app.vezham.ark.data.Sites
import app.vezham.ark.data.Store
import app.vezham.ark.data.Wallpaper
import app.vezham.ark.design.Feel
import app.vezham.ark.engine.Dusk
import app.vezham.ark.engine.Shield

class ArkApplication : Application() {
    lateinit var browser: Browser
        private set

    override fun onCreate() {
        super.onCreate()
        Store.init(this)
        Feel.init(this)
        Shield.init()
        Dusk.init()
        Prefs.init()
        Sites.init()
        Bookmarks.init()
        FolderSync.init()
        Wallpaper.init()

        browser = Browser(this)
    }
}
