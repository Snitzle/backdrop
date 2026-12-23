import Foundation
import XCTest
@testable import Underplay

final class ConfigTests: XCTestCase {
    func testChooseForAllKeepsSizesAndSwitchesEveryDisplayToNewAnimation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func clip(_ name: String) throws -> URL {
            let url = directory.appendingPathComponent(name + ".mp4")
            try Data([1]).write(to: url)
            return url
        }

        let maze = try clip("maze-1920x1080")
        let large = try clip("maze-2560x1440")
        let other = try clip("other-1920x1080")
        let otherLarge = try clip("other-2560x1440")
        var config = Config()
        config.defaultVideo = maze.path
        config.displays["main"] = .init(name: "Retina", video: large.path)
        config.displays["large"] = .init(video: large.path)
        config.displays["small"] = .init()

        config.chooseForAll(maze)
        XCTAssertEqual(config.video(forDisplay: "main"), large)
        XCTAssertEqual(config.video(forDisplay: "large"), large)
        XCTAssertEqual(config.video(forDisplay: "small"), maze)

        config.chooseForAll(other)
        let restored = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(restored.video(forDisplay: "main"), otherLarge)
        XCTAssertEqual(restored.displays["main"]?.name, "Retina")
        XCTAssertEqual(restored.video(forDisplay: "large"), otherLarge)
        XCTAssertEqual(restored.video(forDisplay: "small"), other)
        XCTAssertEqual(restored.video(forDisplay: "new"), other)

        config.chooseForAll(try clip("only-1920x1080"))
        XCTAssertNil(config.displays["main"]?.video)
        XCTAssertEqual(config.video(forDisplay: "large"), config.video(forDisplay: "small"))
    }

    func testPlainFileReplacesUnrelatedOverrides() {
        var config = Config()
        config.displays["offline"] = .init(video: "/old-2560x1440.mp4")
        config.displays["main"] = .init(video: "/another.mov")
        config.chooseForAll(URL(fileURLWithPath: "/movie.mp4"))
        XCTAssertEqual(config.defaultVideo, "/movie.mp4")
        XCTAssertTrue(config.displays.values.allSatisfy { $0.video == nil })
    }
}
