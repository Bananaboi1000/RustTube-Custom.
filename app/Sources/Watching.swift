// What happens while a video plays: where it goes on, what comes next, when to stop.
// The person decides about each of them.

import Network
import Observation
import SwiftUI

@MainActor @Observable
final class Watching {
    static let shared = Watching()

    var showsDislikes: Bool { didSet { save(showsDislikes, "showsDislikes") } }
    var autoplays: Bool { didSet { save(autoplays, "autoplays") } }
    var goesOn: Bool {
        didSet {
            save(goesOn, "goesOn")
            if !goesOn { Places.shared.forget() }
        }
    }
    /// Full screen follows how the phone is held.
    var turnsAlong: Bool {
        didSet {
            save(turnsAlong, "turnsAlong")
            Turning.follow(PlayerModel.shared.item != nil && PlayerModel.shared.isOpen)
        }
    }
    /// "original", "phone" or a language, see `Voice.wish`.
    var voice: String {
        didSet {
            save(voice, "voice")
            Task { await YouTube.shared.forgetPlayers() }
        }
    }
    static let languages = ["en", "fr", "es", "de", "pt", "it", "nl", "pl", "ru", "uk", "tr", "ar", "hi", "id", "ja", "ko", "zh"]
    static let voices = ["original", "phone"] + languages
    var usualSpeed: Double { didSet { save(usualSpeed, "usualSpeed") } }
    /// The tallest picture on Wi-Fi and on mobile data, 0 for automatic.
    var wifiHeight: Int { didSet { save(wifiHeight, "wifiHeight") } }
    var mobileHeight: Int { didSet { save(mobileHeight, "mobileHeight") } }

    fileprivate(set) var isMobile = false
    @ObservationIgnored private let network = NWPathMonitor()

    private init() {
        let saved = UserDefaults.standard
        saved.register(defaults: ["showsDislikes": true, "autoplays": true, "goesOn": true, "turnsAlong": true, "usualSpeed": 1.0])
        showsDislikes = saved.bool(forKey: "showsDislikes")
        autoplays = saved.bool(forKey: "autoplays")
        goesOn = saved.bool(forKey: "goesOn")
        turnsAlong = saved.bool(forKey: "turnsAlong")
        voice = saved.string(forKey: "voice") ?? "original"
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

    var usualLimit: Int? {
        let height = isMobile ? mobileHeight : wifiHeight
        return height > 0 ? height : nil
    }
}

/// Where each video was left: on this phone, and in other apps with the same account.
@MainActor @Observable
final class Places {
    static let shared = Places()

    struct Place: Codable {
        var item: Item
        var seconds: Double
        var length: Double
        var when = Date()

        var share: Double { length > 0 ? min(seconds / length, 1) : 0 }
        var isDone: Bool { share >= 0.95 }
    }

    /// What the lists show. It changes when a video is left, not while it plays, so
    /// that the lists have nothing to do meanwhile.
    private(set) var all: [String: Place] = [:]

    /// What the lists of the account say. Only in percent, and not kept on the disk.
    private struct Told {
        var share: Double
        var when = Date()
    }

    private var told: [String: Told] = [:]
    private var history: [Item] = []
    @ObservationIgnored private var asked = Date.distantPast

    @ObservationIgnored private let file = URL.applicationSupportDirectory.appending(path: "places.json")
    /// Only the video that plays: quick to write every few seconds, and still there when
    /// the app is ended without a warning.
    @ObservationIgnored private let current = URL.applicationSupportDirectory.appending(path: "place.json")

    private init() {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        let reader = JSONDecoder()
        if let data = try? Data(contentsOf: file) { all = (try? reader.decode([String: Place].self, from: data)) ?? [:] }
        if let data = try? Data(contentsOf: current), let place = try? reader.decode(Place.self, from: data) {
            all[place.item.id] = place
            write()
        }
    }

    /// Reads the account's history, so that a video goes on where YouTube's own app
    /// stopped.
    func askYouTube() {
        guard Account.shared.isSignedIn, Watching.shared.goesOn, -asked.timeIntervalSinceNow > 30 else { return }
        asked = Date()
        Task {
            guard let key = try? await Account.shared.key(), let feed = try? await YouTube.shared.mine("history", key: key) else {
                asked = .distantPast
                return
            }
            guard Account.shared.isSignedIn else { return }
            history = feed.blocks.flatMap(\.items).filter { $0.kind == .video && !$0.live }
        }
    }

    func hear(_ feed: Feed) {
        guard Watching.shared.goesOn, Account.shared.isSignedIn else { return }
        var new = told
        for item in feed.blocks.flatMap(\.items) {
            if let watched = item.watched { new[item.id] = Told(share: Double(watched) / 100) }
        }
        if !new.isEmpty { told = new }
    }

    /// It takes YouTube a moment to hear from this phone. Until then the phone knows better.
    func isFresh(_ video: String) -> Bool { all[video].map { abs($0.when.timeIntervalSinceNow) < 300 } ?? false }

    /// What YouTube says, if it is news.
    private func news(of video: String) -> Told? {
        guard let told = told[video] else { return nil }
        guard let mine = all[video] else { return told }
        guard told.when > mine.when else { return nil }
        // Further than here can only come from another app. Less can also be old.
        let change = told.share - mine.share
        return change > 0.02 || (change < -0.02 && told.when > mine.when.addingTimeInterval(300)) ? told : nil
    }

    /// How far it was watched, from 0 to 1.
    func share(of video: String) -> Double? { news(of: video)?.share ?? all[video]?.share }

    /// Where to go on, or nothing when it was finished or hardly begun.
    func start(of item: Item) -> Double? {
        guard Watching.shared.goesOn else { return nil }
        if let news = news(of: item.id) {
            guard news.share < 0.95, let length = all[item.id]?.length ?? item.seconds else { return nil }
            return news.share * length > 15 ? news.share * length : nil
        }
        guard let place = all[item.id], !place.isDone else { return nil }
        return place.seconds
    }

    /// Not finished yet, the last one first. After those from here come the ones that
    /// were only watched elsewhere.
    var unfinished: [Item] {
        let mine = all.values.sorted { $0.when > $1.when }.map(\.item)
        let others = history.filter { all[$0.id] == nil && share(of: $0.id) ?? 0 > 0.02 }
        return Array((mine + others).filter { share(of: $0.id) ?? 1 < 0.95 }.prefix(12))
    }

    /// The first seconds never count. Opening a video for a moment must not throw away
    /// the place it was left at.
    func keep(_ item: Item, at seconds: Double, of length: Double, isLeaving: Bool) {
        guard Watching.shared.goesOn, length > 60, seconds > 15 else { return }
        let place = Place(item: item, seconds: seconds, length: length)
        guard isLeaving else {
            try? JSONEncoder().encode(place).write(to: current, options: .atomic)
            return
        }
        all[item.id] = place
        if all.count > 100, let oldest = all.min(by: { $0.value.when < $1.value.when }) { all[oldest.key] = nil }
        write()
    }

    func forget() {
        all = [:]
        forgetAccount()
        write()
    }

    /// What came from the account goes with it.
    func forgetAccount() {
        (told, history, asked) = ([:], [], .distantPast)
    }

    private func write() {
        try? JSONEncoder().encode(all).write(to: file, options: .atomic)
        try? FileManager.default.removeItem(at: current)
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
    @State private var pip = PiP.shared
    @State private var features = Features.shared
    @Environment(\.palette) private var palette

    var body: some View {
        Page(title: "Watching") {
            Rows(title: "Playing") {
                toggle("Autoplay", "The next video starts by itself.", $watching.autoplays)
                toggle("Go on where you stopped", "Also after watching in YouTube's own app, with your account. Turning it off forgets all places on this iPhone.", $watching.goesOn)
                toggle("Full screen when you turn the phone", "Also with the iPhone's rotation lock on.", $watching.turnsAlong)
                toggle("Skip silence", "Plays faster while nobody talks. Works with videos that have captions.", $features.skipsSilence)
            }
            if PiP.isSupported {
                Rows(title: "PiP") {
                    toggle("PiP button", "A button over the video. The video then plays above your other apps.", $pip.hasButton)
                    toggle("Open PiP by itself", "When you leave the app while a video plays.", $pip.opensItself)
                }
            }
            Rows(title: "Speed and quality") {
                choice("Speed", $watching.usualSpeed, [0.75, 1, 1.25, 1.5, 1.75, 2]) { $0 == 1 ? "Normal" : "\($0.formatted())×" }
                choice("Quality on Wi-Fi", $watching.wifiHeight, [0, 2160, 1440, 1080, 720, 480, 360], height)
                choice("Quality on mobile data", $watching.mobileHeight, [0, 1080, 720, 480, 360, 240, 144], height)
                toggle("Remember for each channel", "A channel keeps the speed and captions you choose while watching it.", features.toggle(.habits))
                if features.isOn(.habits), !features.habits.isEmpty {
                    Button { Router.shared.show(.habits) } label: {
                        HStack {
                            Text("Remembered channels").font(.title2).foregroundStyle(palette[.onSurface])
                            Spacer()
                            Text("\(features.habits.count)").font(.label).foregroundStyle(palette[.primary])
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(palette[.outline])
                        }
                        .row(palette)
                    }
                    .buttonStyle(Soft(scale: 0.985))
                }
            }
            Rows(title: "Language") {
                choice("Sound", $watching.voice, Watching.voices) { voice in
                    switch voice {
                    case "original": "Original"
                    case "phone": "Like iPhone"
                    default: languageName(voice)
                    }
                }
                choice("Second captions", $features.second, [""] + Watching.languages) { $0.isEmpty ? "Off" : languageName($0) }
            }
            Text("Many videos have dubs made by a computer. Original always plays the language the video was made in, also when a video doesn't have the language you choose here. Second captions show up below the normal ones once you turn those on in the player. Tap them to hear a sentence again.")
                .font(.small)
                .foregroundStyle(palette[.onSurfaceVariant])
                .padding(.horizontal, 16)
            Rows(title: "Below the video") {
                toggle("Search inside videos", "Finds the moment where a word is said.", features.toggle(.find))
                toggle("Where was I?", Recap.isPossible ? "Offers a short recap when you go on with a video." : "A short recap when you go on with a video. Needs Apple Intelligence, which this iPhone doesn't have or hasn't turned on.", features.toggle(.recap))
                toggle("Dislikes", "From Return YouTube Dislike, which gets to know the video.", $watching.showsDislikes)
            }
        }
    }

    private func height(_ height: Int) -> String { height == 0 ? "Automatic" : "Up to \(height)p" }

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
