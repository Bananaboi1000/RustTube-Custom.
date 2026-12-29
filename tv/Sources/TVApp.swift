// RustTube for Apple TV. The Rust core, the account and the loading are the iPhone app's
// (see project.yml for the files both use), the screens are made for a remote.

import AVFoundation
import SwiftUI

@main
struct RustTubeTV: App {
    init() { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) }

    var body: some Scene {
        WindowGroup { Main().themed() }
    }
}

/// Where someone is: the tab and the pages opened in it.
@MainActor @Observable
final class Stage {
    static let shared = Stage()

    enum Tab: String { case home, search, subscriptions, library, settings }

    enum Page: Hashable {
        case channel(Channel)
        case playlist(Item)
    }

    var tab = Tab.home
    var paths: [Tab: [Page]] = [:]
    var isSigningIn = false

    func path(_ tab: Tab) -> Binding<[Page]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    /// The channel whose page someone is on.
    var channel: Channel? {
        if case .channel(let channel) = paths[tab]?.last { channel } else { nil }
    }

    func show(_ page: Page) {
        // Behind the player nobody would see it.
        Cinema.shared.isOpen = false
        // The same channel can come with more or less about it.
        if case .channel(let new) = page, let channel, let id = new.id, id == channel.id { return }
        guard paths[tab]?.last != page else { return }
        paths[tab, default: []].append(page)
    }

    /// Opens whatever a card stands for. `rest` plays after it.
    func open(_ item: Item, then rest: [Item] = []) {
        switch item.kind {
        case .video, .short: Cinema.shared.open(item, then: rest)
        case .playlist: show(.playlist(item))
        case .channel: show(.channel(item.channel ?? Channel(name: item.title, id: item.id, avatar: item.thumbnail, verified: false)))
        }
    }
}

/// The colors, for a screen and for everything that opens over it.
private struct Themed: ViewModifier {
    @State private var theme = ThemeStore.shared
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let isDark = theme.mode == .system ? scheme == .dark : theme.mode == .dark
        let palette = isDark ? theme.dark : theme.light
        content
            .environment(\.palette, palette)
            .tint(palette[.primary])
            .preferredColorScheme(theme.mode == .system ? nil : isDark ? .dark : .light)
    }
}

extension View {
    func themed() -> some View { modifier(Themed()) }
}

private struct Main: View {
    @State private var stage = Stage.shared
    @State private var cinema = Cinema.shared
    @State private var account = Account.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $stage.tab) {
            Tab("Home", systemImage: "house.fill", value: Stage.Tab.home) { Pages(tab: .home) { HomePage() } }
            Tab("Search", systemImage: "magnifyingglass", value: Stage.Tab.search) { Pages(tab: .search) { SearchPage() } }
            Tab("Subscriptions", systemImage: "play.square.stack.fill", value: Stage.Tab.subscriptions) {
                Pages(tab: .subscriptions) { MinePage(title: "Subscriptions", pages: [("subscriptions", "Subscriptions")]) }
            }
            Tab("Library", systemImage: "clock.arrow.circlepath", value: Stage.Tab.library) {
                Pages(tab: .library) { MinePage(title: "Library", pages: [("history", "History"), ("channels", "Subscribed channels")]) }
            }
            Tab("Settings", systemImage: "gearshape.fill", value: Stage.Tab.settings) { Pages(tab: .settings) { SettingsPage() } }
        }
        .fullScreenCover(isPresented: $cinema.isOpen, onDismiss: closed) { CinemaPage().themed() }
        .fullScreenCover(isPresented: $stage.isSigningIn, onDismiss: { account.stopSigningIn() }) { SignInPage().themed() }
        .onChange(of: account.isSignedIn) { _, isIn in if isIn { stage.isSigningIn = false } }
        .onChange(of: phase) {
            // An Apple TV is hardly ever turned off, so the app can be open for days.
            if phase == .active { HomePage.refreshIfOld() } else if phase == .background { cinema.rest() }
        }
        #if DEBUG
        .onAppear { Trying.start() }
        #endif
    }

    private func closed() {
        cinema.wasClosed()
        HomePage.refreshIfOld()
    }
}

/// One tab with the pages opened in it.
private struct Pages<Start: View>: View {
    var tab: Stage.Tab
    @ViewBuilder var start: Start

    var body: some View {
        NavigationStack(path: Stage.shared.path(tab)) {
            start.navigationDestination(for: Stage.Page.self) { page in
                switch page {
                case .channel(let channel): ChannelPage(channel: channel)
                case .playlist(let item): PlaylistPage(item: item)
                }
            }
        }
    }
}

#if DEBUG
/// Lets a test open any page. Not part of the app people get.
enum Trying {
    @MainActor
    static func start() {
        let wish = UserDefaults.standard
        if let tab = wish.string(forKey: "tab").flatMap(Stage.Tab.init) { Stage.shared.tab = tab }
        if wish.bool(forKey: "demo") { Cinema.shared.openDemo() }
    }
}
#endif
