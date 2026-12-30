// The player: one for the whole app. It goes on while someone looks for the next video, in
// the background and in PiP.

package com.trapnewz.rusttube

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player as MediaPlayer
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.session.MediaController
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import java.io.IOException
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking

@androidx.annotation.OptIn(UnstableApi::class)
object Playing {
    lateinit var player: ExoPlayer
        private set
    private lateinit var context: Context
    private val scope = MainScope()
    private var session: ListenableFuture<MediaController>? = null

    // What is shown
    var item by mutableStateOf<Item?>(null)
        private set
    var page by mutableStateOf<Watch?>(null)
        private set
    var pageProblem by mutableStateOf<String?>(null)
        private set
    var problem by mutableStateOf<String?>(null)
        private set
    /** Large, and not in the small bar. */
    var isOpen by mutableStateOf(false)
    var isFull by mutableStateOf(false)
    var isInPip by mutableStateOf(false)
    var isPlaying by mutableStateOf(false)
        private set
    var isWaiting by mutableStateOf(false)
        private set
    var hasEnded by mutableStateOf(false)
        private set
    var hasPicture by mutableStateOf(false)
        private set
    var ratio by mutableFloatStateOf(16f / 9f)
        private set
    var seconds by mutableDoubleStateOf(0.0)
        private set
    var length by mutableDoubleStateOf(0.0)
        private set
    var isLive by mutableStateOf(false)
        private set
    var queue by mutableStateOf<List<Item>>(emptyList())
        private set
    var standing by mutableStateOf<Standing?>(null)
        private set
    var votes by mutableStateOf<Votes?>(null)
        private set

    // What someone chose for this video
    var speed by mutableFloatStateOf(1f)
        private set
    var isHeld by mutableStateOf(false)
        private set
    var loops by mutableStateOf(false)
    var heights by mutableStateOf<List<Int>>(emptyList())
        private set
    var limit by mutableIntStateOf(0)
        private set
    var captions by mutableStateOf<List<Caption>>(emptyList())
        private set
    var caption by mutableStateOf<Caption?>(null)
        private set
    private var lines by mutableStateOf<List<Line>>(emptyList())
    val line: Line? get() = lines.lastOrNull { it.start <= seconds }?.takeIf { seconds < it.end }

    /** When it stops by itself, 0 for never and -1 for the end of the video. */
    var sleepsAt by mutableStateOf(0L)
        private set

    private enum class Source { STREAMS, HLS, SIMPLE }

    private var ways = listOf<Source>()
    private var loaded: Loaded? = null
    private var loading: Job? = null
    private var lineLoading: Job? = null
    private var startAt: Double? = null
    private var hasRenewed = false
    private var savedAt = 0.0

    private class History(val addresses: HistoryAddresses, val play: String, var from: Double) {
        var last = System.currentTimeMillis()
    }

    private var asking: Deferred<HistoryAddresses?>? = null
    private var history: History? = null

    fun open(context: Context) {
        this.context = context.applicationContext
        player = ExoPlayer.Builder(this.context)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
            .build()
        player.addListener(Ear)
        Sponsor.seek = ::seek
        scope.launch {
            while (isActive) {
                delay(250)
                if (item != null && player.isPlaying) pass()
            }
        }
    }

    private object Ear : MediaPlayer.Listener {
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            Playing.isPlaying = isPlaying
            if (isPlaying) {
                hasEnded = false
                startHistory()
            } else {
                keepPlace()
                // Whoever pauses here may go on in another app.
                report(isLast = true)
            }
        }

        override fun onPlaybackStateChanged(state: Int) {
            isWaiting = state == MediaPlayer.STATE_BUFFERING
            if (state == MediaPlayer.STATE_READY) learnLength()
            if (state == MediaPlayer.STATE_ENDED && item != null && problem == null) finish()
        }

        override fun onVideoSizeChanged(size: VideoSize) {
            if (size.width > 0 && size.height > 0) ratio = size.width * size.pixelWidthHeightRatio / size.height
        }

        override fun onRenderedFirstFrame() {
            hasPicture = true
        }

        override fun onPositionDiscontinuity(old: MediaPlayer.PositionInfo, new: MediaPlayer.PositionInfo, reason: Int) {
            if (startAt == null) seconds = new.positionMs / 1000.0
        }

        override fun onPlayerError(error: PlaybackException) = tryAgain(error)
    }

    // Opening and closing

    fun open(new: Item, then: List<Item> = emptyList(), isLarge: Boolean = true) {
        if (new.id == item?.id) {
            isOpen = isLarge || isOpen
            if (problem != null) retry() else if (hasEnded) toggle()
            return
        }
        leave()
        item = new
        queue = then.ifEmpty { queue.filter { it.id != new.id } }
        if (isLarge) isOpen = true
        startAt = Places.start(new)
        seconds = startAt ?: 0.0
        limit = Settings.height
        speed = Settings.usualSpeed
        player.setPlaybackSpeed(speed)
        connect()
        askAccount(new)
        Sponsor.open(if (new.live) null else new.id)
        load(new)
        if (Settings.showsDislikes) {
            scope.launch {
                val found = YouTube.votes(new.id)
                if (item?.id == new.id) votes = found
            }
        }
    }

    private fun load(new: Item) {
        loading?.cancel()
        problem = null
        isWaiting = true
        loading = scope.launch {
            // Both at once, and each shows up as soon as it is there.
            launch { loadPage(new.id) }
            launch { loadVideo(new.id) }
        }
    }

    private suspend fun loadPage(video: String) {
        if (page != null) return
        pageProblem = null
        try {
            page = YouTube.page(video)
        } catch (stop: CancellationException) {
            throw stop
        } catch (failed: Exception) {
            pageProblem = failed.message
        }
    }

    private suspend fun loadVideo(video: String) {
        try {
            val new = YouTube.player(video)
            loaded = new
            isLive = new.player.live
            length = new.player.seconds
            heights = new.player.video.map { it.height }.distinct().sortedDescending()
            captions = new.player.captions
            ways = buildList {
                if (!new.player.live && new.player.video.isNotEmpty() && new.player.audio != null) add(Source.STREAMS)
                if (new.player.hls != null) add(Source.HLS)
                if (new.player.simple != null) add(Source.SIMPLE)
            }
            applyLimit()
            tryNextWay()
        } catch (stop: CancellationException) {
            throw stop
        } catch (failed: Exception) {
            isWaiting = false
            problem = failed.message
        }
    }

    private fun tryNextWay() {
        val item = item ?: return
        val loaded = loaded ?: return
        val way = ways.firstOrNull()
        if (way == null) {
            isWaiting = false
            problem = said("This video can't be played right now.")
            return
        }
        ways = ways.drop(1)
        player.setMediaSource(source(way, item, loaded), startAt?.takeIf { !isLive }?.let { (it * 1000).toLong() } ?: C.TIME_UNSET)
        startAt = null
        player.prepare()
        player.play()
    }

    private fun source(way: Source, item: Item, loaded: Loaded): MediaSource {
        val web = DefaultHttpDataSource.Factory().setUserAgent(YouTube.AGENT).setAllowCrossProtocolRedirects(true)
        val about = MediaMetadata.Builder()
            .setTitle(item.title)
            .setArtist(item.channel?.name)
            .setArtworkUri(item.thumbnail?.let(Uri::parse))
            .setIsPlayable(true)
            .build()
        val media = MediaItem.Builder().setMediaId(item.id).setMediaMetadata(about)
        return when (way) {
            Source.STREAMS -> HlsMediaSource.Factory(DataSource.Factory { CoreSource(web.createDataSource(), loaded) })
                .createMediaSource(media.setUri("rusttube://stream/master.m3u8").setMimeType(MimeTypes.APPLICATION_M3U8).build())
            Source.HLS -> HlsMediaSource.Factory(web)
                .createMediaSource(media.setUri(loaded.player.hls).setMimeType(MimeTypes.APPLICATION_M3U8).build())
            Source.SIMPLE -> ProgressiveMediaSource.Factory(web).createMediaSource(media.setUri(loaded.player.simple).build())
        }
    }

    private fun tryAgain(error: PlaybackException) {
        val item = item ?: return
        startAt = seconds.takeIf { it > 1 && !isLive }
        // Without the internet no other way helps.
        val isOffline = error.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ||
            error.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT
        when {
            isOffline -> {
                isWaiting = false
                problem = said("No connection to YouTube. Check your internet and try again.")
            }
            // The addresses only work for some hours. New ones, once.
            seconds > 60 && !hasRenewed -> {
                hasRenewed = true
                YouTube.forget(item.id)
                load(item)
            }
            else -> tryNextWay()
        }
    }

    fun retry() {
        val item = item ?: return
        if (seconds > 0 && !isLive) startAt = seconds
        YouTube.forget(item.id)
        load(item)
    }

    fun close() {
        leave()
        item = null
        isOpen = false
        isFull = false
        queue = emptyList()
        sleepsAt = 0
        session?.let(MediaController::releaseFuture)
        session = null
    }

    private fun leave() {
        keepPlace()
        report(isLast = true)
        loading?.cancel()
        lineLoading?.cancel()
        Sponsor.open(null)
        player.stop()
        player.clearMediaItems()
        page = null
        pageProblem = null
        problem = null
        loaded = null
        ways = emptyList()
        seconds = 0.0
        length = 0.0
        savedAt = 0.0
        startAt = null
        ratio = 16f / 9f
        isLive = false
        isWaiting = false
        hasEnded = false
        hasPicture = false
        hasRenewed = false
        isHeld = false
        loops = false
        heights = emptyList()
        captions = emptyList()
        caption = null
        lines = emptyList()
        standing = null
        votes = null
        asking = null
        history = null
        if (sleepsAt == -1L) sleepsAt = 0
    }

    /** Keeps the sound going and shows the buttons of Android while the app is in the background. */
    private fun connect() {
        if (session == null) {
            session = MediaController.Builder(context, SessionToken(context, ComponentName(context, PlayingService::class.java))).buildAsync()
        }
    }

    // While it plays

    private fun pass() {
        seconds = player.currentPosition / 1000.0
        learnLength()
        Sponsor.pass(seconds)
        if (abs(seconds - savedAt) > 10) {
            savedAt = seconds
            keepPlace()
        }
        report(isLast = false)
        if (sleepsAt > 0 && System.currentTimeMillis() > sleepsAt) {
            sleepsAt = 0
            player.pause()
        }
    }

    private fun learnLength() {
        if (!isLive && player.duration != C.TIME_UNSET && player.duration > 0) length = player.duration / 1000.0
    }

    private fun keepPlace() {
        val item = item ?: return
        if (!isLive && loaded != null && startAt == null) Places.keep(item, if (hasEnded) length else seconds, length)
    }

    private fun finish() {
        if (loops && sleepsAt != -1L) {
            seek(0.0)
            player.play()
            return
        }
        hasEnded = true
        seconds = length
        keepPlace()
        if (sleepsAt == -1L) {
            sleepsAt = 0
            return
        }
        val next = next ?: return
        if (queue.isNotEmpty() || Settings.autoplays) open(next, queue.drop(1), isLarge = false)
    }

    val next: Item? get() = queue.firstOrNull() ?: page?.next?.items?.firstOrNull { it.kind == Kind.VIDEO && it.id != item?.id }

    fun playNext() {
        next?.let { open(it, queue.drop(1), isLarge = false) }
    }

    fun add(new: Item, isFirst: Boolean) {
        val others = queue.filter { it.id != new.id }
        queue = if (isFirst) listOf(new) + others else others + new
        if (item == null) open(new)
    }

    fun remove(old: Item) {
        queue = queue.filter { it.id != old.id }
    }

    // Controls

    fun toggle() {
        when {
            problem != null -> retry()
            hasEnded -> {
                seek(0.0)
                player.play()
            }
            player.playWhenReady -> player.pause()
            else -> player.play()
        }
    }

    fun seek(to: Double) {
        if (isLive || item == null) return
        val time = to.coerceIn(0.0, (length - 0.2).coerceAtLeast(0.0))
        hasEnded = false
        seconds = time
        if (loaded == null || player.mediaItemCount == 0) startAt = time else player.seekTo((time * 1000).toLong())
    }

    fun choose(speed: Float) {
        this.speed = speed
        player.setPlaybackSpeed(speed)
    }

    /** Faster while a finger rests on the video, and never slower. */
    fun hold(isHeld: Boolean) {
        if (isHeld == this.isHeld || isHeld && !isPlaying) return
        this.isHeld = isHeld
        player.setPlaybackSpeed(if (isHeld) heldSpeed else speed)
    }

    val heldSpeed get() = maxOf(Settings.holdSpeed, speed)

    /** The tallest picture that may be loaded, 0 for automatic. */
    fun choose(height: Int) {
        limit = height
        applyLimit()
    }

    private fun applyLimit() {
        val most = if (limit == 0) Int.MAX_VALUE else heights.filter { it <= limit }.maxOrNull() ?: heights.minOrNull() ?: limit
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setMaxVideoSize(Int.MAX_VALUE, most)
            // Whoever chose a height wants to see it, and not only allow it.
            .setMinVideoSize(0, if (limit == 0) 0 else most)
            .build()
    }

    fun choose(new: Caption?) {
        caption = new
        lines = emptyList()
        lineLoading?.cancel()
        if (new != null) lineLoading = scope.launch { lines = YouTube.lines(new) }
    }

    fun sleep(minutes: Int) {
        sleepsAt = if (minutes <= 0) minutes.toLong() else System.currentTimeMillis() + minutes * 60_000L
    }

    // The account

    private fun askAccount(new: Item) {
        if (!Account.isSignedIn) return
        val round = Account.round
        scope.launch {
            val key = keyOrNull() ?: return@launch
            // Without a history YouTube doesn't get to know which video is open.
            val found = YouTube.standing(if (Settings.keepsHistory) new.id else null, new.channel?.id, key)
            if (item?.id == new.id && round == Account.round && standing == null) standing = found
        }
        if (Settings.keepsHistory) asking = scope.async { keyOrNull()?.let { YouTube.historyAddresses(new.id, it) } }
    }

    private suspend fun keyOrNull(): String? = try {
        Account.key()
    } catch (_: Problem) {
        null
    }

    fun think(opinion: String) = change(Standing(standing?.subscribed, opinion)) { item, key -> YouTube.like(item.id, opinion, key) }

    fun subscribe(isOn: Boolean) = change(Standing(isOn, standing?.opinion)) { item, key ->
        val channel = item.channel ?: page?.channel ?: return@change
        YouTube.subscribe(channel.id ?: return@change, isOn, key)
        Subscribed.changed(channel, isOn)
    }

    private fun change(new: Standing, work: suspend (Item, String) -> Unit) {
        val item = item ?: return
        val before = standing
        standing = new
        scope.launch {
            try {
                work(item, Account.key())
            } catch (_: Problem) {
                if (this@Playing.item?.id == item.id) standing = before
            }
        }
    }

    /** The channel page changed it. */
    fun heard(channel: String, isSubscribed: Boolean) {
        if (item?.channel?.id == channel) standing = standing?.copy(subscribed = isSubscribed)
    }

    private fun startHistory() {
        val item = item ?: return
        if (history != null) return
        // With an account YouTube keeps that, if it is wanted.
        if (!Account.isSignedIn) return Watched.add(item.id)
        val asking = asking ?: return
        val play = List(16) { "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_".random() }.joinToString("")
        scope.launch {
            val addresses = asking.await() ?: return@launch
            val key = keyOrNull() ?: return@launch
            if (this@Playing.item?.id != item.id || history != null || !Settings.keepsHistory) return@launch
            val new = History(addresses, play, seconds)
            history = new
            YouTube.report(addresses.started, play, new.from, new.from, started = true, key)
        }
    }

    /** Once a minute is enough for YouTube to know where to go on. */
    private fun report(isLast: Boolean) {
        val history = history ?: return
        if (!Settings.keepsHistory || !isLast && System.currentTimeMillis() - history.last < 60_000) return
        val (from, now) = history.from to seconds
        if (now <= 1 || abs(now - from) <= 1) return
        history.last = System.currentTimeMillis()
        history.from = now
        scope.launch { keyOrNull()?.let { YouTube.report(history.addresses.progress, history.play, from, now, started = false, it) } }
    }
}

/** Answers for the playlists the core makes, and gets everything else from the web. */
@androidx.annotation.OptIn(UnstableApi::class)
private class CoreSource(private val web: DataSource, private val loaded: Loaded) : DataSource {
    private var list: ByteArray? = null
    private var at = 0
    private var address: Uri? = null

    /** The player measures the connection with this, to choose the quality. */
    override fun addTransferListener(listener: TransferListener) = web.addTransferListener(listener)

    override fun open(spec: DataSpec): Long {
        address = spec.uri
        if (spec.uri.scheme != "rusttube") return web.open(spec)
        val name = spec.uri.lastPathSegment.orEmpty().removeSuffix(".m3u8")
        // The player asks from a thread of its own that may wait.
        val new = try {
            runBlocking { YouTube.playlist(name, loaded) }
        } catch (failed: Exception) {
            throw IOException(failed)
        } ?: throw IOException("The core made no playlist of $name")
        list = new
        at = spec.position.toInt()
        return new.size - spec.position
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        val list = list ?: return web.read(buffer, offset, length)
        if (length == 0) return 0
        if (at >= list.size) return C.RESULT_END_OF_INPUT
        val count = minOf(length, list.size - at)
        list.copyInto(buffer, offset, at, at + count)
        at += count
        return count
    }

    override fun getUri(): Uri? = if (list != null) address else web.uri

    override fun getResponseHeaders(): Map<String, List<String>> = if (list != null) emptyMap() else web.responseHeaders

    override fun close() {
        if (list == null) web.close()
        list = null
    }
}

/** Android shows its buttons for this, and lets the sound go on without the app. */
@androidx.annotation.OptIn(UnstableApi::class)
class PlayingService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        session = MediaSession.Builder(this, Playing.player).setSessionActivity(open).build()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    /** Someone swiped the app away. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        Playing.close()
        stopSelf()
    }

    override fun onDestroy() {
        // The player belongs to the app and stays.
        session?.release()
        session = null
        super.onDestroy()
    }
}
