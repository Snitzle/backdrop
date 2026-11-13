import Foundation
import os

enum Log {
    static let app = Logger(subsystem: "local.backdrop", category: "app")
}

/// User settings, stored as JSON at ~/Library/Application Support/Backdrop/config.json.
/// Every key is optional so the file can be edited by hand.
struct Config: Codable {
    struct DisplayConfig: Codable {
        /// Human-readable name, written by the app so the file is easy to edit.
        var name: String?
        /// Video for this display; falls back to `defaultVideo` when nil.
        var video: String?
    }

    var defaultVideo: String?
    /// Keyed by display UUID (stable across reboots and reconnects).
    var displays: [String: DisplayConfig] = [:]
    var pauseOnBattery = false
    var pauseInLowPowerMode = true
    var manuallyPaused = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultVideo = try c.decodeIfPresent(String.self, forKey: .defaultVideo)
        displays = try c.decodeIfPresent([String: DisplayConfig].self, forKey: .displays) ?? [:]
        pauseOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? false
        pauseInLowPowerMode = try c.decodeIfPresent(Bool.self, forKey: .pauseInLowPowerMode) ?? true
        manuallyPaused = try c.decodeIfPresent(Bool.self, forKey: .manuallyPaused) ?? false
    }

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Backdrop", isDirectory: true)
    }

    static var fileURL: URL { directory.appendingPathComponent("config.json") }

    static func load() -> Config {
        guard let data = try? Data(contentsOf: fileURL) else { return Config() }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            Log.app.error("Could not read config, using defaults: \(error.localizedDescription, privacy: .public)")
            return Config()
        }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try enc.encode(self).write(to: Self.fileURL, options: .atomic)
        } catch {
            Log.app.error("Could not save config: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The video file a display should show, or nil if none is set or the file is missing.
    func video(forDisplay uuid: String) -> URL? {
        guard let path = displays[uuid]?.video ?? defaultVideo, !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
