// A video on its way into Apple's player. The iPhone and the Apple TV app both use this.

import AVFoundation
import RustTubeCore

/// A video ready for Apple's player, for whoever only wants to play it.
@MainActor
final class Opened {
    let item: AVPlayerItem
    /// The player doesn't keep it, so this has to.
    private let playlists: Playlists

    init?(_ loaded: Loaded) {
        let video = loaded.player
        let options = [AVURLAssetHTTPUserAgentKey: YouTube.agent]
        playlists = Playlists(loaded)
        if !video.live, !video.video.isEmpty, video.audio != nil {
            let asset = AVURLAsset(url: URL(string: "rusttube://stream/master.m3u8")!, options: options)
            asset.resourceLoader.setDelegate(playlists, queue: .global(qos: .userInitiated))
            item = AVPlayerItem(asset: asset)
        } else if let url = (video.hls ?? video.simple).flatMap({ URL(string: $0) }) {
            item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        } else {
            return nil
        }
    }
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
final class Playlists: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let loaded: Loaded
    var limit: Int?
    /// The server doesn't take the addresses anymore. Apple's player only hears that something went wrong.
    var refused: (@Sendable () -> Void)?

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
        guard let itag = Int(name) else {
            return Core.call(rt_master, Core.joined(Loaded.Phone(voice: loaded.voice, tallest: limit), loaded.reply))
        }
        let all = loaded.player.video + [loaded.player.audio].compactMap { $0 }
        guard let stream = all.first(where: { $0.itag == itag }) else { return nil }
        let index: Data
        do {
            index = try await YouTube.shared.index(of: stream)
        } catch Problem.refused(400..<410) {
            refused?()
            return nil
        } catch {
            return nil
        }
        return Core.call(rt_pieces, Core.joined(Loaded.Phone(voice: loaded.voice, itag: itag, reply: loaded.reply.count), loaded.reply, index))
    }
}
