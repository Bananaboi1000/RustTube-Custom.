import Foundation
import Observation
import SwiftUI

/// Search order is carried through YouTube's own search request; subsequent pages
/// already have the selected order in their continuation token.
enum SearchOrder: String, CaseIterable, Identifiable, Sendable {
    case relevance, newest, views
    var id: Self { self }
    var title: String {
        switch self {
        case .relevance: "Relevance"
        case .newest: "Most recent"
        case .views: "Most viewed"
        }
    }
    var filter: String? {
        switch self {
        case .relevance: nil
        case .newest: "CAI%3D"
        case .views: "CAM%3D"
        }
    }
}

/// Private, on-device home feed choices; not sent to YouTube or applied to searches.
@MainActor @Observable
final class HomeFeedback {
    static let shared = HomeFeedback()
    private static let videoKey = "customHiddenVideos"
    private static let channelKey = "customHiddenChannels"
    private(set) var videos: Set<String>
    private(set) var channels: Set<String>
    private(set) var last: Choice?

    enum Choice {
        case video(String)
        case channel(String)
    }

    private init() {
        videos = Set(UserDefaults.standard.stringArray(forKey: Self.videoKey) ?? [])
        channels = Set(UserDefaults.standard.stringArray(forKey: Self.channelKey) ?? [])
    }

    private func save() {
        UserDefaults.standard.set(Array(videos).sorted(), forKey: Self.videoKey)
        UserDefaults.standard.set(Array(channels).sorted(), forKey: Self.channelKey)
    }

    func hides(_ item: Item) -> Bool {
        if videos.contains(item.id) { return true }
        guard let id = item.channel?.id else { return false }
        return channels.contains(id)
    }

    func hide(_ item: Item) {
        guard videos.insert(item.id).inserted else { return }
        last = .video(item.id)
        save()
    }

    func hideChannel(_ item: Item) {
        guard let id = item.channel?.id, !id.isEmpty, channels.insert(id).inserted else { return }
        last = .channel(id)
        save()
    }

    func undo() {
        switch last {
        case .video(let id): videos.remove(id)
        case .channel(let id): channels.remove(id)
        case nil: return
        }
        last = nil
        save()
    }

    func clear() {
        videos.removeAll()
        channels.removeAll()
        last = nil
        save()
    }

    var count: Int { videos.count + channels.count }
}

extension EnvironmentValues {
    @Entry var showsHomeFeedback = false
}

/// A compact action menu in RustTube's existing card style.
struct HomeFeedbackMenu: View {
    var item: Item
    @Environment(\.palette) private var palette

    var body: some View {
        Menu {
            HomeFeedbackActions(item: item)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 21))
                .frame(width: 44, height: 44)
                .foregroundStyle(palette[.onSurfaceVariant])
        }
        .accessibilityLabel("Recommendation options")
    }
}

struct HomeFeedbackActions: View {
    var item: Item

    var body: some View {
        Button("Not interested", systemImage: "hand.thumbsdown") {
            withAnimation(Motion.spatial) { HomeFeedback.shared.hide(item) }
        }
        if let id = item.channel?.id, !id.isEmpty {
            Button("Don't recommend channel", systemImage: "eye.slash") {
                withAnimation(Motion.spatial) { HomeFeedback.shared.hideChannel(item) }
            }
        }
    }
}
