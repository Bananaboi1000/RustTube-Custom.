// The account and the settings.

package com.trapnewz.rusttube

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.automirrored.rounded.PlaylistPlay
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Security
import androidx.compose.material.icons.rounded.ThumbUp
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch

fun Context.browse(address: String) {
    runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
}

@Composable
private fun SettingsPage(title: String, room: PaddingValues, hasBack: Boolean = true, content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.verticalScroll(rememberScrollState()).padding(room).padding(bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        Column {
            if (hasBack) Back()
            Heading(said(title), Modifier.padding(start = 16.dp, end = 16.dp, top = if (hasBack) 0.dp else 12.dp))
        }
        Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(20.dp), content = content)
    }
}

@Composable
fun YouPage(room: PaddingValues) = SettingsPage("You", room, hasBack = false) {
    @Composable
    fun row(name: String, icon: ImageVector, place: Place, words: String? = null) =
        SettingRow(said(name), words?.let(::said), icon, { Router.show(place) }) { Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.outline) }

    if (Account.isSignedIn) {
        Rows("YouTube account") {
            row("History", Icons.Rounded.History, Place.Mine("history", "History"))
            row("Subscribed channels", Icons.Rounded.Group, Place.Mine("channels", "Subscribed channels"))
            row("Playlists", Icons.AutoMirrored.Rounded.PlaylistPlay, Place.Mine("playlists", "Playlists"))
            row("Watch later", Icons.Rounded.Schedule, Place.OfPlaylist(Item.watchLater))
            row("Liked videos", Icons.Rounded.ThumbUp, Place.OfPlaylist(Item.liked))
        }
    } else {
        Box(Modifier.fillMaxWidth()) { SignInCard(hasRoom = false) }
    }
    Rows("App") {
        row("Watching", Icons.Rounded.PlayCircle, Place.Watching, "PiP, SponsorBlock, captions, quality")
        row("Look", Icons.Rounded.Palette, Place.Look)
        row("Privacy", Icons.Rounded.Security, Place.Privacy, "History, and who gets to know what")
        row("About RustTube", Icons.Rounded.Info, Place.About, "Code and thanks")
    }
    if (Account.isSignedIn) Pill(said("Sign out")) { Account.signOut() }
}

// Signing in

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SignInCard(hasRoom: Boolean = true) {
    var isOpen by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.padding(horizontal = if (hasRoom) 16.dp else 0.dp).fillMaxWidth().clip(RoundedCornerShape(28.dp)).background(colors.secondaryContainer).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(said("Your own YouTube"), color = colors.onSecondaryContainer, style = MaterialTheme.typography.titleLarge)
        Text(said("Sign in for your recommendations, subscriptions, likes and history."), color = colors.onSecondaryContainer, style = MaterialTheme.typography.bodyMedium)
        Pill(said("Sign in"), isStrong = true) {
            isOpen = true
            Account.signIn()
        }
    }
    if (isOpen) {
        // The code stays while someone is in the browser.
        LaunchedEffect(Account.isSignedIn) { if (Account.isSignedIn) isOpen = false }
        ModalBottomSheet({
            isOpen = false
            Account.stopSigningIn()
        }) { SignIn() }
    }
}

@Composable
private fun SignIn() {
    val context = LocalContext.current
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        Text(said("Sign in with Google"), style = MaterialTheme.typography.headlineSmall)
        when (val state = Account.state) {
            is Account.State.Code -> {
                Text(said("Type this code in on Google's page. RustTube never sees your password."), textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(
                    state.code.user, Modifier.clip(RoundedCornerShape(20.dp)).background(MaterialTheme.colorScheme.primaryContainer).padding(horizontal = 24.dp, vertical = 16.dp),
                    MaterialTheme.colorScheme.onPrimaryContainer, fontSize = 32.sp, fontFamily = FontFamily.Monospace,
                )
                Pill(said("Copy code and open Google"), isStrong = true) {
                    context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(null, state.code.user))
                    context.browse(state.code.address)
                }
                Text(
                    said("Google will say that a TV wants access. That is this app: YouTube has no other sign-in for apps like it."),
                    textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall,
                )
            }
            is Account.State.Failed -> Waiting(state.words) { Account.signIn() }
            else -> CircularProgressIndicator(Modifier.padding(40.dp))
        }
    }
}

// Settings

@Composable
fun WatchingPage(room: PaddingValues) = SettingsPage("Watching", room) {
    Rows("Playing") {
        SwitchRow("Autoplay", "The next video starts by itself.", Settings.autoplays) { Settings.autoplays = it }
        SwitchRow("Go on where you stopped", "The places are kept on this phone.", Settings.goesOn) {
            Settings.goesOn = it
            if (!it) Places.clear()
        }
        SwitchRow("Swipe for brightness and volume", "In full screen, at the left and the right side. Turned off, a swipe down makes the video small.", Settings.slides) { Settings.slides = it }
        SwitchRow("Open PiP by itself", "When you leave the app while a video plays.", Settings.opensPip) { Settings.opensPip = it }
    }
    Rows("SponsorBlock") {
        SwitchRow("SponsorBlock", "Jumps over parts that other viewers have marked.", Sponsor.isOn) { Sponsor.isOn = it }
        if (Sponsor.isOn) {
            for (kind in Sponsor.kinds) {
                ChoiceRow(kind.name, kind.words, Sponsor.Way.entries, Sponsor.way(kind.id), kind.color, { said(it.title) }) { Sponsor.set(it, kind.id) }
            }
        }
    }
    if (Sponsor.isOn) Note("SponsorBlock only gets four letters of a scrambled video id, so it can't tell what you watch.")
    Rows("Speed and quality") {
        ChoiceRow("Speed", null, Settings.speeds, Settings.usualSpeed, title = Settings::speedName) { Settings.usualSpeed = it }
        ChoiceRow("Speed while you hold the video", null, listOf(1.5f, 2f, 2.5f, 3f), Settings.holdSpeed, title = Settings::speedName) { Settings.holdSpeed = it }
        ChoiceRow("Quality", null, listOf(0, 2160, 1440, 1080, 720, 480, 360), Settings.height, title = ::heightName) { Settings.height = it }
    }
    Rows("Language") {
        ChoiceRow("Sound", null, listOf("original", "phone") + Settings.languages, Settings.voice, title = {
            when (it) {
                "original" -> said("Original")
                "phone" -> said("Like this phone")
                else -> languageName(it)
            }
        }) {
            Settings.voice = it
            YouTube.forgetPlayers()
        }
    }
    Rows("Lists and Shorts") {
        SwitchRow("Hide Shorts", "Leaves them out of every list.", Settings.hidesShorts) { Settings.hidesShorts = it }
        SwitchRow("Dislikes", "From Return YouTube Dislike, which gets to know the video.", Settings.showsDislikes) { Settings.showsDislikes = it }
    }
}

fun heightName(height: Int) = if (height == 0) said("Automatic") else "${height}p"

@Composable
private fun Note(words: String) = Text(said(words), Modifier.padding(horizontal = 16.dp), MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun LookPage(room: PaddingValues) = SettingsPage("Look", room) {
    val isDark = isDark()
    val choices = remember(Colors.video) { Colors.choices(false, Colors.video) }
    Rows("Color") {
        FlowRow(
            Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(12.dp),
            horizontalArrangement = Arrangement.SpaceEvenly, verticalArrangement = Arrangement.spacedBy(14.dp), maxItemsInEachRow = 4,
        ) {
            for (choice in choices) {
                val colors = if (isDark) choice.dark else choice.light
                val isOn = Settings.color == choice.id
                Column(Modifier.width(78.dp).soft { Settings.color = choice.id }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Box(
                        Modifier.size(56.dp).clip(if (isOn) RoundedCornerShape(18.dp) else CircleShape).background(Colors.parse(colors["primary"])),
                        contentAlignment = Alignment.Center,
                    ) { if (isOn) Icon(Icons.Rounded.Check, null, tint = Colors.parse(colors["on-primary"])) }
                    Text(said(choice.name), textAlign = TextAlign.Center, style = MaterialTheme.typography.labelSmall)
                }
            }
        }
    }
    Rows("Light or dark") {
        ChoiceRow("Light or dark", null, listOf("system", "light", "dark"), Settings.mode, title = {
            when (it) {
                "light" -> said("Light")
                "dark" -> said("Dark")
                else -> said("Like this phone")
            }
        }) { Settings.mode = it }
        if (Settings.mode != "light") {
            SwitchRow("Black", "Real black instead of dark grey. Saves battery on screens that turn black pixels off.", Settings.isBlack) { Settings.isBlack = it }
        }
    }
}

@Composable
fun PrivacyPage(room: PaddingValues) = SettingsPage("Privacy", room) {
    @Composable
    fun fact(name: String, words: String) = SettingRow(said(name), said(words))
    Rows("History") {
        if (Account.isSignedIn) {
            SwitchRow("Watch history", "Videos you watch go into your YouTube history and shape your recommendations, as usual. Only with an account.", Settings.keepsHistory) { Settings.keepsHistory = it }
        } else {
            SwitchRow("Remember on this phone", "The last 30 videos, for recommendations without an account. They never leave the phone as a list.", Settings.keepsWatched) {
                Settings.keepsWatched = it
                if (!it) {
                    Watched.clear()
                    // What was recommended because of them goes, too.
                    HomeStore.forgetSaved()
                    HomeStore.load()
                }
            }
        }
    }
    Rows("Never sent") {
        fact("Reports about how you use the app", "YouTube's own app reports what you tap, scroll past and look at. RustTube has no such reports.")
        fact("Ads and ad tracking", "Ads are never asked for, so nobody measures whether you saw one.")
        fact("Cookies", "None are kept. YouTube gets a new visitor code each time RustTube starts.")
        fact("Your account, where it isn't needed", "Searching and loading videos happen without your name. Only whether you like a video and are subscribed is asked with it, and without a history only for the channel.")
    }
    Rows("Other services that are asked") {
        fact("Return YouTube Dislike", "Counts the dislikes. It gets the id of each video you open, but not your name. You can turn it off under Watching.")
        fact("SponsorBlock", "Only when you turn it on under Watching. It gets four letters of a scrambled video id, so it can't tell what you watch, and sees your internet address.")
        fact("GitHub", "Is asked once a day whether there is a new version. It sees your internet address, as every website does. You can turn it off under About RustTube.")
    }
    Rows("Good to know") {
        fact("What YouTube still sees", "Your internet address, as every website does, and with an account what you like, subscribe to and watch. Return YouTube Dislike sees your internet address, too.")
    }
}

@Composable
fun AboutPage(room: PaddingValues) = SettingsPage("About RustTube", room) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    @Composable
    fun link(name: String, words: String, address: String) =
        SettingRow(name, said(words), action = { context.browse(address) }) { Icon(Icons.AutoMirrored.Rounded.OpenInNew, null, tint = MaterialTheme.colorScheme.outline) }

    Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
        Crab(72.dp)
        Column {
            Text("RustTube ${Updates.mine}", style = MaterialTheme.typography.titleLarge)
            Text(said("Unofficial. Not connected to YouTube or Google."), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        }
    }
    Rows("Updates") {
        SettingRow(said("Check for updates"), Updates.words, action = { scope.launch { Updates.check() } })
        SwitchRow("Tell me about updates", "Looks once a day and shows each new version once.", Settings.tellsUpdates) { Settings.tellsUpdates = it }
    }
    Rows("On GitHub") { link("RustTube Mobile", "This app. Open source, GPL-3.0", "https://github.com/TrapNewz/RustTube-Mobile") }
    Rows("Thanks to") {
        link("Opaline by verback2308", "Showed how to play videos and sign in. GPL-3.0", "https://github.com/verback2308/Opaline")
        link("SponsorBlock", "Its community marks the parts to skip. CC BY-NC-SA 4.0", "https://sponsor.ajay.app")
        link("YTKACE", "Showed how to reach YouTube's streams. MIT", "https://github.com/itzzace/ytkace")
        link("Google Sans Flex", "The font. SIL Open Font License", "https://fonts.google.com/specimen/Google+Sans+Flex")
    }
}
