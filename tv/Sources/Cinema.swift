// Plays videos on the television, with Apple's own player: it knows the remote, the time
// line and everything else people are used to from an Apple TV.

import AVKit
import Combine
import Observation
import SwiftUI

@MainActor @Observable
final class Cinema: NSObject, AVPlayerViewControllerDelegate {
    static let shared = Cinema()

    private(set) var item: Item?
    private(set) var page: Watch?
    private(set) var problem: String?
    /// Nothing to see yet.
    private(set) var isWaiting = false
    var isOpen = false

    @ObservationIgnored let screen = AVPlayerViewController()
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let words = CaptionLabel()
    /// Where the captions end, above the lower edge.
    @ObservationIgnored private var floor: NSLayoutConstraint?
    @ObservationIgnored private var hasControls = false
    /// One of the tabs below the time line is open. tvOS doesn't say so, but then something
    /// small is chosen and not the whole picture.
    @ObservationIgnored private var hasTabs = false

    /// What YouTube suggests after this one. The old list stays until the new one is there.
    private(set) var suggestions: [Item] = []
    @ObservationIgnored private(set) var queue: [Item] = []
    @ObservationIgnored private var seconds = 0.0
    @ObservationIgnored private var length = 0.0
    @ObservationIgnored private var isLive = false
    @ObservationIgnored private var hasEnded = false
    /// Where the video should be once it is there, or nothing.
    @ObservationIgnored private var startAt: Double?
    /// To the second, because someone was watching right there. Otherwise a bit earlier is nice.
    @ObservationIgnored private var isExact = false
    /// Someone paused it, so it must not start by itself after loading again.
    @ObservationIgnored private var staysPaused = false
    @ObservationIgnored private var opened = Date()
    @ObservationIgnored private var limit: Int?
    @ObservationIgnored private var speed: Float = 1

    @ObservationIgnored private var loaded: Loaded?
    @ObservationIgnored private var playlists: Playlists?
    @ObservationIgnored private var ways: [Way] = []
    /// Fresh addresses, asked for because the server refused the old ones.
    @ObservationIgnored private var renewing: Task<Loaded?, Never>?
    @ObservationIgnored private var renewals = 0
    @ObservationIgnored private var renewedAt = -100.0
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var watching: Set<AnyCancellable> = []
    @ObservationIgnored private var watchingItem: Set<AnyCancellable> = []

    @ObservationIgnored private var captions: [Caption] = []
    @ObservationIgnored private var caption: Caption?
    @ObservationIgnored private var lines: [Line] = []
    /// The ones from the settings were shown once, or someone chose others.
    @ObservationIgnored private var hasChosenCaption = false
    @ObservationIgnored private var standing: Standing?
    @ObservationIgnored private var asking: Task<HistoryAddresses?, Never>?
    @ObservationIgnored private var history: History?
    @ObservationIgnored private var savedAt = 0.0
    /// The video goes on in the corner of the television.
    @ObservationIgnored private var isInCorner = false
    @ObservationIgnored private var offersNext = false

    /// The ways to play one video, best first. If one fails, the next is tried.
    private enum Way {
        /// Our own playlist from YouTube's single streams.
        case streams
        /// A playlist YouTube made, or one file with sound and a small picture.
        case address(URL)
    }

    /// What the account's history needs to know, see `report` in request.rs.
    private struct History {
        var addresses: HistoryAddresses
        var play: String
        var from: Double
        var last = Date()
    }

    private override init() {
        super.init()
        screen.player = player
        screen.delegate = self
        // The television may change to the pictures per second of the video, if that is
        // turned on in the settings of the Apple TV.
        screen.appliesPreferredDisplayCriteriaAutomatically = true
        screen.loadViewIfNeeded()
        if let area = screen.contentOverlayView {
            area.addSubview(words)
            let floor = words.bottomAnchor.constraint(equalTo: area.bottomAnchor, constant: Self.low)
            self.floor = floor
            NSLayoutConstraint.activate([
                floor,
                words.centerXAnchor.constraint(equalTo: area.centerXAnchor),
                words.widthAnchor.constraint(lessThanOrEqualTo: area.widthAnchor, multiplier: 0.72),
            ])
        }
        // Left to itself it would take the language of the Apple TV, and so a dub.
        player.appliesMediaSelectionCriteriaAutomatically = false
        NotificationCenter.default.publisher(for: AVPlayer.rateDidChangeNotification, object: player)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                guard let self, player.currentItem?.status == .readyToPlay else { return }
                if player.rate > 0 { return staysPaused = false }
                let reason = message.userInfo?[AVPlayer.rateDidChangeReasonKey] as? AVPlayer.RateDidChangeReason
                guard reason == .setRateCalled || reason == .appBackgrounded else { return }
                staysPaused = true
                // YouTube hears at once where it was, for going on with the phone.
                report(isLast: true)
            }
            .store(in: &watching)
        NotificationCenter.default.publisher(for: UIFocusSystem.didUpdateNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                guard let self, isOpen, let change = message.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext else { return }
                hasTabs = change.nextFocusedItem.map { $0.frame.width < self.screen.view.bounds.width * 0.9 } ?? false
                placeCaptions()
            }
            .store(in: &watching)
        screen.publisher(for: \.isReadyForDisplay).receive(on: DispatchQueue.main).sink { [weak self] isReady in
            guard let self, isReady, isWaiting else { return }
            withAnimation(Motion.effect) { self.isWaiting = false }
        }.store(in: &watching)
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.passed(time.seconds) }
        }
    }

    // MARK: Opening and closing

    func open(_ new: Item, then rest: [Item] = [], fromStart: Bool = false) { open(new, then: rest, fromStart: fromStart, inCorner: false) }

    private func open(_ new: Item, then rest: [Item], fromStart: Bool, inCorner: Bool) {
        // Without a video the corner would close.
        leave(keepsPicture: inCorner)
        opened = Date()
        item = new
        queue = rest
        startAt = fromStart ? nil : Places.shared.start(of: new)
        limit = Watching.shared.height > 0 ? Watching.shared.height : nil
        // In the corner the next one starts there, too.
        if !inCorner { isOpen = true }
        describe()
        makeMenus()
        askAccount(new.id, follows: !fromStart)
        load(new)
        Task {
            guard let address = new.thumbnail, let picture = await Pictures.shared.picture(address, width: 640) else { return }
            guard item?.id == new.id else { return }
            ThemeStore.shared.follow(picture)
            describe(picture)
        }
    }

    func retry() {
        guard let item else { return }
        if seconds > 0 { startAt = seconds }
        staysPaused = false
        renewing = nil
        Task {
            await YouTube.shared.forget(item.id)
            if self.item?.id == item.id { load(item) }
        }
    }

    /// The screen is gone. In the corner the video goes on.
    func wasClosed() {
        guard !isInCorner, !isOpen else { return }
        leave()
        (item, queue, suggestions) = (nil, [], [])
        screen.customInfoViewControllers = []
        Task.detached(priority: .utility) { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private func leave(keepsPicture: Bool = false) {
        rest()
        opening?.cancel()
        renewing?.cancel()
        watchingItem = []
        if !keepsPicture { player.replaceCurrentItem(with: nil) }
        (page, problem, isWaiting) = (nil, nil, false)
        (seconds, length, startAt, isLive, hasEnded, savedAt) = (0, 0, nil, false, false, 0)
        (loaded, playlists, ways, renewals, renewedAt) = (nil, nil, [], 0, -100)
        (captions, caption, lines, standing) = ([], nil, [], nil)
        (asking, history, offersNext, speed) = (nil, nil, false, 1)
        (renewing, isExact, staysPaused, hasChosenCaption) = (nil, false, false, false)
        player.defaultRate = 1
        words.say(nil)
        screen.contextualActions = []
    }

    private func load(_ item: Item) {
        opening?.cancel()
        problem = nil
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
            fail(error.localizedDescription)
        }
    }

    private func loadPage(_ id: String) async {
        guard let page = try? await YouTube.shared.page(id), !Task.isCancelled, item?.id == id else { return }
        self.page = page
        if item?.channel?.id == nil || item?.channel?.avatar == nil { item?.channel = page.channel ?? item?.channel }
        showMore()
        markChapters()
        describe()
        makeMenus()
        learnStanding(id)
    }

    private func fail(_ words: String) {
        isWaiting = false
        problem = words
    }

    // MARK: Playing

    private func play(_ loaded: Loaded) {
        let video = loaded.player
        self.loaded = loaded
        isLive = video.live
        if video.seconds > 0 { length = video.seconds }
        captions = video.captions
        if let old = caption {
            // New addresses, but the same captions
            let same = captions.first { $0.language == old.language && $0.automatic == old.automatic && $0.name == old.name }
            if let same, same != old { if lines.isEmpty { show(same) } else { caption = same } }
        } else if !hasChosenCaption, !Watching.shared.captions.isEmpty {
            hasChosenCaption = true
            show(track(in: Watching.shared.captions))
        }
        let others = [video.hls, video.simple].compactMap { $0.flatMap { URL(string: $0) } }.map(Way.address)
        let isOurs = !video.live && !video.video.isEmpty && video.audio != nil
        ways = (isOurs ? [.streams] : []) + others
        playlists = Playlists(loaded)
        makeMenus()
        tryNextWay()
    }

    private func tryNextWay() {
        guard !ways.isEmpty else { return fail("This video can't be played right now.") }
        // The video servers want to see the same agent that asked for the video.
        let options = [AVURLAssetHTTPUserAgentKey: YouTube.agent]
        let asset: AVURLAsset
        switch ways.removeFirst() {
        case .streams:
            asset = AVURLAsset(url: URL(string: "rusttube://stream/master.m3u8")!, options: options)
            playlists?.limit = limit
            asset.resourceLoader.setDelegate(playlists, queue: .global(qos: .userInitiated))
        case .address(let url):
            asset = AVURLAsset(url: url, options: options)
        }
        start(AVPlayerItem(asset: asset))
    }

    private func start(_ next: AVPlayerItem) {
        next.audioTimePitchAlgorithm = .spectral
        speak(next)
        if let limit { next.preferredMaximumResolution = CGSize(width: limit * 16 / 9, height: limit) }
        watch(next)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let startAt, startAt > 0 {
            next.seek(
                to: CMTime(seconds: startAt, preferredTimescale: 600),
                toleranceBefore: CMTime(seconds: 8, preferredTimescale: 600), toleranceAfter: .zero, completionHandler: nil
            )
        }
        player.replaceCurrentItem(with: next)
        describe()
        markChapters()
        player.defaultRate = speed
        if staysPaused { player.pause() } else { player.play() }
    }

    /// A playlist YouTube made can have several languages, too.
    private func speak(_ new: AVPlayerItem) {
        guard let voice = loaded?.player.voice, !voice.language.isEmpty else { return }
        Task {
            guard let group = try? await new.asset.loadMediaSelectionGroup(for: .audible), group.options.count > 1 else { return }
            let fits = group.options.filter { main($0.extendedLanguageTag ?? "") == main(voice.language) }
            if let option = fits.first(where: { $0.extendedLanguageTag == voice.language }) ?? fits.first { new.select(option, in: group) }
        }
    }

    private func watch(_ new: AVPlayerItem) {
        watchingItem = []
        new.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self] status in
            guard let self, player.currentItem === new else { return }
            switch status {
            case .failed: goOn(after: new.error)
            case .readyToPlay:
                let duration = new.duration.seconds
                if duration.isFinite, duration > 0 { length = duration }
                if let place = startAt {
                    // Known at once: the history and another change of quality ask for it.
                    (startAt, seconds) = (nil, place)
                    if abs(new.currentTime().seconds - place) > (isExact ? 0.7 : 10) { jump(to: place) }
                    isExact = false
                }
                markChapters()
                startHistory()
            default: break
            }
        }.store(in: &watchingItem)
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: new)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.finish() }
            .store(in: &watchingItem)
        NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: new)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                self?.goOn(after: message.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)
            }
            .store(in: &watchingItem)
        NotificationCenter.default.publisher(for: AVPlayerItem.newErrorLogEntryNotification, object: new)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                // Known long before the loaded part has been played.
                if new.errorLog()?.events.last?.errorComment?.contains("HTTP 40") == true { self?.renew() }
            }
            .store(in: &watchingItem)
    }

    private func jump(to place: Double) {
        let slack = CMTime(seconds: 0.5, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: place, preferredTimescale: 600), toleranceBefore: slack, toleranceAfter: slack)
    }

    /// For some videos the addresses only work for a few seconds. New ones are asked for at
    /// once, while there is still something to play.
    private func renew() {
        guard renewing == nil, let id = item?.id, !isLive, problem == nil else { return }
        let voice = loaded?.voice
        renewing = Task {
            await YouTube.shared.forget(id)
            guard let fresh = try? await YouTube.shared.player(id) else { return nil }
            // Stays in the language that was chosen for this video.
            return voice.flatMap { Loaded(fresh.reply, voice: $0) } ?? fresh
        }
    }

    /// Plays on from the same second, with new addresses or in another way.
    private func goOn(after error: Error?) {
        // One failure can be told twice.
        watchingItem = []
        if startAt == nil, seconds > 0 { startAt = seconds }
        if error.map({ String(describing: $0).contains("HTTP 40") }) ?? false { renew() }
        guard let asked = renewing, let id = item?.id else { return tryNextWay() }
        renewing = nil
        renewals = abs(seconds - renewedAt) > 3 ? 1 : renewals + 1
        renewedAt = seconds
        guard renewals <= 3 else { return tryNextWay() }
        let failed = player.currentItem
        Task {
            let fresh = await asked.value
            // Something else was chosen meanwhile, and that plays already.
            guard item?.id == id, player.currentItem === failed, problem == nil else { return }
            if let fresh { play(fresh) } else { tryNextWay() }
        }
    }

    /// Five times a second while it plays.
    private func passed(_ now: Double) {
        guard now.isFinite, startAt == nil, item != nil, player.currentItem != nil else { return }
        seconds = now
        // Someone went back after the end.
        if hasEnded, now < length - 1 { hasEnded = false }
        if isWaiting, screen.isReadyForDisplay { isWaiting = false }
        sayLine()
        if abs(now - savedAt) > 5, !isLive, length > 0, let item {
            savedAt = now
            Places.shared.keep(item, at: now, of: length, isLeaving: false)
        }
        report(isLast: false)
        let isNearEnd = !isLive && length > 60 && now > length - 15 && now < length
        if isNearEnd != offersNext { offerNext(isNearEnd) }
    }

    private func sayLine() {
        let now = seconds
        words.say(lines.last { $0.start <= now }.flatMap { now < $0.end ? $0.words : nil })
    }

    /// When a video is left or the Apple TV goes to sleep.
    func rest() {
        report(isLast: true)
        guard let item, length > 0, !isLive else { return }
        Places.shared.keep(item, at: hasEnded ? length : startAt ?? seconds, of: length, isLeaving: true)
    }

    // MARK: What comes next

    private var next: Item? {
        queue.first ?? page?.next.blocks.flatMap(\.items).first { $0.kind == .video }
    }

    private func playNext() {
        guard let next else { return }
        open(next, then: Array(queue.dropFirst()), fromStart: false, inCorner: isInCorner && !isOpen)
    }

    private func offerNext(_ isOn: Bool) {
        offersNext = isOn
        guard isOn, let next else { return screen.contextualActions = [] }
        screen.contextualActions = [
            UIAction(title: "Next: \(next.title)", image: UIImage(systemName: "forward.end.fill")) { [weak self] _ in self?.playNext() },
        ]
    }

    private func finish() {
        hasEnded = true
        if next != nil, !queue.isEmpty || Watching.shared.autoplays { playNext() } else { isOpen = false }
    }

    // MARK: What the player shows

    private func fact(_ name: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let fact = AVMutableMetadataItem()
        fact.identifier = name
        fact.value = value as NSString
        // Shown in every language
        fact.extendedLanguageTag = "und"
        return fact
    }

    @ObservationIgnored private var picture: (id: String, data: Data)?

    private func describe(_ new: UIImage? = nil) {
        guard let item else { return }
        if let data = new?.jpegData(compressionQuality: 0.9) { picture = (item.id, data) }
        var facts = [fact(.commonIdentifierTitle, page?.title ?? item.title)]
        if let name = item.channel?.name { facts.append(fact(.iTunesMetadataTrackSubTitle, name)) }
        if let words = page?.description, !words.isEmpty { facts.append(fact(.commonIdentifierDescription, words)) }
        if let picture, picture.id == item.id {
            let art = AVMutableMetadataItem()
            art.identifier = .commonIdentifierArtwork
            art.value = picture.data as NSData
            art.dataType = kCMMetadataBaseDataType_JPEG as String
            art.extendedLanguageTag = "und"
            facts.append(art)
        }
        player.currentItem?.externalMetadata = facts
    }

    /// Chapters can be jumped to below the time line.
    private func markChapters() {
        guard let current = player.currentItem, let chapters = page?.chapters, chapters.count > 1, length > 0 else { return }
        let time = { (seconds: Double) in CMTime(seconds: seconds, preferredTimescale: 600) }
        let marks = chapters.indices.map { number in
            let end = number + 1 < chapters.count ? chapters[number + 1].start : length
            let start = chapters[number].start
            return AVTimedMetadataGroup(
                items: [fact(.commonIdentifierTitle, chapters[number].title)],
                timeRange: CMTimeRange(start: time(start), end: time(max(end, start + 0.1)))
            )
        }
        current.navigationMarkerGroups = [AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: marks)]
    }

    /// The tab with more videos, one swipe down from the time line.
    private func showMore() {
        suggestions = (page?.next.blocks.flatMap(\.items) ?? []).filter { $0.kind == .video }
        // One is enough. A new one would take away the card that was just chosen.
        guard !suggestions.isEmpty, screen.customInfoViewControllers.isEmpty else { return }
        let more = UIHostingController(rootView: MoreVideos())
        more.title = "More videos"
        more.preferredContentSize = CGSize(width: 0, height: 360)
        more.view.backgroundColor = .clear
        screen.customInfoViewControllers = [more]
    }

    private func makeMenus() {
        guard let item else { return }
        var menus: [UIMenuElement] = []
        if !captions.isEmpty {
            let off = UIAction(title: "Off", state: caption == nil ? .on : .off) { [weak self] _ in self?.choose(nil) }
            let all = captionChoices.map { one in
                UIAction(title: one.name, state: one == caption ? .on : .off) { [weak self] _ in self?.choose(one) }
            }
            menus.append(menu("Captions", caption == nil ? "captions.bubble" : "captions.bubble.fill", [off] + all))
        }
        if let voices = loaded?.player.voices, voices.count > 1 {
            menus.append(menu("Language", "waveform", voices.map { voice in
                UIAction(title: voice.name, state: voice == loaded?.player.voice ? .on : .off) { [weak self] _ in self?.choose(voice) }
            }))
        }
        if let heights = loaded?.player.video.map(\.height), !isLive, heights.count > 1 {
            let own = UIAction(title: "Automatic", state: limit == nil ? .on : .off) { [weak self] _ in self?.choose(height: nil) }
            menus.append(menu("Quality", "sparkles.tv", [own] + heights.map { height in
                UIAction(title: "\(height)p", state: limit == height ? .on : .off) { [weak self] _ in self?.choose(height: height) }
            }))
        }
        if !isLive, loaded != nil {
            menus.append(menu("Speed", "gauge.with.dots.needle.67percent", [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2].map { (speed: Float) in
                UIAction(title: speed == 1 ? "Normal" : "\(speed.formatted())×", state: speed == self.speed ? .on : .off) { [weak self] _ in
                    self?.choose(speed: speed)
                }
            }))
        }
        if let standing {
            let isLiked = standing.opinion == "like"
            menus.append(UIAction(title: isLiked ? "Liked" : "Like", image: UIImage(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")) { [weak self] _ in
                self?.think(isLiked ? "none" : "like")
            })
            if item.channel?.id != nil {
                let isOn = standing.subscribed ?? false
                menus.append(UIAction(title: isOn ? "Subscribed" : "Subscribe", image: UIImage(systemName: isOn ? "bell.fill" : "bell")) { [weak self] _ in
                    self?.subscribe(!isOn)
                })
            }
        }
        screen.transportBarCustomMenuItems = menus
        var actions = [UIAction(title: "From the start", image: UIImage(systemName: "gobackward")) { [weak self] _ in self?.player.seek(to: .zero) }]
        if let channel = item.channel, channel.id != nil {
            actions.append(UIAction(title: "Go to channel", image: UIImage(systemName: "person.crop.circle")) { [weak self] _ in
                self?.isOpen = false
                Stage.shared.show(.channel(channel))
            })
        }
        screen.infoViewActions = actions
    }

    private func menu(_ title: String, _ icon: String, _ children: [UIMenuElement]) -> UIMenu {
        UIMenu(title: title, image: UIImage(systemName: icon), options: .singleSelection, children: children)
    }

    // MARK: Choices

    private func choose(speed: Float) {
        self.speed = speed
        player.defaultRate = speed
        if player.timeControlStatus != .paused { player.rate = speed }
        makeMenus()
    }

    private func choose(height: Int?) {
        limit = height
        again(loaded)
    }

    /// Goes on in another language, only for this video.
    private func choose(_ voice: Voice) {
        guard let loaded, voice != loaded.player.voice else { return }
        again(Loaded(loaded.reply, voice: voice.id))
    }

    /// The same video comes again, from here on.
    private func again(_ loaded: Loaded?) {
        guard let loaded else { return }
        if startAt == nil, seconds > 0 { startAt = seconds }
        isExact = true
        renewing = nil
        play(loaded)
    }

    private func choose(_ caption: Caption?) {
        hasChosenCaption = true
        show(caption)
        makeMenus()
    }

    private func show(_ caption: Caption?) {
        self.caption = caption
        lines = []
        words.say(nil)
        guard let caption else { return }
        Task {
            let lines = await YouTube.shared.lines(caption)
            guard self.caption == caption else { return }
            self.lines = lines
            // A paused video doesn't tell the time.
            sayLine()
        }
    }

    private func main(_ language: String) -> String { language.split(separator: "-").first.map(String.init) ?? "" }

    /// Written by a person rather than by a computer.
    private func track(in language: String) -> Caption? {
        let fits = captions.filter { main($0.language) == main(language) }
        return fits.first { $0.language == language && !$0.automatic } ?? fits.first { !$0.automatic } ?? fits.first
    }

    /// The own languages and the spoken one first: some videos have fifty.
    private var captionChoices: [Caption] {
        let spoken = captions.first { $0.automatic }?.language ?? ""
        let near = Set((Locale.preferredLanguages + [spoken]).map(main).filter { !$0.isEmpty })
        return captions.filter { near.contains(main($0.language)) } + captions.filter { !near.contains(main($0.language)) }
    }

    // MARK: The account

    private func learnStanding(_ id: String) {
        guard Account.shared.isSignedIn, standing == nil else { return }
        let channel = item?.channel?.id
        Task {
            guard let key = try? await Account.shared.key() else { return }
            // Without a history YouTube doesn't get to know which video is open.
            let found = await YouTube.shared.standing(Account.shared.keepsHistory ? id : nil, channel: channel, key: key)
            guard item?.id == id, standing == nil else { return }
            standing = found ?? Standing()
            makeMenus()
        }
    }

    private func change(_ new: Standing, _ work: @escaping (String) async throws -> Void) {
        let (id, before) = (item?.id, standing)
        standing = new
        makeMenus()
        Task {
            do {
                try await work(try await Account.shared.key())
            } catch {
                guard item?.id == id else { return }
                standing = before
                makeMenus()
            }
        }
    }

    private func think(_ opinion: String) {
        guard let id = item?.id else { return }
        change(Standing(subscribed: standing?.subscribed, opinion: opinion)) { try await YouTube.shared.like(id, opinion, key: $0) }
    }

    private func subscribe(_ on: Bool) {
        guard let channel = item?.channel?.id else { return }
        change(Standing(subscribed: on, opinion: standing?.opinion)) { try await YouTube.shared.subscribe(to: channel, on, key: $0) }
    }

    /// Only with a history: without one YouTube doesn't get to know what is open.
    private func askAccount(_ id: String, follows: Bool) {
        guard Account.shared.isSignedIn, Account.shared.keepsHistory else { return }
        let asking = Task { () -> HistoryAddresses? in
            guard let key = try? await Account.shared.key() else { return nil }
            return await YouTube.shared.historyAddresses(id, key: key)
        }
        self.asking = asking
        guard follows else { return }
        Task {
            if let place = await asking.value?.start, item?.id == id { follow(to: place) }
        }
    }

    /// YouTube knows to the second where the account stopped, maybe in another app.
    private func follow(to place: Double) {
        let here = max(startAt ?? 0, seconds)
        guard let item, Watching.shared.goesOn, !isLive, place > 15, abs(place - here) > 10,
              place > here || !Places.shared.isFresh(item.id), length == 0 || place < length * 0.95,
              // Later it would only be a surprise.
              -opened.timeIntervalSinceNow < 10
        else { return }
        if player.currentItem?.status == .readyToPlay, startAt == nil { jump(to: place) } else { startAt = place }
    }

    private func startHistory() {
        guard let item, history == nil else { return }
        Watched.add(item.id)
        guard let asking else { return }
        let play = String((0..<16).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_".randomElement()! })
        Task {
            guard let addresses = await asking.value, let key = try? await Account.shared.key(),
                  self.item?.id == item.id, history == nil, Account.shared.keepsHistory
            else { return }
            history = History(addresses: addresses, play: play, from: seconds)
            await YouTube.shared.report(addresses.started, play: play, from: seconds, seconds: seconds, started: true, key: key)
        }
    }

    /// Once a minute is enough for YouTube to know where to go on.
    private func report(isLast: Bool) {
        guard let history, Account.shared.keepsHistory, isLast || -history.last.timeIntervalSinceNow > 60, seconds > 1,
              abs(seconds - history.from) > 1
        else { return }
        self.history?.last = Date()
        self.history?.from = seconds
        let seconds = seconds
        // tvOS freezes an app that was left. This asks for the moment the report needs.
        let time = UIApplication.shared.beginBackgroundTask()
        Task {
            if let key = try? await Account.shared.key() {
                await YouTube.shared.report(history.addresses.progress, play: history.play, from: history.from, seconds: seconds, started: false, key: key)
            }
            if time != .invalid { UIApplication.shared.endBackgroundTask(time) }
        }
    }

    // MARK: Controls

    private static let low: CGFloat = -90
    /// Above the title, the time line and the tabs.
    private static let high: CGFloat = -490

    /// The captions make room for the controls.
    nonisolated func playerViewController(
        _ controller: AVPlayerViewController, willTransitionToVisibilityOfTransportBar isVisible: Bool,
        with coordinator: any AVPlayerViewControllerAnimationCoordinator
    ) {
        MainActor.assumeIsolated {
            hasControls = isVisible
            placeCaptions()
        }
    }

    private func placeCaptions() {
        let place = hasControls || hasTabs ? Self.high : Self.low
        guard let floor, floor.constant != place else { return }
        floor.constant = place
        UIView.animate(withDuration: Motion.isOff ? 0 : 0.25) { self.screen.contentOverlayView?.layoutIfNeeded() }
    }

    // MARK: In the corner

    nonisolated func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(_ controller: AVPlayerViewController) -> Bool { false }

    nonisolated func playerViewControllerDidStartPictureInPicture(_ controller: AVPlayerViewController) {
        MainActor.assumeIsolated {
            isInCorner = true
            isOpen = false
        }
    }

    nonisolated func playerViewController(
        _ controller: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated { if item != nil { isOpen = true } }
        done(true)
    }

    nonisolated func playerViewControllerDidStopPictureInPicture(_ controller: AVPlayerViewController) {
        MainActor.assumeIsolated {
            isInCorner = false
            if !isOpen { wasClosed() }
        }
    }

    #if DEBUG
    /// Apple's own test video in the place of one from YouTube, which refuses videos to
    /// data centers. It takes the same way as a real one, with captions and chapters.
    func openDemo() {
        leave()
        let channel = Channel(name: "Demo channel", id: "UCdemo", avatar: nil, verified: true)
        let more = (1...8).map { number in
            Item(
                kind: .video, id: "demo\(number)", title: "Another video, number \(number)", thumbnail: nil, channel: channel,
                views: "1.4M views", age: "3 years ago", length: "12:34", live: false
            )
        }
        item = Item(
            kind: .video, id: "jNQXAC9IVRw", title: "A video to look at the player with", thumbnail: nil, channel: channel,
            views: "1.4M views", age: "3 years ago", length: "30:00", live: false
        )
        page = Watch(
            title: nil, views: nil, date: nil, likes: nil, description: "What the video is about.", channel: channel, subscribers: nil,
            next: Feed(blocks: [Block(title: nil, layout: .list, items: more)], more: nil), comments: nil,
            chapters: [Chapter(start: 0, title: "The start"), Chapter(start: 300, title: "The middle"), Chapter(start: 1200, title: "The end")]
        )
        let sizes = [1080, 720, 480].map { height in
            """
            {"itag":\(height),"url":"https://example.com/\(height)","mimeType":"video/mp4; codecs=\\"avc1.640028\\"","bitrate":\(height)000,\
            "width":\(height * 16 / 9),"height":\(height),"contentLength":"1000000",\
            "initRange":{"start":"0","end":"700"},"indexRange":{"start":"701","end":"900"}}
            """
        }
        let reply = """
            {"playabilityStatus":{"status":"OK"},"videoDetails":{"title":"Demo","lengthSeconds":"1800"},\
            "streamingData":{"adaptiveFormats":[\(sizes.joined(separator: ","))],\
            "hlsManifestUrl":"https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8"},\
            "captions":{"playerCaptionsTracklistRenderer":{"captionTracks":[\
            {"baseUrl":"https://example.com/en","languageCode":"en","name":{"simpleText":"English"}},\
            {"baseUrl":"https://example.com/fr","languageCode":"fr","name":{"simpleText":"French"}}]}}}
            """
        (isOpen, isWaiting) = (true, true)
        standing = Standing(subscribed: true, opinion: "none")
        guard let demo = Loaded(Data(reply.utf8), voice: nil) else { return fail("The demo can't be read.") }
        showMore()
        play(demo)
        caption = captions.first
        lines = [Line(start: 0, end: 1800, spoken: 1800, words: "Captions stand here,\nabove the lower edge.")]
        makeMenus()
    }
    #endif
}

/// Captions, a bit above the lower edge.
private final class CaptionLabel: UILabel {
    private let edge = UIEdgeInsets(top: 10, left: 24, bottom: 10, right: 24)

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        font = UIFont(name: "GoogleSansFlex-Regular", size: 44) ?? .systemFont(ofSize: 44, weight: .medium)
        textColor = .white
        textAlignment = .center
        numberOfLines = 0
        backgroundColor = .black.withAlphaComponent(0.72)
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }

    func say(_ new: String?) {
        guard new != text else { return }
        text = new
        isHidden = new?.isEmpty ?? true
    }

    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: edge)) }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines lines: Int) -> CGRect {
        super.textRect(forBounds: bounds.inset(by: edge), limitedToNumberOfLines: lines)
            .inset(by: UIEdgeInsets(top: -edge.top, left: -edge.left, bottom: -edge.bottom, right: -edge.right))
    }
}

private struct CinemaScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> AVPlayerViewController { Cinema.shared.screen }
    func updateUIViewController(_ screen: AVPlayerViewController, context: Context) {}
}

struct CinemaPage: View {
    @State private var cinema = Cinema.shared
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let problem = cinema.problem {
                VStack(spacing: 40) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 80)).foregroundStyle(palette[.primary])
                    Text(problem).font(.google(34, .medium)).foregroundStyle(.white).multilineTextAlignment(.center).frame(maxWidth: 1000)
                    HStack(spacing: 30) {
                        Button("Try again") { cinema.retry() }
                        Button("Close") { cinema.isOpen = false }
                    }
                    .buttonStyle(Pill())
                }
            } else {
                CinemaScreen().ignoresSafeArea()
                if cinema.isWaiting { opening.allowsHitTesting(false).transition(.opacity) }
            }
        }
        .animation(Motion.effect, value: cinema.isWaiting)
    }

    private var opening: some View {
        ZStack {
            Color.black
            Picture(address: cinema.item?.thumbnail, width: 960)
                .aspectRatio(16 / 9, contentMode: .fit)
                .opacity(0.35)
            VStack(spacing: 36) {
                ProgressView().scaleEffect(1.6)
                Text(cinema.item?.title ?? "").font(.google(38, .semibold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
            }
            .frame(maxWidth: 1200)
        }
        .ignoresSafeArea()
    }
}

/// What YouTube suggests, inside the player.
private struct MoreVideos: View {
    @State private var cinema = Cinema.shared

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 36) {
                // What was in line, from a playlist for example, still comes after it.
                ForEach(cinema.suggestions) { VideoCard(item: $0, width: 340, rest: cinema.queue) }
            }
            .padding(.vertical, 24)
        }
        .scrollClipDisabled()
        // The player is dark in light mode, too.
        .environment(\.palette, ThemeStore.shared.dark)
        .environment(\.colorScheme, .dark)
    }
}
