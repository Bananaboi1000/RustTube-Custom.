// The pages: Home, Search, everything of the account, channels and playlists.

import SwiftUI

/// A list from YouTube with something above it.
struct FeedPage<Top: View>: View {
    var list: ListModel
    /// Each video is followed by the ones behind it, as in a playlist.
    var isInOrder = false
    var retry: () -> Void
    var more: () -> Void
    @ViewBuilder var top: Top
    @State private var watching = Watching.shared
    @Environment(\.palette) private var palette

    /// How many cards are next to each other.
    private static var columns: Int { 4 }

    /// Without Shorts, if someone doesn't want them. YouTube puts rows of Shorts and more
    /// between two or three videos: those wait for the others, so that no row has a hole.
    private var blocks: [Block] {
        var all: [Block] = []
        var waiting: [Item] = []
        func lay(_ count: Int) {
            guard count > 0 else { return }
            all.append(Block(title: nil, layout: .list, items: Array(waiting.prefix(count))))
            waiting.removeFirst(count)
        }
        for var block in list.feed.blocks {
            if watching.hidesShorts { block.items.removeAll { $0.kind == .short } }
            if block.items.isEmpty { continue }
            if block.layout == .list, block.title == nil {
                waiting += block.items
            } else {
                lay(waiting.count - waiting.count % Self.columns)
                all.append(block)
            }
        }
        lay(waiting.count)
        return all
    }

    var body: some View {
        let blocks = blocks
        let last = Set(blocks.last?.items.suffix(8).map(\.id) ?? [])
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 56) {
                top
                ForEach(Array(blocks.enumerated()), id: \.element.items.first?.id) { _, block in
                    VStack(alignment: .leading, spacing: 28) {
                        if let title = block.title { Heading(words: title) }
                        if block.layout == .shelf { Shelf(items: block.items) } else { grid(block.items, last) }
                    }
                }
                if let problem = list.problem {
                    Trouble(words: problem, retry: retry)
                } else if list.isLoading {
                    ProgressView().scaleEffect(1.6).frame(maxWidth: .infinity, minHeight: list.feed.isEmpty ? 400 : 120)
                } else if list.hasStopped {
                    Trouble(words: "The next part didn't come.", retry: more)
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { palette[.surface].ignoresSafeArea() }
    }

    private func grid(_ items: [Item], _ last: Set<String>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Size.card), spacing: Size.gap, alignment: .top), count: Self.columns), alignment: .leading, spacing: 56) {
            ForEach(items) { item in
                Card(item: item, rest: isInOrder ? Array(items.drop { $0.id != item.id }.dropFirst()) : [])
                    // The next part is asked for before anyone gets to the end.
                    .onAppear { if last.contains(item.id) { more() } }
            }
        }
        .focusSection()
    }
}

struct Heading: View {
    var words: String
    @Environment(\.palette) private var palette

    var body: some View {
        Text(words).font(.google(36, .bold)).foregroundStyle(palette[.onSurface]).accessibilityAddTraits(.isHeader)
    }
}

/// Cards in one row.
struct Shelf: View {
    var items: [Item]

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Size.gap) { ForEach(items) { Card(item: $0) } }.padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .focusSection()
    }
}

struct Trouble: View {
    var words: String
    var retry: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 30) {
            Text(words).font(.google(30)).foregroundStyle(palette[.onSurfaceVariant]).multilineTextAlignment(.center)
            Button("Try again", action: retry).buttonStyle(Pill())
        }
        .frame(maxWidth: .infinity, minHeight: 260)
        .focusSection()
    }
}

// MARK: Home

struct HomePage: View {
    @State private var store = HomeStore.shared
    @State private var account = Account.shared
    @State private var places = Places.shared
    @Environment(\.palette) private var palette

    private static var loaded = Date.distantPast

    /// Yesterday's recommendations are of no use.
    static func refreshIfOld() {
        guard loaded != .distantPast, -loaded.timeIntervalSinceNow > 3600, !Cinema.shared.isOpen else { return }
        loaded = Date()
        HomeStore.shared.load(keeps: true)
        Places.shared.askYouTube()
    }

    var body: some View {
        FeedPage(list: store.list, retry: { store.load() }, more: { store.more() }) {
            HStack(spacing: 24) {
                Image("Crab").resizable().scaledToFit().frame(height: 72).accessibilityHidden(true)
                Text("RustTube").font(.google(46, .bold)).foregroundStyle(palette[.onSurface])
                Spacer()
                if !account.isSignedIn { Button("Sign in") { Stage.shared.isSigningIn = true }.buttonStyle(Pill(isOn: true)) }
            }
            .focusSection()
            let unfinished = places.unfinished
            if !unfinished.isEmpty {
                VStack(alignment: .leading, spacing: 28) {
                    Heading(words: "Continue watching")
                    Shelf(items: unfinished)
                }
            }
            Pills {
                if store.hasOwn { topic("For you", nil) }
                ForEach(HomeStore.topics, id: \.self) { topic($0, $0) }
            }
        }
        .task {
            store.begin()
            places.askYouTube()
            Self.loaded = Date()
        }
        .onChange(of: account.isSignedIn) {
            store.open(nil)
            store.load()
            places.askYouTube()
        }
    }

    private func topic(_ words: String, _ topic: String?) -> some View {
        Button(words) {
            // A second press looks for something new.
            if store.topic == topic { store.load(keeps: true) } else { store.open(topic) }
        }
        .buttonStyle(Pill(isOn: store.topic == topic))
    }
}

// MARK: Search

struct SearchPage: View {
    @State private var list = ListModel()
    @State private var words = ""
    @State private var asked = ""
    @State private var suggestions: [String] = []
    @AppStorage("searches") private var saved = ""

    /// The last searches, on this Apple TV only.
    private var recent: [String] { saved.split(separator: "\n").map(String.init) }

    var body: some View {
        FeedPage(list: list, retry: { search(asked) }, more: { list.more(kind: "searchmore") }) {
            let proposals = words.isEmpty ? recent : suggestions
            if !proposals.isEmpty {
                Pills { ForEach(proposals, id: \.self) { proposal in Button(proposal) { words = proposal }.buttonStyle(Pill()) } }
            }
        }
        .searchable(text: $words, prompt: "Search YouTube")
        .onSubmit(of: .search) { search(words) }
        .task(id: words) {
            guard !words.isEmpty else {
                (suggestions, asked, list.feed) = ([], "", Feed())
                return
            }
            // Wait for a short pause between two letters.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            suggestions = await YouTube.shared.suggestions(for: words)
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { search(words) }
        }
        // Only what someone found something with is worth keeping.
        .onChange(of: Cinema.shared.isOpen) { _, isOpen in if isOpen, Stage.shared.tab == .search { remember(asked) } }
    }

    private func search(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query != asked || list.problem != nil else { return }
        asked = query
        list.load { try await YouTube.shared.search(query) }
    }

    private func remember(_ query: String) {
        guard !query.isEmpty else { return }
        saved = ([query] + recent.filter { $0 != query }).prefix(12).joined(separator: "\n")
    }
}

// MARK: Pages of the account

/// Subscriptions, history or the channels someone subscribed to.
struct MinePage: View {
    var page: String
    var title: String
    @State private var list = ListModel()
    @State private var account = Account.shared

    var body: some View {
        FeedPage(list: list, retry: { load() }, more: { list.more(kind: "minemore", account: true) }) {
            Heading(words: title)
            if !account.isSignedIn { SignInCard() }
        }
        .task(id: account.isSignedIn) { if account.isSignedIn { load(keeps: true) } else { list.feed = Feed() } }
    }

    private func load(keeps: Bool = false) {
        list.load(keeps: keeps) { [page] in try await YouTube.shared.mine(page, key: Account.shared.key()) }
    }
}

struct LibraryPage: View {
    @State private var page = "history"
    @State private var account = Account.shared
    @State private var list = ListModel()

    var body: some View {
        FeedPage(list: list, retry: { load() }, more: { list.more(kind: "minemore", account: true) }) {
            Heading(words: "Library")
            if account.isSignedIn {
                Pills {
                    Button("History") { page = "history" }.buttonStyle(Pill(isOn: page == "history"))
                    Button("Subscribed channels") { page = "channels" }.buttonStyle(Pill(isOn: page == "channels"))
                }
            } else {
                SignInCard()
            }
        }
        .task(id: "\(account.isSignedIn) \(page)") { if account.isSignedIn { load() } else { list.feed = Feed() } }
    }

    private func load() {
        list.load { [page] in try await YouTube.shared.mine(page, key: Account.shared.key()) }
    }
}

struct ChannelPage: View {
    var channel: Channel
    @State private var list = ListModel()
    @State private var account = Account.shared
    /// Nothing until YouTube has told.
    @State private var isSubscribed: Bool?
    @Environment(\.palette) private var palette

    var body: some View {
        FeedPage(list: list, retry: { load() }, more: { list.more(kind: "browsemore", change: named) }) {
            HStack(spacing: 36) {
                Avatar(channel: channel, size: 150)
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Text(channel.name).font(.google(46, .bold)).foregroundStyle(palette[.onSurface])
                        if channel.verified {
                            Image(systemName: "checkmark.seal.fill").font(.system(size: 32)).foregroundStyle(palette[.primary]).accessibilityLabel("Verified")
                        }
                    }
                    if account.isSignedIn, let isSubscribed {
                        Button { subscribe(!isSubscribed) } label: {
                            Label(isSubscribed ? "Subscribed" : "Subscribe", systemImage: isSubscribed ? "checkmark" : "plus")
                        }
                        .buttonStyle(Pill(isOn: isSubscribed))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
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

struct PlaylistPage: View {
    var item: Item
    @State private var list = ListModel()
    @Environment(\.palette) private var palette

    var body: some View {
        FeedPage(list: list, isInOrder: true, retry: { load() }, more: { list.more(kind: "browsemore") }) {
            VStack(alignment: .leading, spacing: 10) {
                Text(item.title).font(.google(46, .bold)).foregroundStyle(palette[.onSurface]).lineLimit(2)
                Text([item.channel?.name, item.length].compactMap { $0 }.joined(separator: " · "))
                    .font(.google(27))
                    .foregroundStyle(palette[.onSurfaceVariant])
            }
        }
        .task { if list.feed.isEmpty { load() } }
    }

    private func load() { list.load { [id = item.id] in try await YouTube.shared.playlist(id) } }
}
