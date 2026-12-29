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
        // What came before the first full row. It belongs below that one.
        var held: [Block] = []
        func lay(_ count: Int) {
            guard count > 0 else { return }
            all.append(Block(title: nil, layout: .list, items: Array(waiting.prefix(count))))
            waiting.removeFirst(count)
        }
        func layRows() { lay(waiting.count - waiting.count % Self.columns) }
        for var block in list.feed.blocks {
            if watching.hidesShorts { block.items.removeAll { $0.kind == .short } }
            if block.items.isEmpty { continue }
            if block.layout == .list, block.title == nil {
                waiting += block.items
                if !held.isEmpty, waiting.count >= Self.columns {
                    lay(Self.columns)
                    all += held
                    held = []
                }
            } else {
                layRows()
                if all.isEmpty { held.append(block) } else { all.append(block) }
            }
        }
        // The last row waits for more, so that no card has to move when that comes.
        if list.feed.more == nil || list.hasStopped || !held.isEmpty { lay(waiting.count) } else { layRows() }
        all += held
        if all.isEmpty { lay(waiting.count) }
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
                    ProgressView().scaleEffect(1.6)
                        .frame(maxWidth: .infinity, minHeight: list.feed.isEmpty ? 400 : 120)
                        // Something has to be chosen while a page has nothing else yet.
                        .focusable(list.feed.isEmpty)
                } else if list.hasStopped {
                    Trouble(words: "The next part didn't come.", retry: more)
                } else if let next = list.feed.more {
                    // Asks by itself, also when a part had nothing in it that is shown.
                    ProgressView().scaleEffect(1.6).frame(maxWidth: .infinity, minHeight: 120).id(next).onAppear(perform: more)
                } else if blocks.isEmpty, !list.feed.isEmpty {
                    Text("There are only Shorts here, and they are hidden.")
                        .font(.google(30))
                        .foregroundStyle(palette[.onSurfaceVariant])
                        .frame(maxWidth: .infinity, minHeight: 260)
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
    @State private var watching = Watching.shared
    @Environment(\.palette) private var palette

    /// Yesterday's recommendations are of no use.
    static func refreshIfOld() {
        let store = HomeStore.shared
        guard store.asked != .distantPast, -store.asked.timeIntervalSinceNow > 3600, !Cinema.shared.isOpen else { return }
        store.load(keeps: true)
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
            let unfinished = places.unfinished.filter { !watching.hidesShorts || $0.kind != .short }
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
                Pills {
                    ForEach(proposals, id: \.self) { proposal in
                        Button(proposal) {
                            // They stay, or the chosen button would go away.
                            suggestions = proposals
                            words = proposal
                            search(proposal)
                        }
                        .buttonStyle(Pill())
                    }
                }
            }
        }
        .searchable(text: $words, prompt: "Search YouTube")
        .onSubmit(of: .search) { search(words) }
        .task(id: words) {
            guard !words.isEmpty else {
                (suggestions, asked) = ([], "")
                return list.clear()
            }
            // Wait for a short pause between two letters.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let words = words
            // Slow suggestions must not hold up the search.
            async let new = YouTube.shared.suggestions(for: words)
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            search(words)
            let found = await new
            if !Task.isCancelled, !found.isEmpty { suggestions = found }
        }
        // Only what someone found something with is worth keeping.
        .onChange(of: Cinema.shared.isOpen) { _, isOpen in if isOpen, Stage.shared.tab == .search { remember(asked) } }
        .onChange(of: Stage.shared.paths[.search]?.count ?? 0) { old, new in if new > old { remember(asked) } }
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
    /// What there is to choose from, with the names of the pages in the core.
    var pages: [(id: String, name: String)]
    var title: String
    @State private var page: String
    @State private var list = ListModel()
    @State private var account = Account.shared
    /// What the list shows, and since when. Coming back to a tab must not lose the place.
    @State private var shown = ""
    @State private var since = Date.distantPast

    init(title: String, pages: [(id: String, name: String)]) {
        (self.title, self.pages) = (title, pages)
        _page = State(initialValue: pages[0].id)
    }

    private var wish: String { "\(account.round) \(page)" }

    var body: some View {
        FeedPage(list: list, retry: { load() }, more: { list.more(kind: "minemore", account: true) }) {
            Heading(words: title)
            if !account.isSignedIn {
                SignInCard()
            } else if pages.count > 1 {
                Pills {
                    ForEach(pages, id: \.id) { one in
                        Button(one.name) { page = one.id }.buttonStyle(Pill(isOn: page == one.id))
                    }
                }
            }
        }
        .task(id: wish) {
            guard account.isSignedIn else {
                shown = ""
                return list.clear()
            }
            let isSame = wish == shown
            guard !isSame || list.feed.isEmpty || -since.timeIntervalSinceNow > 3600 else { return }
            load(keeps: isSame)
        }
    }

    private func load(keeps: Bool = false) {
        (shown, since) = (wish, Date())
        list.load(keeps: keeps) { [page] in try await YouTube.shared.mine(page, key: Account.shared.key()) }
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
