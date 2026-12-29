// What someone chose for watching on the television.

import Observation
import SwiftUI

@MainActor @Observable
final class Watching {
    static let shared = Watching()

    /// Videos go on where they were left.
    var goesOn: Bool {
        didSet {
            save(goesOn, "goesOn")
            if !goesOn { Places.shared.forget() }
        }
    }
    var autoplays: Bool { didSet { save(autoplays, "autoplays") } }
    var hidesShorts: Bool { didSet { save(hidesShorts, "hidesShorts") } }
    /// The tallest picture, 0 for automatic.
    var height: Int { didSet { save(height, "height") } }
    /// A language, or nothing at all in the text for "Off".
    var captions: String { didSet { save(captions, "captions") } }
    /// "original", "phone" or a language, see `Voice.wish`.
    var voice: String {
        didSet {
            save(voice, "voice")
            Task { await YouTube.shared.forgetPlayers() }
        }
    }

    static let heights = [0, 480, 720, 1080]
    static let languages = ["en", "fr", "es", "de", "pt", "it", "nl", "pl", "ru", "uk", "tr", "ar", "hi", "id", "ja", "ko", "zh"]

    static func name(ofLanguage code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)?.localizedCapitalized ?? code
    }

    private init() {
        let saved = UserDefaults.standard
        saved.register(defaults: ["goesOn": true, "autoplays": true])
        goesOn = saved.bool(forKey: "goesOn")
        autoplays = saved.bool(forKey: "autoplays")
        hidesShorts = saved.bool(forKey: "hidesShorts")
        height = saved.integer(forKey: "height")
        captions = saved.string(forKey: "captions") ?? ""
        voice = saved.string(forKey: "voice") ?? "original"
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
}
