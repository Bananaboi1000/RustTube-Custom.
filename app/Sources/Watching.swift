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
    var usualSpeed: Double { didSet { save(usualSpeed, "usualSpeed") } }
    /// The tallest picture on Wi-Fi and on mobile data, 0 for automatic.
    var wifiHeight: Int { didSet { save(wifiHeight, "wifiHeight") } }
    var mobileHeight: Int { didSet { save(mobileHeight, "mobileHeight") } }

    fileprivate(set) var isMobile = false
    @ObservationIgnored private let network = NWPathMonitor()

    private init() {
        let saved = UserDefaults.standard
        saved.register(defaults: ["showsDislikes": true, "autoplays": true, "goesOn": true, "usualSpeed": 1.0])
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

    var usualLimit: Int? {
        let height = isMobile ? mobileHeight : wifiHeight
        return height > 0 ? height : nil
    }
}

/// Where each video was left, on this phone only.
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

    /// Where to go on, or nothing when it was finished.
    func start(of video: String) -> Double? {
        guard Watching.shared.goesOn, let place = all[video], !place.isDone else { return nil }
        return place.seconds
    }

    /// Not finished yet, the last one first.
    var unfinished: [Item] {
        all.values.filter { !$0.isDone }.sorted { $0.when > $1.when }.prefix(12).map(\.item)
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
        write()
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
    @Environment(\.palette) private var palette

    var body: some View {
        Page(title: "Watching") {
            Rows(title: "Playing") {
                toggle("Autoplay", "The next video starts by itself.", $watching.autoplays)
                toggle("Go on where you stopped", "Remembered on this iPhone. Turning it off forgets all places.", $watching.goesOn)
                toggle("Dislikes", "From Return YouTube Dislike, which gets to know the video.", $watching.showsDislikes)
            }
            Rows(title: "Usual quality and speed") {
                choice("On Wi-Fi", $watching.wifiHeight, [0, 2160, 1440, 1080, 720, 480, 360], height)
                choice("On mobile data", $watching.mobileHeight, [0, 1080, 720, 480, 360, 240, 144], height)
                choice("Speed", $watching.usualSpeed, [0.75, 1, 1.25, 1.5, 1.75, 2]) { $0 == 1 ? "Normal" : "\($0.formatted())×" }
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
