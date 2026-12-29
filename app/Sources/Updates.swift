// Looks whether there is a newer RustTube, when someone asks for it. The answer is the
// list that Feather reads, too. Installing stays with the app that signs.

import SwiftUI

@MainActor @Observable
final class Updates {
    static let shared = Updates()

    struct Version: Equatable {
        var number: String
        var news: String
    }

    enum State: Equatable {
        case unknown, asking, newest, failed
        case there(Version)
    }

    private(set) var state = State.unknown

    static let mine = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    static let page = URL(string: "https://github.com/TrapNewz/RustTube-iOS/releases/tag/feather")
    private static let list = URL(string: "https://raw.githubusercontent.com/TrapNewz/RustTube-Extra/main/feather.json")

    func check() async {
        guard state != .asking, let list = Self.list else { return }
        withAnimation(Motion.spatial) { state = .asking }
        let answer = await Self.ask(list)
        withAnimation(Motion.spatial) {
            guard let answer else { return state = .failed }
            // By numbers, so that 0.3.10 is newer than 0.3.9.
            let isNewer = answer.number.compare(Self.mine, options: .numeric) == .orderedDescending
            state = isNewer ? .there(answer) : .newest
        }
    }

    /// Without cookies and without anything kept, like everything else in the app.
    nonisolated private static func ask(_ list: URL) async -> Version? {
        struct Source: Decodable {
            struct App: Decodable {
                struct Version: Decodable {
                    var version: String
                    var localizedDescription: String?
                }
                var versions: [Version]
            }
            var apps: [App]
        }
        let setup = URLSessionConfiguration.ephemeral
        setup.httpShouldSetCookies = false
        setup.urlCache = nil
        setup.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: setup)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, reply) = try? await session.data(from: list), (reply as? HTTPURLResponse)?.statusCode == 200,
              let version = (try? JSONDecoder().decode(Source.self, from: data))?.apps.first?.versions.first
        else { return nil }
        return Version(number: version.version, news: version.localizedDescription ?? "")
    }
}

struct UpdatesPage: View {
    @State private var updates = Updates.shared
    @Environment(\.palette) private var palette

    var body: some View {
        Page(title: "Updates") {
            Rows(title: nil) {
                HStack(spacing: 16) {
                    Explained(name: "RustTube \(Updates.mine)", words: words)
                    Spacer(minLength: 8)
                    if updates.state == .asking {
                        Loader(size: 32)
                    } else if updates.state == .newest {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(palette[.primary])
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityHidden(true)
                    }
                }
                .row(palette)
            }
            if case .there(let version) = updates.state {
                Rows(title: "New: \(version.number)") {
                    if !version.news.isEmpty {
                        Text(version.news).font(.words).foregroundStyle(palette[.onSurface]).row(palette)
                    }
                    Text("Get it in Feather or from GitHub, and install it over this one.")
                        .font(.small)
                        .foregroundStyle(palette[.onSurfaceVariant])
                        .row(palette)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                if let page = Updates.page {
                    Link("Open GitHub", destination: page).buttonStyle(MaterialButton(look: .filled, height: 52))
                }
            }
            Button("Check for updates") { Task { await updates.check() } }
                .buttonStyle(MaterialButton(look: isThere ? .tonal : .filled, height: 52))
                .disabled(updates.state == .asking)
        }
    }

    private var isThere: Bool { if case .there = updates.state { true } else { false } }

    private var words: String {
        switch updates.state {
        case .unknown: "The version on this iPhone."
        case .asking: "Asking GitHub"
        case .newest: "This is the newest version."
        case .failed: "GitHub did not answer. Try again in a moment."
        case .there: "There is a newer version."
        }
    }
}
