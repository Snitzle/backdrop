import Foundation
import XCTest
@testable import Underplay

final class LockScreenTests: XCTestCase {
    private func settings(provider: String) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["Displays": ["A": ["Linked": ["Content": ["Choices": [["Provider": provider]]]]]]],
            format: .binary, options: 0)
    }

    private let app = "/Applications/Underplay.app"
    private let binary = "/Contents/Extensions/UnderplayWallpaper.appex/Contents/MacOS/UnderplayWallpaper"

    func testRestartsUnlessThisAppsExtensionIsRunning() throws {
        let selected = try settings(provider: "local.underplay.wallpaper")
        func restarts(_ running: [String]) -> Bool {
            LockScreen.needsRestart(settings: selected, runningPaths: running, app: app)
        }
        XCTAssertTrue(restarts(["/sbin/launchd"]))
        XCTAssertFalse(restarts(["/sbin/launchd", app + binary]))
        XCTAssertTrue(restarts(["/Old/Underplay.app" + binary]), "left over from a replaced copy")
    }

    func testLeavesOtherWallpapersAlone() throws {
        let other = try settings(provider: "com.apple.wallpaper.choice.image")
        XCTAssertFalse(LockScreen.needsRestart(settings: other, runningPaths: [], app: app))
        XCTAssertFalse(LockScreen.needsRestart(settings: nil, runningPaths: [], app: app))
    }
}
