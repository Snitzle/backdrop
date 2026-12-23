import Darwin
import Foundation
import os

/// Keeps the lock screen's video alive when Underplay starts.
///
/// macOS draws the lock screen through Underplay's wallpaper extension. Launching Underplay can
/// make macOS register the app again, which kills that extension, and WallpaperAgent doesn't
/// start it again: the lock screen stays black. After an update, the extension from the
/// replaced copy can also keep running. A restarted WallpaperAgent fixes both.
enum LockScreen {
    static let provider = "local.underplay.wallpaper"
    private static let log = Logger(subsystem: "local.underplay", category: "lockscreen")
    private static let store = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")

    /// Call once at launch. Waits for macOS to finish registering the app first.
    static func restoreAfterLaunch() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
            let paths = runningPaths()
            guard needsRestart(settings: try? Data(contentsOf: store), runningPaths: Array(paths.values), app: appPath) else { return }
            for (pid, path) in paths where path == "/System/Library/CoreServices/WallpaperAgent.app/Contents/MacOS/WallpaperAgent" {
                log.notice("This app's wallpaper extension is selected but not running; restarting WallpaperAgent")
                kill(pid, SIGTERM)  // launchd starts it again
            }
        }
    }

    /// Only when Underplay is chosen in System Settings > Wallpaper and this copy of the app isn't drawing it.
    static func needsRestart(settings: Data?, runningPaths: [String], app: String) -> Bool {
        guard let settings, settings.range(of: Data(provider.utf8)) != nil else { return false }
        return !runningPaths.contains(app + "/Contents/Extensions/UnderplayWallpaper.appex/Contents/MacOS/UnderplayWallpaper")
    }

    /// Without symlinks, as the kernel reports process paths.
    private static var appPath: String {
        guard let resolved = realpath(Bundle.main.bundlePath, nil) else { return Bundle.main.bundlePath }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Executable paths of this user's processes.
    private static func runningPaths() -> [pid_t: String] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        var paths: [pid_t: String] = [:]
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(max(0, Int(count))) {
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_uid == getuid(),
                  proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            paths[pid] = String(cString: buffer)
        }
        return paths
    }
}
