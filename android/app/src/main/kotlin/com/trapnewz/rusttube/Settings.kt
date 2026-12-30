// What people chose. Everything is kept on this phone only.

package com.trapnewz.rusttube

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.mutableStateOf
import androidx.core.content.edit
import java.util.Locale
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty

/** A choice that is saved at once, and that the screen follows. */
private class Saved<T>(private val name: String, private val usual: T) : ReadWriteProperty<Any?, T> {
    // Read when it is needed first: the choices are made before the file is open.
    private val state by lazy { mutableStateOf(read()) }

    @Suppress("UNCHECKED_CAST")
    private fun read(): T = (Settings.store.all[name] as? T) ?: usual

    override fun getValue(thisRef: Any?, property: KProperty<*>): T = state.value

    override fun setValue(thisRef: Any?, property: KProperty<*>, value: T) {
        state.value = value
        Settings.store.edit {
            when (value) {
                is Boolean -> putBoolean(name, value)
                is Int -> putInt(name, value)
                is Float -> putFloat(name, value)
                is String -> putString(name, value)
            }
        }
    }
}

object Settings {
    lateinit var store: SharedPreferences
        private set

    fun open(context: Context) {
        store = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    }

    // Watching
    var autoplays by Saved("autoplays", true)
    var goesOn by Saved("goesOn", true)
    var slides by Saved("slides", true)
    var showsDislikes by Saved("showsDislikes", true)
    var usualSpeed by Saved("usualSpeed", 1f)
    var holdSpeed by Saved("holdSpeed", 2f)
    /** The tallest picture, 0 for automatic. */
    var height by Saved("height", 0)
    var voice by Saved("voice", "original")
    /** Goes on above other apps when someone leaves the app. */
    var opensPip by Saved("opensPip", true)

    // Lists
    var hidesShorts by Saved("hidesShorts", false)

    // Look
    var color by Saved("color", "blue")
    /** "system", "light" or "dark" */
    var mode by Saved("mode", "system")
    var isBlack by Saved("black", false)

    // Privacy
    var keepsHistory by Saved("keepsHistory", true)
    var keepsWatched by Saved("keepsWatched", true)

    // Updates
    var tellsUpdates by Saved("tellsUpdates", true)

    /** The language a video wants to be in. Nothing means the original. */
    val wantedVoice: String?
        get() = when (voice) {
            "original" -> null
            "phone" -> Locale.getDefault().toLanguageTag()
            else -> voice
        }

    val languages = listOf("en", "fr", "es", "de", "pt", "it", "nl", "pl", "ru", "uk", "tr", "ar", "hi", "id", "ja", "ko", "zh")
    /** An iPhone can't go beyond twice as fast with streams like YouTube's. Android's player can. */
    val speeds = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f, 2.5f, 3f)

    fun speedName(speed: Float) = if (speed == 1f) said("Normal") else "${speed.toString().removeSuffix(".0")}×"
}
