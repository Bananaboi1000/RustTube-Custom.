// The YouTube account. Signing in goes through Google's own page with a code, so the app
// never sees a password. What it gets is a key, and that stays on this phone.

package com.trapnewz.rusttube

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable

object Account {
    sealed interface State {
        data object SignedOut : State
        data object Asking : State
        data class Code(val code: SignInCode) : State
        data object SignedIn : State
        data class Failed(val words: String) : State
    }

    @Serializable
    private data class Saved(val app: SignInApp, val refresh: String, val access: String, val until: Long) {
        val isFresh get() = System.currentTimeMillis() < until
    }

    var state by mutableStateOf<State>(State.SignedOut)
        private set
    val isSignedIn get() = state == State.SignedIn

    /** Grows when an account comes or goes: the next one can be another. */
    var round by mutableIntStateOf(0)
        private set

    private val scope = MainScope()
    @Volatile private var saved: Saved? = null
    private var signingIn: Job? = null
    /** Only one new key at a time. */
    private val renewing = Mutex()

    fun open(context: Context) {
        Vault.open(context)
        saved = Vault.read()?.let { runCatching { json.decodeFromString<Saved>(it) }.getOrNull() }
        if (saved != null) state = State.SignedIn
    }

    // Signing in and out

    fun signIn() {
        signingIn?.cancel()
        state = State.Asking
        signingIn = scope.launch {
            try {
                askForCode()
            } catch (stop: CancellationException) {
                throw stop
            } catch (problem: Exception) {
                state = State.Failed(problem.message.orEmpty())
            }
        }
    }

    fun stopSigningIn() {
        signingIn?.cancel()
        if (!isSignedIn) state = State.SignedOut
    }

    private suspend fun askForCode() {
        val address = Core.text("script", YouTube.send("television")) ?: throw Problem.Unreadable()
        val app = Core.value<SignInApp>("app", YouTube.send("script", "url" to address)) ?: throw Problem.Unreadable()
        val reply = YouTube.send("code", "app" to app.id, "device" to UUID.randomUUID().toString(), anyStatus = true)
        val code = Core.value<SignInCode>("code", reply) ?: throw Problem.Unreadable()
        state = State.Code(code)

        var wait = code.wait
        val end = System.currentTimeMillis() + (code.expires * 1000).toLong()
        while (System.currentTimeMillis() < end) {
            delay((wait * 1000).toLong())
            // The phone can be offline for a moment when the person switches to the browser and back.
            val key = try {
                Core.value<SignInKey>("key", YouTube.send("key", "app" to app.id, "secret" to app.secret, "code" to code.device, anyStatus = true))
            } catch (_: Problem) {
                null
            } ?: continue
            when (key.`is`) {
                "slower" -> wait += 5
                "over", "gone" -> throw Problem.FromYouTube("Google did not accept the code. Try again.")
                "ready" -> {
                    if (key.access == null || key.refresh == null) throw Problem.Unreadable()
                    keep(Saved(app, key.refresh, key.access, end(key)))
                    round++
                    state = State.SignedIn
                    return
                }
            }
        }
        throw Problem.FromYouTube("The code ran out. Try again for a new one.")
    }

    fun signOut() {
        val refresh = saved?.refresh
        forget()
        // Google then throws the key away as well.
        if (refresh != null) scope.launch { runCatching { YouTube.send("revoke", "refresh" to refresh, anyStatus = true) } }
    }

    /** Everything of the account goes, whoever ended it. */
    private fun forget() {
        saved = null
        Vault.delete()
        HomeStore.forgetSaved()
        Places.forgetAccount()
        Subscribed.clear()
        round++
        state = State.SignedOut
    }

    // The key

    /** A key that works right now. It only lasts about an hour, so a new one is fetched when needed. */
    suspend fun key(insteadOf: String? = null): String {
        val now = saved ?: throw Problem.SignedOut()
        if (now.isFresh && now.access != insteadOf) return now.access
        return renewing.withLock {
            // Somebody else may have got one while this waited.
            val old = saved ?: throw Problem.SignedOut()
            if (old.isFresh && old.access != insteadOf) old.access else refresh(old)
        }
    }

    private suspend fun refresh(old: Saved): String {
        val reply = YouTube.send("refresh", "app" to old.app.id, "secret" to old.app.secret, "refresh" to old.refresh, anyStatus = true)
        // Signed out meanwhile, or in with another account
        if (saved?.refresh != old.refresh) throw Problem.SignedOut()
        val key = Core.value<SignInKey>("key", reply) ?: throw Problem.Unreadable()
        if (key.`is` != "ready" || key.access == null) {
            // Google can also be out of order for a moment. That is no reason to sign out.
            if (key.`is` != "gone") throw Problem.Unreadable()
            scope.launch { if (saved?.refresh == old.refresh) forget() }
            throw Problem.SignedOut()
        }
        keep(Saved(old.app, key.refresh ?: old.refresh, key.access, end(key)))
        return key.access
    }

    private fun end(key: SignInKey) = System.currentTimeMillis() + (((key.seconds ?: 3600.0) - 120) * 1000).toLong()

    private fun keep(new: Saved) {
        saved = new
        Vault.write(json.encodeToString(Saved.serializer(), new))
    }
}

/** Locked with a key that Android keeps in its own chip and never gives out. Backups don't have it. */
private object Vault {
    private const val NAME = "RustTube"
    private const val WAY = "AES/GCM/NoPadding"
    private lateinit var context: Context
    private val store get() = context.getSharedPreferences("account", Context.MODE_PRIVATE)

    fun open(context: Context) {
        this.context = context.applicationContext
    }

    private fun key(): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keys.getKey(NAME, null) as? SecretKey)?.let { return it }
        val purposes = KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(NAME, purposes)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build()
            )
            generateKey()
        }
    }

    fun read(): String? = runCatching {
        val parts = store.getString("account", null)?.split(" ") ?: return null
        val (start, locked) = parts.map { Base64.decode(it, Base64.NO_WRAP) }
        val cipher = Cipher.getInstance(WAY).apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, start)) }
        cipher.doFinal(locked).decodeToString()
    }.getOrNull()

    fun write(words: String) {
        runCatching {
            val cipher = Cipher.getInstance(WAY).apply { init(Cipher.ENCRYPT_MODE, key()) }
            val locked = cipher.doFinal(words.encodeToByteArray())
            store.edit { putString("account", listOf(cipher.iv, locked).joinToString(" ") { Base64.encodeToString(it, Base64.NO_WRAP) }) }
        }
    }

    fun delete() = store.edit { clear() }
}
