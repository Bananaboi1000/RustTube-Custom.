// What happens while a video plays: jumping over sponsors, what comes next, when
// to stop. The person decides about each of them.

import Network
import Observation
import SwiftUI

/// A kind of part SponsorBlock knows.
struct SkipKind: Identifiable {
    var id: String
    var name: String
    var words: String
    var color: Color

    static let all = [
        SkipKind(id: "sponsor", name: "Sponsors", words: "Paid advertising inside the video", color: Color(hex: "#00d400")),
        SkipKind(id: "selfpromo", name: "Self-promotion", words: "Merchandise, donations, shout-outs", color: Color(hex: "#ffff00")),
        SkipKind(id: "interaction", name: "Reminders", words: "\"Like and subscribe\"", color: Color(hex: "#cc00ff")),
        SkipKind(id: "intro", name: "Intros", words: "Animations and pauses without content", color: Color(hex: "#00ffff")),
        SkipKind(id: "outro", name: "Endings", words: "Credits and end cards", color: Color(hex: "#5b7bff")),
        SkipKind(id: "preview", name: "Previews", words: "What comes later, or what was before", color: Color(hex: "#008fd6")),
        SkipKind(id: "hook", name: "Greetings", words: "Teasers and hellos at the start", color: Color(hex: "#8f7bff")),
        SkipKind(id: "music_offtopic", name: "Talking in music videos", words: "Everything that is not the song", color: Color(hex: "#ff9900")),
        SkipKind(id: "filler", name: "Side stories", words: "Jokes and detours. Skips a lot", color: Color(hex: "#7300ff")),
    ]

    static func color(of id: String) -> Color { all.first { $0.id == id }?.color ?? .white }
    static func name(of id: String) -> String { all.first { $0.id == id }?.name ?? "Part" }
}

@MainActor @Observable
final class Watching {
    static let shared = Watching()

    enum Skip: String, CaseIterable {
        case auto, ask, off

        var name: String {
            switch self {
            case .auto: "Skip"
            case .ask: "Ask"
            case .off: "Off"
            }
        }
    }

    private(set) var skips: [String: String]
    var showsDislikes: Bool { didSet { save(showsDislikes, "showsDislikes") } }
    var autoplays: Bool { didSet { save(autoplays, "autoplays") } }
    var goesOn: Bool { didSet { save(goesOn, "goesOn") } }
    var usualSpeed: Double { didSet { save(usualSpeed, "usualSpeed") } }
    /// The tallest picture on Wi-Fi and on mobile data, 0 for automatic.
    var wifiHeight: Int { didSet { save(wifiHeight, "wifiHeight") } }
    var mobileHeight: Int { didSet { save(mobileHeight, "mobileHeight") } }

    fileprivate(set) var isMobile = false
    @ObservationIgnored private let network = NWPathMonitor()

    private init() {
        let saved = UserDefaults.standard
        saved.register(defaults: ["showsDislikes": true, "autoplays": true, "goesOn": true, "usualSpeed": 1.0])
        skips = saved.dictionary(forKey: "skips") as? [String: String] ?? ["sponsor": "auto", "selfpromo": "ask", "interaction": "ask"]
        showsDislikes = saved.bool(forKey: "showsDislikes")
        autoplays = saved.bool(forKey: "autoplays")
        goesOn = saved.bool(forKey: "goesOn")
        usualSpeed = saved.double(forKey: "usualSpeed")
        wifiHeight = saved.integer(forKey: "wifiHeight")
        mobileHeight = saved.integer(forKey: "mobileHeight")
        network.pathUpdateHandler = { path in
            let isMobile = path.isExpensive
            Task { @MainActor in Watching.shared.isMobile = isMobile }
        }
        network.start(queue: .global(qos: .utility))
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    func skip(_ kind: String) -> Skip { skips[kind].flatMap { Skip(rawValue: $0) } ?? .off }

    func set(_ kind: String, _ skip: Skip) {
        skips[kind] = skip.rawValue
        save(skips, "skips")
    }

    /// Only what is wanted is asked for.
    var wantedKinds: [String] { SkipKind.all.map(\.id).filter { skip($0) != .off } }
    var autoKinds: [String] { SkipKind.all.map(\.id).filter { skip($0) == .auto } }

    var usualLimit: Int? {
        let height = isMobile ? mobileHeight : wifiHeight
        return height > 0 ? height : nil
    }
}

/// Where a video was left, on this phone only.
@MainActor
enum Places {
    private static let key = "places"

    static func of(_ video: String) -> Double? {
        guard Watching.shared.goesOn, let all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] else { return nil }
        return all[video]
    }

    static func keep(_ video: String, at seconds: Double, of length: Double) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        // Hardly begun and nearly finished both mean: next time from the start.
        let counts = seconds > 15 && length > 60 && seconds < length * 0.95
        all[video] = counts && Watching.shared.goesOn ? seconds : nil
        if all.count > 300, let any = all.keys.first(where: { $0 != video }) { all[any] = nil }
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// When the video should stop by itself.
enum Sleep: Hashable {
    case never
    case minutes(Int)
    case end

    var name: String {
        switch self {
        case .never: "Off"
        case .minutes(let minutes): "\(minutes) minutes"
        case .end: "End of the video"
        }
    }

    static let all: [Sleep] = [.never, .minutes(15), .minutes(30), .minutes(45), .minutes(60), .end]
}

struct WatchingPage: View {
    @State private var watching = Watching.shared
    @Environment(\.palette) private var palette

    var body: some View {
        Page(title: "Watching") {
            Rows(title: "Jump over") {
                ForEach(SkipKind.all) { kind in kindRow(kind) }
            }
            Rows(title: "Playing") {
                toggle("Autoplay", "The next video starts by itself.", $watching.autoplays)
                toggle("Go on where you stopped", "Remembered on this iPhone.", $watching.goesOn)
                toggle("Dislikes", "From Return YouTube Dislike, which gets to know the video.", $watching.showsDislikes)
            }
            Rows(title: "Usual quality and speed") {
                choice("On Wi-Fi", $watching.wifiHeight, [0, 2160, 1440, 1080, 720, 480, 360], height)
                choice("On mobile data", $watching.mobileHeight, [0, 1080, 720, 480, 360, 240, 144], height)
                choice("Speed", $watching.usualSpeed, [0.75, 1, 1.25, 1.5, 1.75, 2]) { $0 == 1 ? "Normal" : "\($0.formatted())×" }
            }
            Text("Which parts to skip is found by the SponsorBlock community. It only gets four letters of a scrambled video id, so it can't tell what you watch.")
                .font(.small)
                .foregroundStyle(palette[.onSurfaceVariant])
                .padding(.horizontal, 16)
        }
    }

    private func height(_ height: Int) -> String { height == 0 ? "Automatic" : "Up to \(height)p" }

    private func kindRow(_ kind: SkipKind) -> some View {
        let skip = watching.skip(kind.id)
        return HStack(spacing: 12) {
            Circle().fill(kind.color).frame(width: 12, height: 12).accessibilityHidden(true)
            Explained(name: kind.name, words: kind.words)
            Spacer(minLength: 8)
            Menu {
                Picker(kind.name, selection: Binding(get: { skip }, set: { watching.set(kind.id, $0) })) {
                    ForEach(Watching.Skip.allCases, id: \.self) { Text($0.name).tag($0) }
                }
            } label: {
                Text(skip.name)
                    .font(.label)
                    .foregroundStyle(skip == .off ? palette[.onSurfaceVariant] : palette[.onSecondaryContainer])
                    .frame(width: 64, height: 36)
                    .background(skip == .off ? palette[.surfaceHighest] : palette[.secondaryContainer], in: Capsule())
            }
        }
        .row(palette)
    }

    private func toggle(_ name: String, _ words: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Explained(name: name, words: words) }.toggleStyle(MaterialSwitch()).row(palette)
    }

    private func choice<Value: Hashable>(
        _ name: String, _ value: Binding<Value>, _ all: [Value], _ words: @escaping (Value) -> String
    ) -> some View {
        Menu {
            Picker(name, selection: value) { ForEach(all, id: \.self) { Text(words($0)).tag($0) } }
        } label: {
            HStack {
                Text(name).font(.title2).foregroundStyle(palette[.onSurface])
                Spacer()
                Text(words(value.wrappedValue)).font(.label).foregroundStyle(palette[.primary])
            }
            .row(palette)
        }
    }
}
