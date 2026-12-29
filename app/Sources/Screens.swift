// Home, search, subscriptions, a channel and a playlist.

import Observation
import SwiftUI

/// Where the person is in the app.
@MainActor @Observable
final class Router {
    static let shared = Router()

    enum Tab: String, CaseIterable {
        case home, shorts, search, subscriptions, you

        var name: String { rawValue.capitalized }
        var icon: String {
            switch self {
            case .home: "house"
            case .shorts: "bolt"
            case .search: "magnifyingglass"
            case .subscriptions: "play.square.stack"
            case .you: "person.crop.circle"
            }
        }
        /// The icon while the tab is open. The magnifying glass has no filled one.
        var filled: String { self == .search ? icon : icon + ".fill" }
    }

    enum Place: Hashable {
        case channel(Channel)
        case playlist(Item)
        case history
        case channels
        case watching
        case lists
        case habits
        case look
        case privacy
        case about
        case updates
        case extra
        case shorts
    }

    var tab = Tab.home { didSet { showDock() } }
    var paths: [Tab: [Place]] = [:] { didSet { showDock() } }

    // MARK: The dock

    /// Out of the way while someone scrolls down.
    private(set) var isDockHidden = false
    var hidesDock = UserDefaults.standard.object(forKey: "hidesDock") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(hidesDock, forKey: "hidesDock")
            showDock()
        }
    }
    /// Where the scrolling turned around last.
    @ObservationIgnored private var turn = 0.0
    @ObservationIgnored private var goesDown = false

    func showDock() { setDock(hidden: false) }

    private func setDock(hidden: Bool) {
        guard hidden != isDockHidden else { return }
        Smooth.shared.keep()
        withAnimation(Motion.spatial) { isDockHidden = hidden }
    }

    /// `end` is how far the list can be scrolled. Past both ends it only bounces.
    func scrolled(from old: Double, to new: Double, end: Double) {
        guard hidesDock, !UIAccessibility.isVoiceOverRunning else { return }
        if new < 40 { return showDock() }
        guard new < end, new != old else { return }
        if (new > old) != goesDown {
            goesDown = new > old
            turn = old
        }
        // A bit of a way first, so that a resting finger does nothing.
        if goesDown, new - turn > 36 { setDock(hidden: true) } else if !goesDown, turn - new > 24 { showDock() }
    }

    /// Shorts have a tab only for people who want one.
    var hasShorts = UserDefaults.standard.bool(forKey: "shortsTab") {
        didSet {
            UserDefaults.standard.set(hasShorts, forKey: "shortsTab")
            if !hasShorts, tab == .shorts { tab = .home }
        }
    }

    var tabs: [Tab] { Tab.allCases.filter { $0 != .shorts || hasShorts } }

    func show(_ place: Place) {
        Smooth.shared.keep()
        paths[tab, default: []].append(place)
    }

    /// A second tap on a tab goes back to its start.
    func open(_ tab: Tab) {
        Smooth.shared.keep()
        if self.tab == tab { paths[tab] = [] } else { self.tab = tab }
    }
}

/// A list from YouTube, and everything that can happen while it loads.
@MainActor @Observable
final class ListModel {
    var feed = Feed()
    private(set) var isLoading = false
    private(set) var problem: String?
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// The next part didn't come. It is only asked for again when someone wants it.
    private(set) var hasStopped = false
    @ObservationIgnored private var isLoadingMore = false

    /// `keeps` leaves what is there until the new list has come.
    func load(keeps: Bool = false, _ work: @escaping () async throws -> Feed) {
        loading?.cancel()
        if !keeps { feed = Feed() }
        isLoading = true
        problem = nil
        hasStopped = false
        loading = Task {
            do {
                let new = try await work()
                try Task.checkCancellation()
                feed = new
                if new.isEmpty { problem = "Nothing here." }
            } catch is CancellationError {
                return
            } catch {
                // The next list is loading already, and this was the old one.
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
            isLoading = false
        }
    }

    func wait() async { await loading?.value }

    func more(kind: String, account: Bool = false, change: @escaping (Feed) -> Feed = { $0 }) {
        guard let token = feed.more, !isLoadingMore else { return }
        isLoadingMore = true
        hasStopped = false
        Task {
            defer { isLoadingMore = false }
            let key = account ? try? await Account.shared.key() : nil
            let next = try? await YouTube.shared.more(token, kind: kind, key: key)
            guard feed.more == token else { return }
            if let next { feed.add(change(next)) } else { hasStopped = true }
        }
    }
}

// MARK: Home

@MainActor @Observable
final class HomeStore {
    static let shared = HomeStore()

    static let topics = ["Music", "Gaming", "News", "Technology", "Science", "Sports", "Cooking", "Comedy", "Animation", "Nature"]

    let list = ListModel()
    /// Nothing stands for the person's own recommendations.
    private(set) var topic: String?
    @ObservationIgnored private var hasBegun = false

    private nonisolated static let file = URL.cachesDirectory.appending(path: "home.json")

    private init() {
        // The last list is there at once, the new one follows.
        if let data = try? Data(contentsOf: Self.file), let feed = try? JSONDecoder().decode(Feed.self, from: data) {
            list.feed = feed
        }
    }

    nonisolated static func forgetSaved() { try? FileManager.default.removeItem(at: file) }

    var hasOwn: Bool { Account.shared.isSignedIn || !Watched.all.isEmpty }

    func open(_ topic: String?) {
        guard topic != self.topic || list.feed.isEmpty else { return }
        self.topic = topic
        load()
    }

    /// Once for each start. Coming back from a channel must not throw away the place.
    func begin() {
        guard !hasBegun else { return }
        hasBegun = true
        load(keeps: true)
    }

    func load(keeps: Bool = false) {
        if topic == nil, !hasOwn { topic = Self.topics[0] }
        let topic = topic
        list.load(keeps: keeps) {
            if let topic { return try await YouTube.shared.search(topic) }
            let feed = Account.shared.isSignedIn
                ? try await YouTube.shared.mine("home", key: Account.shared.key())
                : try await YouTube.shared.basedOn(Watched.all)
            Task.detached(priority: .utility) { try? JSONEncoder().encode(feed).write(to: Self.file, options: .completeFileProtection) }
            return feed
        }
    }

    func more() { list.more(kind: topic == nil ? "minemore" : "searchmore", account: topic == nil) }
}

struct HomeScreen: View {
    @State private var store = HomeStore.shared
    @State private var account = Account.shared
    @State private var features = Features.shared
    @State private var hasTime = false
    @Environment(\.palette) private var palette

    var body: some View {
        FeedList(
            // Loading from the first moment on, so that the page is never just empty.
            feed: store.list.feed, isLoading: store.list.problem == nil, problem: store.list.problem, filters: true, hasStopped: store.list.hasStopped,
            retry: { store.load() }, more: { store.more() }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                bar
                chips
                if !account.isSignedIn { SignInCard().padding(.horizontal, 16) }
                Unfinished()
            }
        }
        .refreshable {
            store.load(keeps: true)
            await store.list.wait()
        }
        .task { store.begin() }
        .onChange(of: account.isSignedIn) {
            store.open(nil)
            store.load()
            Places.shared.askYouTube()
        }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Image("Crab").resizable().scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
            Button { Router.shared.open(.search) } label: {
                Label("Search YouTube", systemImage: "magnifyingglass")
                    .font(.words)
                    .foregroundStyle(palette[.onSurfaceVariant])
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                    .paper(palette[.surfaceHigh], in: Capsule(), presses: true)
            }
            .buttonStyle(Soft())
            if features.isOn(.time) {
                Button { hasTime = true } label: { Image(systemName: "clock").font(.system(size: 18, weight: .semibold)) }
                    .buttonStyle(MaterialButton(height: 50, icon: true))
                    .accessibilityLabel("I have some minutes")
            }
        }
        .glassGroup(12)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .sheet(isPresented: $hasTime) {
            TimeSheet().themed().presentationDetents([.fraction(0.7), .large]).presentationDragIndicator(.visible).presentationCornerRadius(32)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if store.hasOwn { Chip(words: "For you", isOn: store.topic == nil) { store.open(nil) } }
                ForEach(HomeStore.topics, id: \.self) { topic in
                    Chip(words: topic, isOn: store.topic == topic) { store.open(topic) }
                }
            }
            .glassGroup(8)
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: Search

struct SearchScreen: View {
    @State private var list = ListModel()
    @State private var words = ""
    @State private var asked = ""
    @State private var suggestions: [String] = []
    @AppStorage("searches") private var saved = ""
    @FocusState private var isTyping: Bool
    @State private var router = Router.shared
    @Environment(\.palette) private var palette
    @Environment(\.bottomRoom) private var bottomRoom

    /// The last searches, on this phone only.
    private var recent: [String] { saved.split(separator: "\n").map(String.init) }

    var body: some View {
        VStack(spacing: 0) {
            field
            if isTyping || asked.isEmpty { proposals } else { results }
        }
        .background { Ground().ignoresSafeArea() }
        .onAppear { if asked.isEmpty, router.tab == .search { isTyping = true } }
        // The keyboard comes a moment after the tab. Whoever is on another one by then must not get it there.
        .onChange(of: router.tab) { if router.tab != .search { isTyping = false } }
        .onChange(of: isTyping) { if isTyping, router.tab != .search { isTyping = false } }
        .task(id: "\(isTyping) \(words)") {
            guard isTyping, !words.isEmpty else {
                suggestions = []
                return
            }
            // Wait for a short pause between two letters.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let new = await YouTube.shared.suggestions(for: words)
            if !Task.isCancelled { withAnimation(Motion.spatialFast) { suggestions = new } }
        }
    }

    private var field: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette[.onSurfaceVariant])
            TextField("Search YouTube", text: $words)
                .font(.words)
                .foregroundStyle(palette[.onSurface])
                .focused($isTyping)
                .disabled(router.tab != .search)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { search(words) }
            if !words.isEmpty {
                Button {
                    words = ""
                    isTyping = true
                } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36)
                }
                .foregroundStyle(palette[.onSurfaceVariant])
                .buttonStyle(Soft(scale: 0.8))
                .accessibilityLabel("Clear")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .frame(height: 54)
        .paper(isTyping ? palette[.surfaceHighest] : palette[.surfaceHigh], in: Capsule())
        .overlay { Capsule().strokeBorder(palette[.primary], lineWidth: 2).opacity(isTyping ? 1 : 0) }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .animation(Motion.effect, value: isTyping)
        .animation(Motion.spatialFast, value: words.isEmpty)
    }

    private var proposals: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(words.isEmpty ? recent : suggestions, id: \.self) { proposal in
                    Button { search(proposal) } label: {
                        HStack(spacing: 16) {
                            Image(systemName: words.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass")
                                .foregroundStyle(palette[.onSurfaceVariant])
                            Text(proposal).font(.words).foregroundStyle(palette[.onSurface]).lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 24)
                        .frame(minHeight: 50)
                    }
                    .buttonStyle(Soft())
                }
                if words.isEmpty, !recent.isEmpty {
                    Button("Clear searches") { withAnimation(Motion.spatial) { saved = "" } }
                        .buttonStyle(MaterialButton())
                        .padding(.top, 12)
                }
            }
            .padding(.bottom, bottomRoom)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var results: some View {
        FeedList(
            feed: list.feed, isLoading: list.isLoading, problem: list.problem, hasStopped: list.hasStopped,
            retry: { search(asked) }, more: { list.more(kind: "searchmore") }
        ) { Color.clear.frame(height: 0) }
    }

    private func search(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        words = query
        asked = query
        isTyping = false
        saved = ([query] + recent.filter { $0 != query }).prefix(12).joined(separator: "\n")
        list.load { try await YouTube.shared.search(query) }
    }
}

// MARK: Pages of the account

/// Subscriptions, history or the channels someone subscribed to.
struct MineScreen: View {
    var page: String
    var title: String
    @State private var list = ListModel()
    @State private var account = Account.shared
    @State private var features = Features.shared
    @State private var folder: UUID?
    /// How often it looked further for a folder without finding enough.
    @State private var looked = 0
    @Environment(\.palette) private var palette

    private var hasFolders: Bool { page == "subscriptions" && account.isSignedIn && features.isOn(.folders) }
    private var chosen: Features.Folder? { hasFolders ? features.folders.first { $0.id == folder } : nil }

    private var feed: Feed {
        guard let chosen else { return list.feed }
        var feed = list.feed
        feed.blocks = feed.blocks.compactMap { block in
            var block = block
            block.items.removeAll { !chosen.has($0) }
            return block.items.isEmpty ? nil : block
        }
        return feed
    }

    /// Channels of a folder can be rare in the list, so it reads on until there are some.
    private func lookFurther() {
        guard chosen != nil, looked < 12, list.feed.more != nil, feed.blocks.flatMap(\.items).count < 8 else { return }
        looked += 1
        list.more(kind: "minemore", account: true)
    }

    private var problem: String? {
        guard account.isSignedIn else { return nil }
        if let problem = list.problem { return problem }
        if chosen != nil, feed.isEmpty, list.hasStopped { return "No connection to YouTube. Check your internet and try again." }
        return chosen != nil && !list.feed.isEmpty && feed.isEmpty && (list.feed.more == nil || looked >= 12) ? "No new videos in this folder." : nil
    }

    var body: some View {
        FeedList(
            feed: feed, isLoading: list.isLoading || chosen != nil, problem: problem, filters: page == "subscriptions", hasStopped: list.hasStopped,
            retry: { load() }, more: { list.more(kind: "minemore", account: true) }
        ) {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.headline1).foregroundStyle(palette[.onSurface]).accessibilityAddTraits(.isHeader)
                if !account.isSignedIn { SignInCard() }
                if hasFolders { FolderChips(chosen: $folder).padding(.horizontal, -16) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
        .refreshable {
            load(keeps: true)
            await list.wait()
        }
        .onChange(of: chosen) {
            looked = 0
            lookFurther()
        }
        .onChange(of: list.feed.more) { lookFurther() }
        .task(id: account.isSignedIn) { if account.isSignedIn, list.feed.isEmpty { load() } else if !account.isSignedIn { list.feed = Feed() } }
    }

    private func load(keeps: Bool = false) {
        looked = 0
        list.load(keeps: keeps) { [page] in try await YouTube.shared.mine(page, key: Account.shared.key()) }
    }
}

struct ChannelScreen: View {
    var channel: Channel
    @State private var list = ListModel()
    @State private var account = Account.shared
    /// Nothing until YouTube has told.
    @State private var isSubscribed: Bool?
    @State private var features = Features.shared
    @Environment(\.palette) private var palette

    var body: some View {
        FeedList(
            feed: list.feed, isLoading: list.isLoading, problem: list.problem, hasStopped: list.hasStopped,
            retry: { load() }, more: { list.more(kind: "browsemore", change: named) }
        ) {
            VStack(spacing: 12) {
                Avatar(channel: channel, size: 96)
                HStack(spacing: 6) {
                    Text(channel.name).font(.headline1).multilineTextAlignment(.center)
                    if channel.verified { Image(systemName: "checkmark.seal.fill").foregroundStyle(palette[.primary]) }
                }
                .foregroundStyle(palette[.onSurface])
                if account.isSignedIn, channel.id != nil {
                    let isOn = isSubscribed ?? false
                    Button { subscribe(!isOn) } label: { Label(isOn ? "Subscribed" : "Subscribe", systemImage: isOn ? "checkmark" : "plus") }
                        .buttonStyle(MaterialButton(look: isOn ? .tonal : .filled))
                        // Better nothing for a moment than something wrong
                        .opacity(isSubscribed == nil ? 0 : 1)
                        .disabled(isSubscribed == nil)
                        .animation(Motion.spatialFast, value: isOn)
                        .sensoryFeedback(.success, trigger: isOn)
                }
                if features.isOn(.spoilers) {
                    let isSecret = features.isSecret(channel)
                    Button { withAnimation(Motion.spatial) { features.setSecret(channel, !isSecret) } } label: {
                        Label("No spoilers", systemImage: isSecret ? "eye.slash.fill" : "eye.slash")
                    }
                    .buttonStyle(MaterialButton(height: 36, isOn: isSecret))
                    .accessibilityAddTraits(isSecret ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .task { if list.feed.isEmpty { load() } }
        .task(id: account.isSignedIn) { await learn() }
    }

    private func learn() async {
        isSubscribed = nil
        guard account.isSignedIn, let id = channel.id, let key = try? await account.key() else { return }
        let found = await YouTube.shared.standing(nil, channel: id, key: key)
        if !Task.isCancelled { withAnimation(Motion.effect) { isSubscribed = found?.subscribed ?? false } }
    }

    private func subscribe(_ on: Bool) {
        guard let id = channel.id else { return }
        let before = isSubscribed
        isSubscribed = on
        Task {
            do {
                try await YouTube.shared.subscribe(to: id, on, key: account.key())
                PlayerModel.shared.heard(id, isSubscribed: on)
            } catch {
                isSubscribed = before
            }
        }
    }

    private func load() {
        guard let id = channel.id else { return }
        let named = named
        list.load { named(try await YouTube.shared.channel(id)) }
    }

    /// On a channel's own page YouTube leaves the channel out.
    private var named: (Feed) -> Feed {
        { [channel] feed in
            var feed = feed
            for block in feed.blocks.indices {
                for item in feed.blocks[block].items.indices where feed.blocks[block].items[item].kind != .channel {
                    feed.blocks[block].items[item].channel = channel
                }
            }
            return feed
        }
    }
}

struct PlaylistScreen: View {
    var item: Item
    @State private var list = ListModel()
    @Environment(\.palette) private var palette

    var body: some View {
        FeedList(
            feed: list.feed, isLoading: list.isLoading, problem: list.problem, hasStopped: list.hasStopped,
            retry: { load() }, more: { list.more(kind: "browsemore") }
        ) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Features.shared.title(of: item)).font(.headline1).foregroundStyle(palette[.onSurface])
                Text([item.channel?.name, Features.shared.isSecret(item) ? nil : item.length].compactMap { $0 }.joined(separator: " · "))
                    .font(.words)
                    .foregroundStyle(palette[.onSurfaceVariant])
            }
            .padding(16)
        }
        .task { if list.feed.isEmpty { load() } }
    }

    private func load() { list.load { [id = item.id] in try await YouTube.shared.playlist(id) } }
}
