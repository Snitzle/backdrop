import Foundation
import XCTest
@testable import Backdrop

final class LockScreenTests: XCTestCase {
    private func settings(provider: String) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["Displays": ["A": ["Linked": ["Content": ["Choices": [["Provider": provider]]]]]]],
            format: .binary, options: 0)
    }

    private let app = "/Applications/Backdrop.app"
    private let binary = "/Contents/Extensions/BackdropWallpaper.appex/Contents/MacOS/BackdropWallpaper"

    func testRestartsUnlessThisAppsExtensionIsRunning() throws {
        let selected = try settings(provider: "local.backdrop.wallpaper")
        func restarts(_ running: [String]) -> Bool {
            LockScreen.needsRestart(settings: selected, runningPaths: running, app: app)
        }
        XCTAssertTrue(restarts(["/sbin/launchd"]))
        XCTAssertFalse(restarts(["/sbin/launchd", app + binary]))
        XCTAssertTrue(restarts(["/Old/Backdrop.app" + binary]), "left over from a replaced copy")
    }

    func testLeavesOtherWallpapersAlone() throws {
        let other = try settings(provider: "com.apple.wallpaper.choice.image")
        XCTAssertFalse(LockScreen.needsRestart(settings: other, runningPaths: [], app: app))
        XCTAssertFalse(LockScreen.needsRestart(settings: nil, runningPaths: [], app: app))
    }
}
