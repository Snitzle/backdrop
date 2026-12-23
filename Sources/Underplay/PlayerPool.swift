import AVFoundation

/// One looping player for one video file. Any number of display windows can
/// attach their AVPlayerLayer to it; the video is decoded once for all of them
/// (measured in the WallSpike benchmark: 4 displays, 1 decode pipeline).
final class SharedPlayer {
    let url: URL
    let player = AVQueuePlayer()
    private let looper: AVPlayerLooper
    fileprivate(set) var windows: [WallpaperWindow] = []

    init(url: URL) {
        self.url = url
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        player.allowsExternalPlayback = false
    }

    var isPlaying: Bool { player.rate != 0 }

    func setPlaying(_ playing: Bool) {
        if playing, !isPlaying {
            player.play()
        } else if !playing, isPlaying {
            player.pause()
        }
    }

    func shutDown() {
        player.pause()
        looper.disableLooping()
        player.removeAllItems()
        for w in windows where w.playerLayer.player === player { w.playerLayer.player = nil }
        windows = []
    }
}

/// Owns one SharedPlayer per distinct video and decides which ones run.
final class PlayerPool {
    private var players: [URL: SharedPlayer] = [:]

    /// Points each window at the player for its video, creating and removing players as needed.
    func assign(_ assignments: [(window: WallpaperWindow, video: URL?)]) {
        var wanted: [URL: [WallpaperWindow]] = [:]
        for a in assignments {
            if let url = a.video {
                wanted[url, default: []].append(a.window)
            } else {
                a.window.playerLayer.player = nil
            }
        }
        for url in Array(players.keys) where wanted[url] == nil {
            players.removeValue(forKey: url)?.shutDown()
            Log.app.info("Stopped player for \(url.lastPathComponent, privacy: .public)")
        }
        for (url, windows) in wanted {
            let shared: SharedPlayer
            if let existing = players[url] {
                shared = existing
            } else {
                shared = SharedPlayer(url: url)
                players[url] = shared
                Log.app.info("Started player for \(url.lastPathComponent, privacy: .public)")
            }
            shared.windows = windows
            for w in windows where w.playerLayer.player !== shared.player {
                w.playerLayer.player = shared.player
            }
        }
    }

    /// Runs a player only while playback is allowed and at least one of its windows can be seen.
    @discardableResult
    func updatePlayback(allowed: Bool) -> (playing: Int, total: Int) {
        var playing = 0
        for shared in players.values {
            let run = allowed && shared.windows.contains { $0.isShowing }
            shared.setPlaying(run)
            if run { playing += 1 }
        }
        return (playing, players.count)
    }

    var isEmpty: Bool { players.isEmpty }
}
