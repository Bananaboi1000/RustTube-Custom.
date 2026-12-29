// Plays videos, also in the background and in a small window over other apps.

import AVKit
import Combine
import MediaPlayer
import Observation
import RustTubeCore
import SwiftUI

@MainActor @Observable
final class PlayerModel: NSObject {
    static let shared = PlayerModel()

    private(set) var item: Item?
    private(set) var page: Watch?
    private(set) var pageProblem: String?
    private(set) var problem: String?
    private(set) var isPlaying = false
    /// Nothing to see yet, or the internet cannot keep up.
    private(set) var isWaiting = false
    private(set) var hasEnded = false
    private(set) var seconds = 0.0
    private(set) var length = 0.0
    /// What the video comes in, tallest first.
    private(set) var heights: [Int] = []
    private(set) var isLive = false
    /// The large player is open, not the small one at the bottom.
    var isOpen = false

    /// The tallest picture that may be loaded. Nothing lets the phone choose.
    private(set) var limit: Int?
    var speed: Float = 1 {
        didSet {
            player.defaultRate = speed
            if isPlaying { player.rate = speed }
        }
    }

    @ObservationIgnored let surface = PlayerSurface()
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var window: AVPictureInPictureController?
    @ObservationIgnored private var playlists: Playlists?
    @ObservationIgnored private var ways: [Way] = []
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var watching: Set<AnyCancellable> = []
    @ObservationIgnored private var watchingItem: Set<AnyCancellable> = []
    @ObservationIgnored private var history: History?
    @ObservationIgnored private var startAt = 0.0

    /// The ways to play one video, best first. If one fails, the next is tried.
    private enum Way {
        /// Our own playlist from YouTube's single streams: quick, and up to 4K.
        case streams
        /// A playlist YouTube made. Live videos only have this one.
        case youtubes(URL)
        /// One file with sound and a small picture.
        case simple(URL)
    }

    /// What the account's history needs to know, see `report` in request.rs.
    private struct History {
        var addresses: HistoryAddresses
        var play: String
        var last = Date()
    }

    private override init() {
        super.init()
        surface.playerLayer.player = player
        player.allowsExternalPlayback = true
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        watch()
        listenToLockScreen()
    }

    // MARK: Opening and closing

    func open(_ new: Item) {
        guard new.id != item?.id else {
            isOpen = true
            return
        }
        leave()
        item = new
        isOpen = true
        load(new)
        Task {
            guard let address = new.thumbnail, let picture = await Pictures.shared.picture(address, width: 320) else { return }
            if item?.id == new.id {
                ThemeStore.shared.follow(picture)
                show(picture)
            }
        }
    }

    func retry() {
        guard let item else { return }
        Task {
            await YouTube.shared.forget(item.id)
            load(item)
        }
    }

    func close() {
        leave()
        item = nil
        isOpen = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Finishes with the current video.
    private func leave() {
        report(isLast: true)
        opening?.cancel()
        watchingItem = []
        player.replaceCurrentItem(with: nil)
        (page, pageProblem, problem, history, playlists) = (nil, nil, nil, nil, nil)
        (seconds, length, startAt, heights, ways) = (0, 0, 0, [], [])
        (isPlaying, isWaiting, hasEnded, isLive) = (false, false, false, false)
    }

    private func load(_ item: Item) {
        opening?.cancel()
        problem = nil
        pageProblem = nil
        isWaiting = true
        opening = Task {
            // Both at once, and each shows up as soon as it is there.
            async let video: Void = loadVideo(item.id)
            async let page: Void = loadPage(item.id)
            _ = await (video, page)
        }
    }

    private func loadVideo(_ id: String) async {
        do {
            let loaded = try await YouTube.shared.player(id)
            if !Task.isCancelled, item?.id == id { play(loaded) }
        } catch {
            guard !Task.isCancelled, item?.id == id else { return }
            isWaiting = false
            problem = error.localizedDescription
        }
    }

    private func loadPage(_ id: String) async {
        do {
            let page = try await YouTube.shared.page(id)
            guard !Task.isCancelled, item?.id == id else { return }
            withAnimation(Motion.effect) { self.page = page }
            fill(id, from: page)
        } catch {
            if !Task.isCancelled, item?.id == id { pageProblem = error.localizedDescription }
        }
    }

    /// A video from a short list arrives without a channel. The page knows it.
    private func fill(_ id: String, from page: Watch) {
        guard item?.id == id else { return }
        if item?.channel?.id == nil || item?.channel?.avatar == nil { item?.channel = page.channel ?? item?.channel }
        updateLockScreen()
    }

    private func play(_ loaded: Loaded) {
        let video = loaded.player
        isLive = video.live
        length = video.seconds
        heights = video.video.map(\.height)
        let theirs = video.hls.flatMap { URL(string: $0) }.map(Way.youtubes)
        let simple = video.simple.flatMap { URL(string: $0) }.map(Way.simple)
        let ours: Way? = video.live || video.video.isEmpty || video.audio == nil ? nil : .streams
        ways = [ours, theirs, simple].compactMap { $0 }
        playlists = Playlists(loaded)
        tryNextWay()
    }

    #if DEBUG
    /// Plays any address, for pictures of the player.
    func showDemo(_ demo: Item, _ address: String) {
        leave()
        item = demo
        isOpen = true
        page = Watch(
            title: demo.title, views: demo.views, date: demo.age, likes: "20M",
            description: "What the person who made the video wrote about it. It can be long, so only the start is shown.",
            channel: demo.channel, subscribers: "6.8M subscribers",
            next: Feed(blocks: [Block(title: nil, layout: .list, items: (0..<6).map { place in
                Item(
                    kind: .video, id: "demo\(place)", title: "Another video that fits to this one, number \(place + 1)", thumbnail: nil,
                    channel: demo.channel, views: "\(place + 2)M views", age: "2 days ago", length: "12:3\(place)", live: false
                )
            })])
        )
        heights = [1080, 720, 480, 360]
        isWaiting = true
        ways = [.youtubes(URL(string: address)!)]
        tryNextWay()
    }
    #endif

    private func tryNextWay() {
        guard !ways.isEmpty else {
            isWaiting = false
            problem = problem ?? "This video can't be played right now."
            return
        }
        let asset: AVURLAsset
        // The video servers want to see the same agent that asked for the video.
        let options = [AVURLAssetHTTPUserAgentKey: YouTube.agent]
        switch ways.removeFirst() {
        case .streams:
            asset = AVURLAsset(url: URL(string: "rusttube://stream/master.m3u8")!, options: options)
            playlists?.limit = limit
            asset.resourceLoader.setDelegate(playlists, queue: .global(qos: .userInitiated))
        case .youtubes(let url), .simple(let url):
            asset = AVURLAsset(url: url, options: options)
        }
        let next = AVPlayerItem(asset: asset)
        next.audioTimePitchAlgorithm = .spectral
        if let limit { next.preferredMaximumResolution = CGSize(width: limit * 16 / 9, height: limit) }
        watch(next)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.replaceCurrentItem(with: next)
        if startAt > 0 { player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600)) }
        player.playImmediately(atRate: speed)
    }

    // MARK: Controls

    func toggle() {
        if hasEnded {
            seek(to: 0)
            player.playImmediately(atRate: speed)
        } else if player.timeControlStatus == .paused {
            player.playImmediately(atRate: speed)
        } else {
            player.pause()
        }
    }

    func seek(to time: Double) {
        let time = min(max(time, 0), max(length - 0.2, 0))
        seconds = time
        hasEnded = false
        // The nearest picture that is quick to reach is good enough.
        let slack = CMTime(seconds: 0.5, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: slack, toleranceAfter: slack) { _ in
            Task { @MainActor in self.updateLockScreen() }
        }
    }

    func skip(_ by: Double) { seek(to: seconds + by) }

    /// Loads the video again from the same second, with another limit.
    func choose(_ height: Int?) {
        limit = height
        guard let item else { return }
        startAt = seconds
        Task {
            if let loaded = try? await YouTube.shared.player(item.id), self.item?.id == item.id { play(loaded) }
        }
    }

    func openWindow() { window?.startPictureInPicture() }

    var canOpenWindow: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// How much is loaded, from 0 to 1.
    var loaded: Double {
        guard length > 0, let range = player.currentItem?.loadedTimeRanges.last?.timeRangeValue else { return 0 }
        return min(range.end.seconds / length, 1)
    }

    // MARK: Watching the player

    private func watch() {
        player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main).sink { [weak self] status in
            guard let self, item != nil else { return }
            isPlaying = status != .paused
            if player.currentItem != nil { isWaiting = status == .waitingToPlayAtSpecifiedRate }
            if status == .playing {
                hasEnded = false
                startHistory()
            }
            updateLockScreen()
        }.store(in: &watching)

        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.player.currentItem != nil, time.isNumeric else { return }
                self.seconds = time.seconds
                self.report(isLast: false)
            }
        }

        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in
            guard let self else { return }
            report(isLast: true)
            // iOS stops a video nobody can see. Without a picture it is only
            // sound, and that goes on.
            if window?.isPictureInPictureActive != true { surface.playerLayer.player = nil }
        }.store(in: &watching)
        center.publisher(for: UIApplication.willEnterForegroundNotification).sink { [weak self] _ in
            guard let self else { return }
            surface.playerLayer.player = player
        }.store(in: &watching)

        if canOpenWindow {
            window = AVPictureInPictureController(playerLayer: surface.playerLayer)
            window?.canStartPictureInPictureAutomaticallyFromInline = true
            window?.delegate = self
        }
    }

    private func watch(_ new: AVPlayerItem) {
        watchingItem = []
        new.publisher(for: \.status).receive(on: RunLoop.main).sink { [weak self] status in
            guard let self, player.currentItem === new else { return }
            switch status {
            case .failed: tryNextWay()
            case .readyToPlay:
                let duration = new.duration.seconds
                if duration.isFinite, duration > 0 { length = duration }
                updateLockScreen()
            default: break
            }
        }.store(in: &watchingItem)
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: new)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.hasEnded = true
                self?.report(isLast: true)
            }
            .store(in: &watchingItem)
    }

    // MARK: History

    private func startHistory() {
        guard let item, history == nil else { return }
        Watched.add(item.id)
        guard Account.shared.isSignedIn, Account.shared.keepsHistory else { return }
        let play = String((0..<16).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_".randomElement()! })
        Task {
            guard let key = try? await Account.shared.key(),
                  let addresses = await YouTube.shared.historyAddresses(item.id, key: key),
                  self.item?.id == item.id, history == nil
            else { return }
            history = History(addresses: addresses, play: play)
            await YouTube.shared.report(addresses.started, play: play, seconds: seconds, started: true, key: key)
        }
    }

    /// Once a minute is enough for YouTube to know where to go on.
    private func report(isLast: Bool) {
        guard let history, isLast || -history.last.timeIntervalSinceNow > 60, seconds > 1 else { return }
        self.history?.last = Date()
        let seconds = seconds
        Task {
            guard let key = try? await Account.shared.key() else { return }
            await YouTube.shared.report(history.addresses.progress, play: history.play, seconds: seconds, started: false, key: key)
        }
    }

    // MARK: Lock screen

    private func listenToLockScreen() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlayerModel, MPRemoteCommandEvent) -> Void) {
            command.addTarget { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, self.item != nil else { return .noActionableNowPlayingItem }
                    action(self, event)
                    return .success
                }
            }
        }
        on(center.playCommand) { model, _ in model.player.playImmediately(atRate: model.speed) }
        on(center.pauseCommand) { model, _ in model.player.pause() }
        on(center.togglePlayPauseCommand) { model, _ in model.toggle() }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        on(center.skipForwardCommand) { model, _ in model.skip(10) }
        on(center.skipBackwardCommand) { model, _ in model.skip(-10) }
        on(center.changePlaybackPositionCommand) { model, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { model.seek(to: event.positionTime) }
        }
    }

    private func updateLockScreen() {
        guard let item else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = item.title
        info[MPMediaItemPropertyArtist] = item.channel?.name
        info[MPMediaItemPropertyPlaybackDuration] = isLive ? nil : length
        info[MPNowPlayingInfoPropertyIsLiveStream] = isLive
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = seconds
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? Double(speed) : 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func show(_ picture: UIImage) {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        // iOS asks for the picture on a thread of its own.
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: picture.size) { @Sendable _ in picture }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

extension PlayerModel: AVPictureInPictureControllerDelegate {
    /// Back from the small window: show the video, wherever the person was.
    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated {
            isOpen = true
            done(true)
        }
    }
}

final class PlayerSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerPicture: UIViewRepresentable {
    func makeUIView(context: Context) -> PlayerSurface { PlayerModel.shared.surface }
    func updateUIView(_ view: PlayerSurface, context: Context) {}
}

/// The last few videos, kept on this phone only. Without an account they are
/// what the recommendations are made from.
enum Watched {
    static var isKept: Bool {
        get { UserDefaults.standard.object(forKey: "keepsWatched") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "keepsWatched")
            if !newValue { clear() }
        }
    }

    static var all: [String] { UserDefaults.standard.stringArray(forKey: "watched") ?? [] }

    static func add(_ video: String) {
        guard isKept else { return }
        let rest = all.filter { $0 != video }
        UserDefaults.standard.set(Array(([video] + rest).prefix(30)), forKey: "watched")
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: "watched") }
}

/// Answers Apple's player when it asks for a playlist. The core writes them; the
/// video itself comes straight from YouTube's servers.
private final class Playlists: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let loaded: Loaded
    var limit: Int?

    init(_ loaded: Loaded) { self.loaded = loaded }

    func resourceLoader(
        _ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let url = request.request.url, url.scheme == "rusttube" else { return false }
        let name = url.deletingPathExtension().lastPathComponent
        nonisolated(unsafe) let request = request
        Task {
            if let list = await playlist(name) {
                request.contentInformationRequest?.contentType = "public.m3u-playlist"
                request.contentInformationRequest?.contentLength = Int64(list.count)
                request.contentInformationRequest?.isByteRangeAccessSupported = false
                request.dataRequest?.respond(with: list)
                request.finishLoading()
            } else {
                request.finishLoading(with: URLError(.cannotParseResponse))
            }
        }
        return true
    }

    private func playlist(_ name: String) async -> Data? {
        struct Phone: Encodable {
            var av1 = YouTube.av1
            var tallest: Int?
            var itag: Int?
            var reply: Int?
        }
        guard let itag = Int(name) else {
            return Core.call(rt_master, Core.joined(Phone(tallest: limit), loaded.reply))
        }
        let all = loaded.player.video + [loaded.player.audio].compactMap { $0 }
        guard let stream = all.first(where: { $0.itag == itag }), stream.index.count == 2,
              let index = try? await YouTube.shared.bytes(of: stream.url, from: stream.index[0], to: stream.index[1])
        else { return nil }
        return Core.call(rt_pieces, Core.joined(Phone(itag: itag, reply: loaded.reply.count), loaded.reply, index))
    }
}
