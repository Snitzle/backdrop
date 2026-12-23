// Runs Apple's video player through lock and unlock without locking the Mac.
//   lock-cycle-test <original|steady> <video> [seconds per lock]
// Exits 0 only if frames were still arriving at the end of every lock.
import AppKit
import OSLog
import WallpaperExtensionKit

struct Host: WallpaperHostProxy { func invalidateSnapshots() async throws {} }

@main
struct LockCycleTest {
    static func main() async throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let args = CommandLine.arguments
        let steady = args[1] == "steady"
        let hold = args.count > 3 ? Double(args[3])! : 8
        let configuration = VideoWallpaperConfiguration(videos: [Video(url: URL(fileURLWithPath: args[2]))])
        let destination = WallpaperDestination(
            size: CGSize(width: 1920, height: 1080), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            scaleFactor: 1, directDisplayID: CGMainDisplayID())
        let creation = WallpaperCreationRequest(
            descriptor: WallpaperDescriptor(files: [], configuration: try configuration.encode(), optionValues: nil),
            cacheDirectory: nil, destination: destination, isPreview: false, presentationMode: .default,
            activityState: .active, systemAppearance: .light, debugBackgrounds: false)
        let wallpaper: any Wallpaper = steady
            ? try await SteadyVideoWallpaper(request: creation, host: Host(), configuration: configuration)
            : try await VideoWallpaper(request: creation, host: Host(), configuration: configuration, shouldLoop: true)
        func set(_ mode: WallpaperPresentationMode, _ activity: WallpaperActivityState = .active) async {
            await wallpaper.update(request: WallpaperUpdateRequest(
                presentationMode: mode, activityState: activity, systemAppearance: .light,
                destination: destination, debugBackgrounds: false))
        }
        try await Task.sleep(for: .seconds(2))

        var passed = true
        for cycle in 1...3 {
            await set(.locked)
            try await Task.sleep(for: .seconds(hold))
            let playing = try playerIsRunning()
            passed = passed && playing.ok
            print("\(args[1]) lock \(cycle): \(playing.ok ? "PLAYING" : "NO PICTURE")  \(playing.detail)")
            if cycle == 2 {  // Displays sleep while locked, then wake.
                await set(.locked, .suspended)
                try await Task.sleep(for: .seconds(1))
                await set(.locked)
                try await Task.sleep(for: .seconds(1))
            }
            await set(.default)
            try await Task.sleep(for: .seconds(3))
        }
        let errors = try entries(since: 600).filter { $0.contains("Error handling sample") }.count
        print("\(args[1]) player errors: \(errors)")
        exit(passed && errors == 0 ? 0 : 1)
    }

    static func entries(since seconds: Double) throws -> [String] {
        // The store may return entries older than the requested position, so filter by date too.
        let start = Date(timeIntervalSinceNow: -seconds)
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        return try store.getEntries(at: store.position(date: start)).filter { $0.date >= start }.map(\.composedMessage)
    }

    /// CoreMedia logs each video queue's frame count every six seconds.
    static func playerIsRunning() throws -> (ok: Bool, detail: String) {
        let counts = try entries(since: 6.5).compactMap { line -> Int? in
            guard line.contains("FigVideoQueueGMStats"), let end = line.range(of: " frames enqueued") else { return nil }
            return line[..<end.lowerBound].split(separator: " ").last.flatMap { Int($0) }
        }
        let best = counts.max() ?? 0
        return (best > 30, "most frames in the last 6s report: \(best)")
    }
}
