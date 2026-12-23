// UnderplayWallpaper: a system wallpaper extension (com.apple.wallpaper).
//
// macOS draws the desktop and the lock screen from whichever wallpaper extension is
// selected in System Settings > Wallpaper; WallpaperAgent hosts it. This extension
// lists the videos in ~/Movies/Wallpapers as choices, and plays the chosen one with
// Apple's own VideoWallpaper from the private WallpaperExtensionKit framework (the
// same type Apple's Aerials use), declared in PrivateSDK/.
//
// Logs at error level so they persist in the unified log:
//   /usr/bin/log show --last 10m --predicate 'subsystem == "local.underplay.wallpaper"'

import AppKit
import AVFoundation
import ExtensionFoundation
import Foundation
import os
import WallpaperExtensionKit
import WallpaperTypes

private let log = Logger(subsystem: "local.underplay.wallpaper", category: "extension")

@main
struct UnderplayWallpaper: WallpaperExtension, WallpaperExtensionSettingsProvider {
    init() {
        log.error("launched pid=\(getpid(), privacy: .public)")
    }

    // MARK: Choices shown in System Settings > Wallpaper

    func settingsViewModel(for contentType: WallpaperSettingsViewModel.ContentType) async throws -> WallpaperSettingsViewModel {
        let videos = VideoLibrary.videos()
        log.error("settingsViewModel(for: \(contentType.rawValue, privacy: .public)) -> \(videos.count, privacy: .public) videos")
        var items: [WallpaperSettingsItem] = []
        for url in videos {
            let configuration = try VideoWallpaperConfiguration(videos: [Video(url: url)]).encode()
            let thumbnail = await Thumbnails.url(for: url)
            items.append(WallpaperSettingsItem(
                id: .init(url.path),
                localizedName: VideoLibrary.displayName(for: url),
                thumbnail: .image(url: thumbnail),
                configurationData: configuration,
                isDownloaded: true,
                options: { [] }))
        }
        let group = WallpaperSettingsGroup(
            id: .init("local.underplay.videos"),
            localizedName: "Underplay",
            systemImageName: "play.rectangle",
            items: items)
        return WallpaperSettingsViewModel(groups: [group], refreshPolicy: .default)
    }

    // MARK: The wallpaper itself

    func makeWallpaper(request: WallpaperCreationRequest, host: any WallpaperHostProxy) async throws -> any Wallpaper {
        log.error("makeWallpaper: \(request.descriptor.configuration.count, privacy: .public) bytes of configuration")
        let configuration = try VideoWallpaperConfiguration.decode(request.descriptor.configuration)
        let wallpaper = try await SteadyVideoWallpaper(request: request, host: host, configuration: configuration)
        log.error("makeWallpaper: SteadyVideoWallpaper ready")
        return wallpaper
    }
}

/// Videos in ~/Movies/Wallpapers (read-only access granted by the extension's entitlements).
enum VideoLibrary {
    static let extensions: Set<String> = ["mp4", "mov", "m4v"]

    /// The real home folder; inside the sandbox, NSHomeDirectory() is the container.
    static var root: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Movies/Wallpapers", isDirectory: true)
    }

    static func videos() -> [URL] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            log.error("cannot read \(root.path, privacy: .public)")
            return []
        }
        return walker.compactMap { $0 as? URL }
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.path < $1.path }
    }

    /// "Ocean · 2560x1440" from ~/Movies/Wallpapers/Ocean/ocean-waves-2560x1440.mp4
    static func displayName(for url: URL) -> String {
        let folder = url.deletingLastPathComponent().lastPathComponent
        let file = url.deletingPathExtension().lastPathComponent
        let size = file.split(separator: "-").last.map(String.init) ?? file
        return folder == "Wallpapers" ? file : "\(folder) · \(size)"
    }
}

/// First-frame thumbnails, cached in the extension's container.
enum Thumbnails {
    static func url(for video: URL) async -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let name = video.path.replacingOccurrences(of: "/", with: "_") + ".png"
        let out = caches.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: out.path) { return out }
        do {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
            generator.maximumSize = CGSize(width: 640, height: 640)
            let (image, _) = try await generator.image(at: .zero)
            let rep = NSBitmapImageRep(cgImage: image)
            try rep.representation(using: .png, properties: [:])?.write(to: out)
            return out
        } catch {
            log.error("thumbnail failed for \(video.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return video
        }
    }
}
