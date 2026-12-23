import QuartzCore
import WallpaperExtensionKit

/// Apple's VideoWallpaper, minus the slow-down it plays when the Mac is unlocked.
///
/// That slow-down needs the temporal layers Apple encodes into its own Aerials. Ordinary
/// videos don't have them, so the player fails with VideoSampleReadingErrors.noTemporalInfo,
/// clears its picture and ignores every later play: the next lock screen is black.
///
/// Suspending the player pauses it without the slow-down, so each change between the desktop
/// and the lock screen (or screen saver) is made while it is suspended.
final class SteadyVideoWallpaper: Wallpaper {
    private let video: VideoWallpaper
    private var mode: WallpaperPresentationMode

    init(request: WallpaperCreationRequest, host: any WallpaperHostProxy, configuration: VideoWallpaperConfiguration) async throws {
        video = try await VideoWallpaper(request: request, host: host, configuration: configuration, shouldLoop: true)
        mode = request.presentationMode
    }

    var layer: CALayer { video.layer }

    func update(request: WallpaperUpdateRequest) async {
        let previous = mode
        mode = request.presentationMode
        if (previous == .default) != (mode == .default) {
            await video.update(request: request.suspended(in: previous))
            await video.update(request: request.suspended(in: mode))
        }
        await video.update(request: request)
    }

    func snapshot() async throws -> WallpaperSnapshot { try await video.snapshot() }

    func invalidate() { video.invalidate() }
}

private extension WallpaperUpdateRequest {
    func suspended(in mode: WallpaperPresentationMode) -> WallpaperUpdateRequest {
        WallpaperUpdateRequest(
            presentationMode: mode,
            activityState: .suspended,
            systemAppearance: systemAppearance,
            destination: destination,
            debugBackgrounds: debugBackgrounds)
    }
}
