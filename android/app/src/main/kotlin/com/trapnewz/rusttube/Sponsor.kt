// SponsorBlock: jumps over parts of a video that other viewers have marked. Off until
// someone turns it on. The same as app/Sources/Sponsor.swift.
//
// The parts come from https://sponsor.ajay.app (CC BY-NC-SA 4.0).

package com.trapnewz.rusttube

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.core.content.edit
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request

object Sponsor {
    enum class Way(val title: String) { SKIP("Skip"), ASK("Ask"), SHOW("Only show"), OFF("Off") }

    class Kind(val id: String, val name: String, val words: String, val color: Color, val usual: Way = Way.OFF)

    data class Part(val kind: String, val start: Double, val end: Double)

    /** A part to skip, or one that was skipped and can be brought back. */
    data class Offer(val part: Part, val isSkipped: Boolean)

    /** In SponsorBlock's own colors. */
    val kinds = listOf(
        Kind("sponsor", "Sponsors", "Paid advertising inside the video", Color(0xff00d400), Way.SKIP),
        Kind("selfpromo", "Self-promotion", "Merchandise, donations, shout-outs", Color(0xffffff00), Way.ASK),
        Kind("interaction", "Reminders", "\"Like and subscribe\"", Color(0xffcc00ff), Way.ASK),
        Kind("intro", "Intros", "Animations and pauses without content", Color(0xff00ffff)),
        Kind("outro", "Endings", "Credits and end cards", Color(0xff0202ed)),
        Kind("preview", "Previews", "What comes later, or what was before", Color(0xff008fd6)),
        Kind("music_offtopic", "Talking in music videos", "Everything that is not the song", Color(0xffff9900)),
        Kind("filler", "Side stories", "Jokes and detours. Skips a lot", Color(0xff7300ff)),
    )

    private val scope = MainScope()
    private var isWanted by mutableStateOf(Settings.store.getBoolean("sponsorBlock", false))
    private val ways = mutableStateMapOf<String, Way>().apply {
        for (kind in kinds) {
            put(kind.id, Way.entries.firstOrNull { it.name == Settings.store.getString("sponsor ${kind.id}", null) } ?: kind.usual)
        }
    }

    var isOn: Boolean
        get() = isWanted
        set(new) {
            isWanted = new
            Settings.store.edit { putBoolean("sponsorBlock", new) }
            read()
        }

    var parts by mutableStateOf<List<Part>>(emptyList())
        private set
    var offer by mutableStateOf<Offer?>(null)
        private set

    /** Moves the video. */
    var seek: (Double) -> Unit = {}
    private var video: String? = null
    /** Whoever goes back into a skipped part wants to see it. */
    private val done = mutableSetOf<Part>()
    private var last = 0.0
    /** Someone brought back a part at the start. That is no new start. */
    private var returns = false
    private var reading: Job? = null
    private var hiding: Job? = null

    fun way(kind: String) = ways[kind] ?: Way.OFF

    fun set(way: Way, kind: String) {
        ways[kind] = way
        Settings.store.edit { putString("sponsor $kind", way.name) }
        read()
    }

    fun name(kind: String) = said(kinds.firstOrNull { it.id == kind }?.name.orEmpty())

    fun color(kind: String) = kinds.firstOrNull { it.id == kind }?.color ?: Color.Green

    /** Another video, or none anymore. */
    fun open(new: String?) {
        video = new
        done.clear()
        last = 0.0
        returns = false
        read()
    }

    private fun read() {
        reading?.cancel()
        show(null)
        parts = emptyList()
        val video = video ?: return
        val wanted = kinds.map { it.id }.filter { way(it) != Way.OFF }
        if (!isWanted || wanted.isEmpty()) return
        reading = scope.launch { parts = ask(video, wanted) }
    }

    /** Called a few times a second while the video plays. */
    fun pass(seconds: Double) {
        if (parts.isEmpty()) return
        // From the start again, by looping or by hand: every part counts again.
        if (seconds < 1.5) {
            if (last > seconds + 5 && !returns) done.clear()
            returns = false
        }
        last = seconds
        val here = parts.firstOrNull { seconds >= it.start && seconds < it.end - 0.5 && it !in done && way(it.kind) in setOf(Way.SKIP, Way.ASK) }
        when {
            here == null -> if (offer?.isSkipped == false) show(null)
            way(here.kind) == Way.SKIP -> skip(here)
            offer?.part != here -> show(Offer(here, isSkipped = false))
        }
    }

    /** Someone pressed the button. */
    fun answer() {
        val offer = offer ?: return
        if (offer.isSkipped) {
            show(null)
            returns = offer.part.start < 1.5
            seek(offer.part.start)
        } else {
            skip(offer.part)
        }
    }

    private fun skip(part: Part) {
        var end = part.end
        done += part
        // Parts that follow each other are one jump, not several.
        for (next in parts) {
            if (next in done || way(next.kind) != Way.SKIP || next.start < part.start || next.start > end + 0.5) continue
            end = maxOf(end, next.end)
            done += next
        }
        show(Offer(part, isSkipped = true))
        seek(end)
        hiding = scope.launch {
            delay(4000)
            offer = null
        }
    }

    private fun show(new: Offer?) {
        hiding?.cancel()
        offer = new
    }

    @Serializable
    private data class Found(val videoID: String, val segments: List<Segment>)

    @Serializable
    private data class Segment(val category: String, val segment: List<Double>)

    /**
     * Only four letters of the scrambled video id are sent. Many videos share them, and the answer has the parts of all
     * of those, so nobody there knows which one is open.
     */
    private suspend fun ask(video: String, kinds: List<String>): List<Part> = withContext(Dispatchers.IO) {
        val letters = MessageDigest.getInstance("SHA-256").digest(video.encodeToByteArray()).take(2).joinToString("") { "%02x".format(it) }
        val address = "https://sponsor.ajay.app/api/skipSegments/$letters".toHttpUrl().newBuilder()
            .addQueryParameter("categories", kinds.joinToString(",", "[", "]") { "\"$it\"" })
            .addQueryParameter("actionTypes", "[\"skip\"]")
            .build()
        try {
            YouTube.client.newCall(Request.Builder().url(address).build()).execute().use { reply ->
                // Without any parts the answer is 404.
                if (!reply.isSuccessful) return@withContext emptyList()
                json.decodeFromString<List<Found>>(reply.body.string()).firstOrNull { it.videoID == video }?.segments.orEmpty()
                    .filter { it.segment.size == 2 && it.segment[0] >= 0 && it.segment[1] > it.segment[0] && it.category in kinds }
                    .map { Part(it.category, it.segment[0], it.segment[1]) }
                    .sortedBy { it.start }
            }
        } catch (stop: CancellationException) {
            throw stop
        } catch (_: Exception) {
            emptyList()
        }
    }
}
