// The door for a tweak that was put into the app, like RustTube Extra. The tweak says
// what it has, and RustTube shows it in its own look. Without a tweak nothing of this
// can be seen. Objective-C finds everything by the names in `@objc`.

import AVFoundation
import SwiftUI

@MainActor @Observable @objc(RustTubeDoor)
final class Door: NSObject {
    @objc static let shared = Door()

    /// Sent when another video was opened, and when it was closed.
    static let videoChanged = Notification.Name("RustTubeVideoDidChange")

    struct Extra: Identifiable {
        var id: String
        var icon: String
        var name: String
        var action: () -> Void
    }

    /// Something to press while the video plays, like "Skip sponsor".
    struct Answer {
        var words: String
        var icon: String
        var action: () -> Void
    }

    /// A stretch of the video, in seconds.
    struct Mark: Equatable {
        var start: Double
        var end: Double
        var color: Color
    }

    struct Topic: Identifiable {
        var id: String
        var words: String?
        var rows: [Setting]
    }

    struct Setting: Identifiable {
        struct Choice: Hashable {
            var name: String
            var value: Int
        }

        var id: String
        var name: String
        var words: String
        var color: Color?
        var value: Int
        /// None means a switch.
        var choices: [Choice]
    }

    /// The name of the tweak, or nothing while there is none.
    private(set) var name: String?
    private(set) var about = ""
    private(set) var topics: [Topic] = []
    private(set) var buttons: [Extra] = []
    private(set) var answer: Answer?
    private(set) var marks: [Mark] = []
    @ObservationIgnored private var settings: () -> [[String: Any]] = { [] }
    @ObservationIgnored private var change: (String, Any) -> Void = { _, _ in }

    // MARK: What the tweak can see

    @objc var player: AVPlayer { PlayerModel.shared.player }
    /// An empty one: older tweaks opened PiP with it, and the app does that itself now. Two of
    /// them for one video would get in each other's way.
    @objc let layer = AVPlayerLayer()
    @objc var video: String? { PlayerModel.shared.item?.id }
    /// Where the video is, or -1 while it is still being opened.
    @objc var seconds: Double { PlayerModel.shared.isSettled ? PlayerModel.shared.seconds : -1 }

    // MARK: What the tweak can do

    /// Asked when the app goes to the background: does something still show the picture?
    @ObservationIgnored @objc var keepsPicture: (() -> Bool)?

    /// `settings` gives a list of topics: `title`, `words` and `rows`. A row has `key`, `name`,
    /// `words`, `value` and maybe `color` and `choices`, each with `name` and `value`.
    @objc(enter:about:settings:change:)
    func enter(_ name: String, about: String, settings: @escaping () -> [[String: Any]], change: @escaping (String, Any) -> Void) {
        (self.name, self.about, self.settings, self.change) = (name, about, settings, change)
        read()
    }

    /// Without an action the button goes away.
    @objc(setButton:icon:name:action:)
    func setButton(_ id: String, icon: String, name: String, action: (() -> Void)?) {
        buttons.removeAll { $0.id == id }
        // The tweak's own PiP
        guard id != "window" else { return }
        if let action { buttons.append(Extra(id: id, icon: icon, name: name, action: action)) }
    }

    /// Without words it goes away.
    @objc(offer:icon:action:)
    func offer(_ words: String?, icon: String?, action: (() -> Void)?) {
        withAnimation(Motion.spatialFast) {
            if let words, let action { answer = Answer(words: words, icon: icon ?? "forward.end.fill", action: action) } else { answer = nil }
        }
    }

    /// Each has `start`, `end` and `color`.
    @objc(setMarks:)
    func setMarks(_ marks: [[String: Any]]) {
        self.marks = marks.compactMap { mark in
            guard let start = mark["start"] as? Double, let end = mark["end"] as? Double, let color = mark["color"] as? UIColor else { return nil }
            return Mark(start: start, end: end, color: Color(uiColor: color))
        }
    }

    @objc(seek:)
    func seek(_ seconds: Double) { PlayerModel.shared.seek(to: seconds) }

    /// Shows the large player.
    @objc func open() { PlayerModel.shared.isOpen = true }

    // MARK: Settings

    func set(_ setting: Setting, _ value: Int) {
        change(setting.id, setting.choices.isEmpty ? NSNumber(value: value != 0) : NSNumber(value: value))
        read()
    }

    private func read() {
        let ofPiP: Set = ["YTKACE.Preference.Player.PiP", "RTX.RustTube.WindowOnLeave"]
        topics = settings().map { topic in
            Topic(
                id: topic["title"] as? String ?? "", words: topic["words"] as? String,
                rows: (topic["rows"] as? [[String: Any]] ?? []).compactMap { row in
                    guard let key = row["key"] as? String, !ofPiP.contains(key), let name = row["name"] as? String else { return nil }
                    let choices = (row["choices"] as? [[String: Any]] ?? []).compactMap { choice -> Setting.Choice? in
                        guard let name = choice["name"] as? String, let value = choice["value"] as? Int else { return nil }
                        return Setting.Choice(name: name, value: value)
                    }
                    return Setting(
                        id: key, name: name, words: row["words"] as? String ?? "",
                        color: (row["color"] as? UIColor).map { Color(uiColor: $0) },
                        value: (row["value"] as? NSNumber)?.intValue ?? 0, choices: choices
                    )
                }
            )
        }.filter { !$0.rows.isEmpty }
    }
}

/// The settings of the tweak.
struct ExtraPage: View {
    @State private var door = Door.shared
    @Environment(\.palette) private var palette
    @Environment(\.isGlass) private var isGlass

    var body: some View {
        Page(title: door.name ?? "") {
            Text(said(door.about)).font(.words).foregroundStyle(palette[.onSurfaceVariant]).padding(.horizontal, 16)
            ForEach(door.topics) { topic in
                Rows(title: topic.id) { ForEach(topic.rows) { row($0) } }
                if let words = topic.words, !words.isEmpty {
                    Text(said(words)).font(.small).foregroundStyle(palette[.onSurfaceVariant]).padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ setting: Door.Setting) -> some View {
        if setting.choices.isEmpty {
            Toggle(isOn: Binding(get: { setting.value != 0 }, set: { door.set(setting, $0 ? 1 : 0) })) {
                Explained(name: setting.name, words: setting.words)
            }
            .toggleStyle(MaterialSwitch())
            .row(palette)
        } else {
            HStack(spacing: 12) {
                if let color = setting.color { Circle().fill(color).frame(width: 12, height: 12).accessibilityHidden(true) }
                Explained(name: setting.name, words: setting.words)
                Spacer(minLength: 8)
                Menu {
                    Picker(said(setting.name), selection: Binding(get: { setting.value }, set: { door.set(setting, $0) })) {
                        ForEach(setting.choices, id: \.self) { Text(said($0.name)).tag($0.value) }
                    }
                } label: {
                    Text(said(setting.choices.first { $0.value == setting.value }?.name ?? "Off"))
                        .font(.label)
                        .lineLimit(1)
                        .foregroundStyle(palette[.onSecondaryContainer])
                        .padding(.horizontal, 14)
                        .frame(minWidth: 64, minHeight: 36)
                        .background(palette[.secondaryContainer].opacity(isGlass ? 0.6 : 1), in: Capsule())
                }
            }
            .row(palette)
        }
    }
}
