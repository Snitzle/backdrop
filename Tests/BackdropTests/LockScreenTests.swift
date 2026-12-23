import Foundation
import XCTest
@testable import Backdrop

final class LockScreenTests: XCTestCase {
    private func settings(provider: String) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["Displays": ["A": ["Linked": ["Content": ["Choices": [["Provider": provider]]]]]]],
            format: .binary, options: 0)
    }

    func testRestartsOnlyWhenSelectedExtensionIsNotRunning() throws {
        let selected = try settings(provider: "local.backdrop.wallpaper")
        XCTAssertTrue(LockScreen.needsRestart(settings: selected, extensionRunning: false))
        XCTAssertFalse(LockScreen.needsRestart(settings: selected, extensionRunning: true))
    }

    func testLeavesOtherWallpapersAlone() throws {
        let other = try settings(provider: "com.apple.wallpaper.choice.image")
        XCTAssertFalse(LockScreen.needsRestart(settings: other, extensionRunning: false))
        XCTAssertFalse(LockScreen.needsRestart(settings: nil, extensionRunning: false))
    }
}
