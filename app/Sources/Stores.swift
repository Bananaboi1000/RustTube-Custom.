// The lists behind the screens. The iPhone and the Apple TV app both use this.

import Observation
import SwiftUI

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

    /// Empty again, and whatever is on its way is not wanted anymore.
    func clear() {
        loading?.cancel()
        (feed, isLoading, problem, hasStopped) = (Feed(), false, nil, false)
    }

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
    /// When YouTube was asked last.
    @ObservationIgnored private(set) var asked = Date.distantPast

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
        asked = Date()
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
