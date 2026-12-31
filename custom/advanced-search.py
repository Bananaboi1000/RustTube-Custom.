"""Layer advanced search on the pinned PinchyPlay 0.3.9 upstream."""
from pathlib import Path
import sys

root = Path(sys.argv[1])
sources = root / "app/Sources"

def edit(name, replacements):
    path = sources / name
    code = path.read_text()
    for old, new in replacements:
        assert code.count(old) == 1, f"{name}: unexpected anchor {old[:80]}"
        code = code.replace(old, new)
    path.write_text(code)

(sources / "AdvancedSearch.swift").write_text(r'''
import Foundation
import Observation
import SwiftUI

enum SearchKind: String, CaseIterable, Identifiable {
    case all = "All", video = "Videos", short = "Shorts", channel = "Channels"
    case playlist = "Playlists", movie = "Movies", live = "Live"
    var id: Self { self }
    var code: UInt8 {
        switch self {
        case .all: 0
        case .video, .live: 1
        case .channel: 2
        case .playlist: 3
        case .movie: 4
        case .short: 9
        }
    }
    func matches(_ item: Item) -> Bool {
        switch self {
        case .all, .movie: true // Movies are filtered by YouTube; the parser has no separate movie kind.
        case .video: item.kind == .video
        case .short: item.kind == .short
        case .channel: item.kind == .channel
        case .playlist: item.kind == .playlist
        case .live: item.live
        }
    }
}
enum SearchDuration: String, CaseIterable, Identifiable {
    case any = "Any", short = "Under 3 minutes", medium = "3–20 minutes", long = "Over 20 minutes"
    var id: Self { self }
    var code: UInt8 { switch self { case .any: 0; case .short: 4; case .medium: 5; case .long: 2 } }
}
enum SearchDate: String, CaseIterable, Identifiable {
    case any = "Any time", today = "Today", week = "This week", month = "This month", year = "This year"
    var id: Self { self }
    var code: UInt8 { switch self { case .any: 0; case .today: 2; case .week: 3; case .month: 4; case .year: 5 } }
}
enum SearchOrder: String, CaseIterable, Identifiable {
    case relevance = "Relevance", newest = "Newest first", popularity = "Popularity"
    var id: Self { self }
}
enum SearchWatch: String, CaseIterable, Identifiable {
    case any = "Any", unwatched = "Unwatched", watched = "Watched"
    var id: Self { self }
}

struct AdvancedSearch: Equatable {
    var kind = SearchKind.all
    var duration = SearchDuration.any
    var date = SearchDate.any
    var order = SearchOrder.relevance
    var watch = SearchWatch.any

    // Encode combinations in the existing InnerTube search filter field (protobuf).
    var params: String? {
        var filters: [UInt8] = []
        if date.code != 0 { filters += [0x08, date.code] }
        if kind.code != 0 { filters += [0x10, kind.code] }
        if duration.code != 0 { filters += [0x18, duration.code] }
        if kind == .live { filters += [0x40, 1] }
        var bytes: [UInt8] = []
        if order == .popularity { bytes += [0x08, 3] }
        if !filters.isEmpty { bytes += [0x12, UInt8(filters.count)] + filters }
        return bytes.isEmpty ? nil : Data(bytes).base64EncodedString()
    }

    @MainActor func displayed(_ feed: Feed, places: Places) -> Feed {
        var result = feed
        result.blocks = feed.blocks.compactMap { original in
            var block = original
            block.items = original.items.filter { item in
                guard kind.matches(item) else { return false }
                guard watch != .any else { return true }
                guard item.kind == .video || item.kind == .short else { return false }
                let seen = (item.watched ?? 0) > 0 || (places.share(of: item.id) ?? 0) > 0
                return watch == .watched ? seen : !seen
            }
            return block.items.isEmpty ? nil : block
        }
        guard order == .newest else { return result }
        // YouTube's current web options no longer provide chronological sorting.
        // Sort all pages currently loaded; unparseable dates stay at the end in original order.
        let items = result.blocks.flatMap(\.items)
        let sorted = items.enumerated().sorted { a, b in
            let x = Self.age(a.element.age), y = Self.age(b.element.age)
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
        result.blocks = sorted.isEmpty ? [] : [Block(title: nil, layout: kind == .short ? .shelf : .list, items: sorted)]
        return result
    }

    private static func age(_ label: String?) -> Double {
        guard let label else { return .infinity }
        let words = label.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        for index in words.indices {
            guard let count = Double(String(words[index])), index + 1 < words.count else { continue }
            let unit = words[index + 1]
            if unit.hasPrefix("second") { return count }
            if unit.hasPrefix("minute") { return count * 60 }
            if unit.hasPrefix("hour") { return count * 3600 }
            if unit.hasPrefix("day") { return count * 86400 }
            if unit.hasPrefix("week") { return count * 604800 }
            if unit.hasPrefix("month") { return count * 2629800 }
            if unit.hasPrefix("year") { return count * 31557600 }
        }
        return .infinity
    }
}

struct AdvancedSearchSheet: View {
    @State var options: AdvancedSearch
    var apply: (AdvancedSearch) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Content type") {
                    Picker("Type", selection: $options.kind) {
                        ForEach(SearchKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Watch status", selection: $options.watch) {
                        ForEach(SearchWatch.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
                Section("Refine") {
                    Picker("Duration", selection: $options.duration) {
                        ForEach(SearchDuration.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Upload date", selection: $options.date) {
                        ForEach(SearchDate.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Order", selection: $options.order) {
                        ForEach(SearchOrder.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
                Section {
                    Button("Reset filters") { options = AdvancedSearch() }
                } footer: {
                    Text("Newest first orders the loaded results using available English upload ages. Watch status uses playback history known to this app.")
                }
            }
            .navigationTitle("Search filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply(options); dismiss() }.fontWeight(.semibold) }
            }
        }
    }
}

// The feedback is device-local, not sent to the user's YouTube account.
@MainActor @Observable final class HiddenVideos {
    static let shared = HiddenVideos()
    private(set) var ids = Set(UserDefaults.standard.stringArray(forKey: "customHiddenVideos") ?? [])
    func hide(_ id: String) { ids.insert(id); save() }
    func clear() { ids.removeAll(); save() }
    private func save() { UserDefaults.standard.set(ids.sorted(), forKey: "customHiddenVideos") }
}
'''.lstrip())

edit("YouTube.swift", [
    ('func search(_ query: String) async throws -> Feed { try await feed(Ask(ask: "search", query: query)) }',
     'func search(_ query: String, filter: String? = nil) async throws -> Feed { try await feed(Ask(ask: "search", query: query, filter: filter)) }')
])

edit("Screens.swift", [
    ('    @State private var asked = ""\n    @State private var suggestions:',
     '    @State private var asked = ""\n    @State private var options = AdvancedSearch()\n    @State private var showAdvanced = false\n    @State private var places = Places.shared\n    @State private var hiddenVideos = HiddenVideos.shared\n    @State private var suggestions:'),
    ('            field\n            ZStack {\n                // Stays there',
     '''            HStack(spacing: 0) {
                field
                if !asked.isEmpty && !proposes {
                    Menu {
                        Button("Search filters", systemImage: "slider.horizontal.3") { showAdvanced = true }
                        if options != AdvancedSearch() {
                            Button("Reset filters", systemImage: "arrow.counterclockwise") { apply(AdvancedSearch()) }
                        }
                        if !hiddenVideos.ids.isEmpty {
                            Button("Restore hidden videos", systemImage: "eye") { hiddenVideos.clear() }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(palette[.onSurface])
                            .frame(width: 44, height: 44)
                    }
                    .padding(.trailing, 12)
                    .accessibilityLabel("Search options")
                }
            }
            if !proposes { searchChips }
            ZStack {
                // Stays there'''),
    ('        .background { Ground().ignoresSafeArea() }\n        .onAppear { if asked.isEmpty',
     '''        .background { Ground().ignoresSafeArea() }
        .sheet(isPresented: $showAdvanced) {
            AdvancedSearchSheet(options: options, apply: apply)
                .themed()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onAppear { if asked.isEmpty'''),
    ('''    private var results: some View {
        FeedList(
            feed: list.feed, isLoading: list.isLoading, problem: list.problem, hasStopped: list.hasStopped,
            retry: { search(asked) }, more: { list.more(kind: "searchmore") }
        ) { Color.clear.frame(height: 0) }
    }
''',
     '''    private var searchChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Chip(words: "All", isOn: options.kind == .all && options.watch == .any) {
                    var next = options; next.kind = .all; next.watch = .any; apply(next)
                }
                kindChip(.short)
                watchChip(.unwatched)
                watchChip(.watched)
                kindChip(.video)
                kindChip(.live)
                kindChip(.channel)
                kindChip(.playlist)
            }
            .glassGroup(8)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func kindChip(_ kind: SearchKind) -> some View {
        Chip(words: kind.rawValue, isOn: options.kind == kind && options.watch == .any) {
            var next = options; next.kind = kind; next.watch = .any; apply(next)
        }
    }

    private func watchChip(_ status: SearchWatch) -> some View {
        Chip(words: status.rawValue, isOn: options.watch == status) {
            var next = options; next.kind = .all; next.watch = status; apply(next)
        }
    }

    private func apply(_ next: AdvancedSearch) {
        options = next
        search(asked)
    }

    @ViewBuilder private var results: some View {
        let filtered = options.displayed(list.feed, places: places)
        if filtered.isEmpty && !list.feed.isEmpty {
            VStack(spacing: 16) {
                Text("No matching results on this page.").font(.words)
                    .foregroundStyle(palette[.onSurfaceVariant])
                if list.feed.more != nil {
                    Button("Load more results") { list.more(kind: "searchmore") }
                        .buttonStyle(MaterialButton())
                }
                Spacer()
            }.padding(24)
        } else {
            FeedList(
                feed: filtered, isLoading: list.isLoading, problem: list.problem,
                hasStopped: list.hasStopped, showsRequestedShorts: options.kind == .short,
                retry: { search(asked) }, more: { list.more(kind: "searchmore") }
            ) { Color.clear.frame(height: 0) }
        }
    }
'''),
    ('        words = query\n        asked = query', '        if asked != query { options = AdvancedSearch() }\n        words = query\n        asked = query'),
    ('        list.load { try await YouTube.shared.search(query) }',
     '        let params = options.params\n        list.load { try await YouTube.shared.search(query, filter: params) }')
])

edit("Lists.swift", [
    ('                Button("Add to queue", systemImage: "text.badge.plus") { PlayerModel.shared.add(item, first: false) }',
     '''                Button("Add to queue", systemImage: "text.badge.plus") { PlayerModel.shared.add(item, first: false) }
                Button("Not interested (hide here)", systemImage: "eye.slash") { HiddenVideos.shared.hide(item.id) }'''),
    ('    var hasStopped = false\n    var retry:', '    var hasStopped = false\n    var showsRequestedShorts = false\n    var retry:'),
    ('    @AppStorage("hidesShorts") private var hidesShorts = false\n',
     '    @AppStorage("hidesShorts") private var hidesShorts = false\n    @State private var hiddenVideos = HiddenVideos.shared\n'),
    ('        guard hidesShorts || filters && !features.words.isEmpty else { return feed.blocks }',
     '        let omitShorts = hidesShorts && !showsRequestedShorts\n        guard omitShorts || filters && !features.words.isEmpty || !hiddenVideos.ids.isEmpty else { return feed.blocks }'),
    ('            block.items.removeAll { hidesShorts && $0.kind == .short || filters && features.hides($0) }',
     '            block.items.removeAll { hiddenVideos.ids.contains($0.id) || omitShorts && $0.kind == .short || filters && features.hides($0) }')
])
print("Advanced search and local video hiding applied.")
