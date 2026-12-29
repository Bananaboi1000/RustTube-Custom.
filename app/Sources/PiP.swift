// Picture in picture: the video plays on above other apps.

import AVKit
import Observation
import SwiftUI

@MainActor @Observable
final class PiP: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = PiP()

    static let isSupported = AVPictureInPictureController.isPictureInPictureSupported()

    /// A button over the video.
    var hasButton = UserDefaults.standard.object(forKey: "pipButton") as? Bool ?? true {
        didSet { UserDefaults.standard.set(hasButton, forKey: "pipButton") }
    }
    /// It opens when someone leaves the app while a video plays.
    var opensItself = UserDefaults.standard.object(forKey: "pipItself") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(opensItself, forKey: "pipItself")
            window?.canStartPictureInPictureAutomaticallyFromInline = opensItself
        }
    }

    @ObservationIgnored private var window: AVPictureInPictureController?
    /// Comes back from another app, and not from a look at the notifications.
    @ObservationIgnored private var returns = false

    var isActive: Bool { window?.isPictureInPictureActive ?? false }

    /// Asked when the app goes to the background: the picture has to stay where it is, or
    /// there is nothing to show above other apps.
    var keepsPicture: Bool { isActive || opensItself && window?.isPictureInPicturePossible == true }

    /// Once, when the app starts.
    func prepare() {
        guard Self.isSupported, window == nil else { return }
        window = AVPictureInPictureController(playerLayer: PlayerModel.shared.surface.playerLayer)
        window?.delegate = self
        window?.canStartPictureInPictureAutomaticallyFromInline = opensItself
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willReturn), name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(didReturn), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    func open() { window?.startPictureInPicture() }

    func close() { if isActive { window?.stopPictureInPicture() } }

    @objc private func willReturn() { returns = true }

    /// Back in the app the video belongs in its place. Opened inside the app, it stays above.
    @objc private func didReturn() {
        guard returns else { return }
        returns = false
        guard isActive else { return }
        PlayerModel.shared.isOpen = true
        window?.stopPictureInPicture()
    }

    // MARK: What iOS says

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated {
            if PlayerModel.shared.item != nil { PlayerModel.shared.isOpen = true }
        }
        done(true)
    }
}
