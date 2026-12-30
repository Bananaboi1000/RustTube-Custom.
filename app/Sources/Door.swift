// The door for the tweak RustTube Extra. What it did here, PiP and SponsorBlock, is part of
// the app now. Tweaks that are still in there find everything they look for by the names in
// `@objc`, but it leads nowhere: two of them would skip twice.

import AVFoundation
import UIKit

@MainActor @objc(RustTubeDoor)
final class Door: NSObject {
    @objc static let shared = Door()

    @objc let player = AVPlayer()
    @objc let layer = AVPlayerLayer()
    @objc var video: String? { nil }
    @objc var seconds: Double { -1 }
    @objc var keepsPicture: (() -> Bool)?

    /// The tweak says that it is there.
    @objc(enter:about:settings:change:)
    func enter(_ name: String, about: String, settings: @escaping () -> [[String: Any]], change: @escaping (String, Any) -> Void) {
        Sponsor.shared.takeOver()
    }

    @objc(setButton:icon:name:action:)
    func setButton(_ id: String, icon: String, name: String, action: (() -> Void)?) {}
    @objc(offer:icon:action:)
    func offer(_ words: String?, icon: String?, action: (() -> Void)?) {}
    @objc(setMarks:)
    func setMarks(_ marks: [[String: Any]]) {}
    @objc(seek:)
    func seek(_ seconds: Double) {}
    @objc func open() {}
}
