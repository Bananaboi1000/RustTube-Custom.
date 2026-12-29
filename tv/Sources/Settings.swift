// Settings and signing in.

import CoreImage.CIFilterBuiltins
import SwiftUI

struct SettingsPage: View {
    @State private var account = Account.shared
    @State private var watching = Watching.shared
    @State private var theme = ThemeStore.shared
    @State private var keepsWatched = Watched.isKept
    @Environment(\.palette) private var palette

    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 48) {
                Heading(words: "Settings")
                group("YouTube account") {
                    if account.isSignedIn {
                        Button { account.signOut() } label: { Row(name: "Sign out", words: "This Apple TV forgets the account.") }
                        switcher("Watch history", "Videos you watch go into your YouTube history and shape your recommendations.", $account.keepsHistory)
                    } else {
                        Button { Stage.shared.isSigningIn = true } label: {
                            Row(name: "Sign in", words: "With a code on your phone. RustTube never sees your password.")
                        }
                        switcher("Remember videos here", "The last 30, for recommendations without an account.", $keepsWatched)
                    }
                }
                group("Watching") {
                    switcher("Go on where you stopped", "Also after watching in YouTube's own app, with an account.", $watching.goesOn)
                    switcher("Play the next video", "When one is over.", $watching.autoplays)
                    choice("Quality", "The tallest picture that is loaded.", $watching.height, Watching.heights) { $0 == 0 ? "Automatic" : "\($0)p" }
                    choice("Captions", "Turned on by themselves when a video has them.", $watching.captions, [""] + Watching.languages) {
                        $0.isEmpty ? "Off" : Watching.name(ofLanguage: $0)
                    }
                    choice("Spoken language", "Some videos have several.", $watching.voice, ["original", "phone"] + Watching.languages) {
                        $0 == "original" ? "Original" : $0 == "phone" ? "Like this Apple TV" : Watching.name(ofLanguage: $0)
                    }
                    switcher("Hide Shorts", "Leaves them out of every list.", $watching.hidesShorts)
                }
                group("Look") {
                    choice("Color", "Or the color of the video you watch.", $theme.color, theme.choices.map(\.id).filter { $0 != "custom" }) { id in
                        theme.choices.first { $0.id == id }?.name ?? id
                    }
                    choice("Light or dark", "", $theme.mode, ThemeStore.Mode.allCases) {
                        switch $0 {
                        case .system: "Like this Apple TV"
                        case .light: "Light"
                        case .dark: "Dark"
                        }
                    }
                    choice("Movement", "How lively things move.", $theme.movement, ThemeStore.Movement.allCases) { $0.rawValue.capitalized }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("RustTube \(Self.version) for Apple TV").font(.google(27, .semibold)).foregroundStyle(palette[.onSurface])
                    Text("Free and open source: github.com/TrapNewz/RustTube-iOS\nUnofficial, not connected to YouTube or Google.")
                        .font(.google(23))
                        .foregroundStyle(palette[.onSurfaceVariant])
                }
            }
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { palette[.surface].ignoresSafeArea() }
        .onChange(of: keepsWatched) {
            Watched.isKept = keepsWatched
            guard !keepsWatched, !account.isSignedIn else { return }
            // What was made from those videos goes with them.
            HomeStore.forgetSaved()
            HomeStore.shared.load()
            Task { await Pictures.shared.forget() }
        }
    }

    private func group(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.google(25, .semibold)).foregroundStyle(palette[.primary]).padding(.leading, 34).accessibilityAddTraits(.isHeader)
            rows().buttonStyle(RowStyle())
        }
        .focusSection()
    }

    private func switcher(_ name: String, _ words: String, _ value: Binding<Bool>) -> some View {
        Button { withAnimation(Motion.spatialFast) { value.wrappedValue.toggle() } } label: {
            Row(name: name, words: words, value: value.wrappedValue ? "On" : "Off")
        }
        .accessibilityAddTraits(.isToggle)
    }

    private func choice<Value: Hashable>(
        _ name: String, _ words: String, _ value: Binding<Value>, _ all: [Value], _ title: @escaping (Value) -> String
    ) -> some View {
        Menu {
            Picker(name, selection: value) { ForEach(all, id: \.self) { Text(title($0)).tag($0) } }
        } label: {
            Row(name: name, words: words, value: title(value.wrappedValue))
        }
        .menuStyle(.button)
    }
}

private struct Row: View {
    var name: String
    var words: String
    var value: String?
    @Environment(\.isFocused) private var isFocused
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 30) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.google(30, .semibold)).foregroundStyle(palette[isFocused ? .onPrimary : .onSurface])
                if !words.isEmpty {
                    Text(words).font(.google(23)).foregroundStyle(isFocused ? palette[.onPrimary].opacity(0.8) : palette[.onSurfaceVariant])
                }
            }
            Spacer()
            if let value { Text(value).font(.google(27, .medium)).foregroundStyle(palette[isFocused ? .onPrimary : .primary]).contentTransition(.opacity) }
        }
        .multilineTextAlignment(.leading)
    }
}

private struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Shape(configuration: configuration) }

    private struct Shape: View {
        var configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.palette) private var palette

        var body: some View {
            configuration.label
                .padding(.horizontal, 34)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, minHeight: 92)
                .background(palette[isFocused ? .primary : .surfaceContainer], in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .scaleEffect(Motion.isOff ? 1 : configuration.isPressed ? 0.98 : isFocused ? 1.025 : 1)
                .animation(Motion.spatialFast, value: isFocused)
                .animation(Motion.spatialFast, value: configuration.isPressed)
        }
    }
}

// MARK: Signing in

struct SignInCard: View {
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 40) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your own YouTube").font(.google(36, .bold)).foregroundStyle(palette[.onPrimaryContainer])
                Text("Sign in for your recommendations, subscriptions, likes and history.")
                    .font(.google(26))
                    .foregroundStyle(palette[.onPrimaryContainer].opacity(0.85))
            }
            Spacer()
            Button("Sign in") { Stage.shared.isSigningIn = true }.buttonStyle(Pill(isStrong: true))
        }
        .padding(44)
        .background(palette[.primaryContainer], in: RoundedRectangle(cornerRadius: 36, style: .continuous))
        .focusSection()
    }
}

/// Google's code, to type in on a phone.
struct SignInPage: View {
    @State private var account = Account.shared
    @State private var stage = Stage.shared
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            palette[.surface].ignoresSafeArea()
            VStack(spacing: 50) {
                switch account.state {
                case .code(let code): show(code)
                case .failed(let problem): Trouble(words: problem) { account.signIn() }
                default: ProgressView().scaleEffect(1.6)
                }
                Button("Cancel") { stage.isSigningIn = false }.buttonStyle(Pill())
            }
        }
        .task { account.signIn() }
    }

    private func show(_ code: SignInCode) -> some View {
        HStack(spacing: 90) {
            if let picture = Self.picture(of: code.address) {
                Image(uiImage: picture)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 380, height: 380)
                    .padding(28)
                    .background(.white, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 26) {
                Text("Sign in with your phone").font(.google(50, .bold)).foregroundStyle(palette[.onSurface])
                Text("1. Scan the picture, or open \(Self.short(code.address))\n2. Type in this code:").font(.google(30)).foregroundStyle(palette[.onSurfaceVariant])
                Text(code.user).font(.google(84, .bold).monospaced()).foregroundStyle(palette[.primary])
                Text("This page goes away by itself when it worked. Google asks for your password, RustTube never sees it.")
                    .font(.google(25))
                    .foregroundStyle(palette[.onSurfaceVariant])
            }
            .frame(maxWidth: 820, alignment: .leading)
        }
    }

    /// "google.com/device" is easier to type from a television.
    private static func short(_ address: String) -> String {
        address.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "www.", with: "")
    }

    private static func picture(of address: String) -> UIImage? {
        let maker = CIFilter.qrCodeGenerator()
        maker.message = Data((address.contains("://") ? address : "https://\(address)").utf8)
        guard let image = maker.outputImage, let drawn = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: drawn)
    }
}
