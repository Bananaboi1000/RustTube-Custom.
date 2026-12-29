// Lets a script open any page for pictures: tools/pictures.sh. Not part of the
// app people get.

#if DEBUG
import AVFoundation
import SwiftUI

enum Trying {
    static func load(_ library: String) {
        if dlopen(library, RTLD_NOW) == nil { print("The tweak did not load: \(String(cString: dlerror()))") }
    }

    /// `-tab you -page look -query "rust" -demo YES`
    @MainActor
    static func start() {
        let wish = UserDefaults.standard
        if let tab = wish.string(forKey: "tab").flatMap(Router.Tab.init) { Router.shared.tab = tab }
        switch wish.string(forKey: "page") {
        case "watching": Router.shared.show(.watching)
        case "look": Router.shared.show(.look)
        case "privacy": Router.shared.show(.privacy)
        case "about": Router.shared.show(.about)
        case "updates": Router.shared.show(.updates)
        case "lists": Router.shared.show(.lists)
        case "extra": Router.shared.show(.extra)
        default: break
        }
        if wish.bool(forKey: "rates") { Task { await measureRates() } }
        if wish.bool(forKey: "account") { Subscribed.shared.showDemo() }
        if wish.bool(forKey: "landscape") {
            Task {
                try? await Task.sleep(for: .seconds(2))
                Turning.to(.landscapeRight)
            }
        }
        if wish.bool(forKey: "demo") { PlayerModel.shared.openDemo(small: wish.bool(forKey: "small")) }
    }
}

extension Trying {
    /// How well streams without extra pictures for winding, like YouTube's, play at high
    /// speeds: how far they get in eight seconds, and how many pictures they show.
    @MainActor
    static func measureRates() async {
        let apple = "https://devstreaming-cdn.apple.com/videos/streaming/examples/"
        for stream in ["bipbop_16x9/gear4/prog_index.m3u8", "img_bipbop_adv_example_fmp4/v5/prog_index.m3u8"] {
            for rate: Float in [1, 2, 2.5, 3] {
                let item = AVPlayerItem(url: URL(string: apple + stream)!)
                item.audioTimePitchAlgorithm = .spectral
                let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
                item.add(output)
                let player = AVPlayer(playerItem: item)
                player.playImmediately(atRate: rate)
                for _ in 0..<40 where item.currentTime().seconds < 2 { try? await Task.sleep(for: .milliseconds(250)) }
                let (start, from) = (Date(), item.currentTime().seconds)
                var pictures = 0
                while -start.timeIntervalSinceNow < 8 {
                    let now = output.itemTime(forHostTime: CACurrentMediaTime())
                    if output.hasNewPixelBuffer(forItemTime: now), output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) != nil { pictures += 1 }
                    try? await Task.sleep(for: .milliseconds(8))
                }
                let sound = item.tracks.filter { $0.assetTrack?.mediaType == .audio }.map(\.isEnabled)
                let words = "[rates] \(stream.prefix(14)) wanted \(rate), is \(player.rate), went \(String(format: "%.1f", item.currentTime().seconds - from)) s in 8 s, \(pictures) pictures, sound \(sound), may wind \(item.canPlayFastForward), stalls \(item.accessLog()?.events.last?.numberOfStalls ?? -1), problem \(item.error?.localizedDescription ?? "none")\n"
                FileHandle.standardError.write(Data(words.utf8))
                player.pause()
            }
        }
        FileHandle.standardError.write(Data("[rates] done\n".utf8))
    }
}

extension PlayerModel {
    /// Apple's own test video, because YouTube refuses videos to data centers.
    func openDemo(small: Bool) {
        let item = Item(
            kind: .video, id: "jNQXAC9IVRw", title: "A video to look at the player with", thumbnail: nil,
            channel: Channel(name: "Demo channel", id: "UCdemo", avatar: nil, verified: true),
            views: "1.4M views", age: "3 years ago", length: "30:00", live: false
        )
        showDemo(item, "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8")
        if small { isOpen = false }
    }
}
#endif
