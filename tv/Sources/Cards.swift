// Cards and buttons for a remote: what is chosen comes forward.

import SwiftUI

/// The size of things on a television, seen from the sofa.
enum Size {
    /// Four in a row, with room between them for the one that comes forward.
    static let card: CGFloat = 400
    static let gap: CGFloat = 44
}

/// Only the label of the button moves, see [Lifted].
struct Bare: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.isOff ? 0.96 : 1)
            .animation(Motion.spatialFast, value: configuration.isPressed)
    }
}

/// Comes forward while its button is chosen.
private struct Lifted<Edge: InsettableShape>: ViewModifier {
    var edge: Edge
    @Environment(\.isFocused) private var isFocused
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .clipShape(edge)
            .overlay { edge.inset(by: -8).stroke(palette[.primary], lineWidth: 6).opacity(isFocused ? 1 : 0) }
            .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 26, y: 16)
            .scaleEffect(isFocused && !Motion.isOff ? 1.07 : 1)
            .animation(Motion.spatialFast, value: isFocused)
    }
}

/// The words below a picture. They make room for it.
private struct Words: View {
    var title: String
    var details: String
    var lines = 2
    @Environment(\.isFocused) private var isFocused
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.google(27, .semibold)).foregroundStyle(palette[.onSurface]).lineLimit(lines)
            if !details.isEmpty { Text(details).font(.google(22)).foregroundStyle(palette[.onSurfaceVariant]).lineLimit(1) }
        }
        .multilineTextAlignment(.leading)
        .offset(y: isFocused && !Motion.isOff ? 12 : 0)
        .animation(Motion.spatialFast, value: isFocused)
    }
}

/// Anything from a list, in the shape that fits to it.
struct Card: View {
    var item: Item
    /// What plays after it.
    var rest: [Item] = []

    var body: some View {
        switch item.kind {
        case .channel: ChannelCard(item: item)
        case .short: ShortCard(item: item)
        case .video, .playlist: VideoCard(item: item, rest: rest)
        }
    }
}

struct VideoCard: View {
    var item: Item
    var width = Size.card
    var rest: [Item] = []

    var body: some View {
        Button { Stage.shared.open(item, then: rest) } label: {
            VStack(alignment: .leading, spacing: 18) {
                Picture(address: item.thumbnail, width: width)
                    .frame(width: width, height: width * 9 / 16)
                    .overlay(alignment: .bottomTrailing) { Length(item: item) }
                    .overlay(alignment: .bottom) { Share(video: item.id) }
                    .modifier(Lifted(edge: RoundedRectangle(cornerRadius: 22, style: .continuous)))
                Words(title: item.title, details: [item.channel?.name, item.details].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(Bare())
        .modifier(MoreToDo(item: item, rest: rest))
        .accessibilityElement(children: .combine)
    }
}

private struct ShortCard: View {
    var item: Item
    private let width: CGFloat = 230

    var body: some View {
        Button { Stage.shared.open(item) } label: {
            VStack(alignment: .leading, spacing: 18) {
                Picture(address: item.thumbnail, width: width * 1.8)
                    .frame(width: width, height: width * 16 / 9)
                    .modifier(Lifted(edge: RoundedRectangle(cornerRadius: 22, style: .continuous)))
                Words(title: item.title, details: item.views ?? "").frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(Bare())
        .modifier(MoreToDo(item: item))
        .accessibilityElement(children: .combine)
    }
}

private struct ChannelCard: View {
    var item: Item

    var body: some View {
        Button { Stage.shared.open(item) } label: {
            VStack(spacing: 22) {
                Avatar(channel: item.channel ?? Channel(name: item.title, id: item.id, avatar: item.thumbnail, verified: false), size: 200)
                    .modifier(Lifted(edge: Circle()))
                Words(title: item.title, details: "", lines: 1).frame(width: 260)
            }
            .frame(width: Size.card)
        }
        .buttonStyle(Bare())
        .accessibilityElement(children: .combine)
    }
}

/// What a long press on the remote offers.
private struct MoreToDo: ViewModifier {
    var item: Item
    var rest: [Item] = []

    func body(content: Content) -> some View {
        content.contextMenu {
            if item.kind != .playlist {
                Button("Play from the start", systemImage: "gobackward") { Cinema.shared.open(item, then: rest, fromStart: true) }
            }
            if let channel = item.channel, let id = channel.id, id != Stage.shared.channel?.id {
                Button("Go to channel", systemImage: "person.crop.circle") { Stage.shared.show(.channel(channel)) }
            }
        }
    }
}

private struct Length: View {
    var item: Item
    @Environment(\.palette) private var palette

    var body: some View {
        if let words = item.live ? "Live" : item.length {
            Text(words)
                .font(.google(20, .semibold).monospacedDigit())
                .foregroundStyle(item.live ? palette[.onPrimary] : .white)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(item.live ? palette[.primary] : .black.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(14)
        }
    }
}

/// How far a video was watched.
private struct Share: View {
    var video: String
    @State private var places = Places.shared
    @Environment(\.palette) private var palette

    var body: some View {
        if let share = places.share(of: video), share > 0.02 {
            GeometryReader { area in
                Rectangle().fill(.black.opacity(0.5))
                Rectangle().fill(palette[.primary]).frame(width: area.size.width * share)
            }
            .frame(height: 8)
            .accessibilityLabel("\(Int(share * 100)) percent watched")
        }
    }
}

/// A button with words in it.
struct Pill: ButtonStyle {
    var isOn = false
    /// Stands out also on a colored ground.
    var isStrong = false

    func makeBody(configuration: Configuration) -> some View { Shape(configuration: configuration, isOn: isOn, isStrong: isStrong) }

    private struct Shape: View {
        var configuration: ButtonStyleConfiguration
        var isOn: Bool
        var isStrong: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.palette) private var palette

        private var tones: (words: Tone, ground: Tone) {
            if isStrong { return isFocused ? (.surface, .onSurface) : (.onPrimary, .primary) }
            if isFocused { return (.onPrimary, .primary) }
            return isOn ? (.onSecondaryContainer, .secondaryContainer) : (.onSurfaceVariant, .surfaceHigh)
        }

        var body: some View {
            configuration.label
                .font(.google(27, .semibold))
                .lineLimit(1)
                .foregroundStyle(palette[tones.words])
                .padding(.horizontal, 34)
                .frame(minHeight: 66)
                .background(palette[tones.ground], in: Capsule())
                .scaleEffect(Motion.isOff ? 1 : configuration.isPressed ? 0.96 : isFocused ? 1.08 : 1)
                .animation(Motion.spatialFast, value: isFocused)
                .animation(Motion.spatialFast, value: configuration.isPressed)
                .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

/// Buttons in a row that can be longer than the screen.
struct Pills<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal) { HStack(spacing: 22) { content }.padding(.vertical, 12) }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .focusSection()
    }
}
