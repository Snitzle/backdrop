import CoreGraphics
import Foundation
import XCTest
@testable import Underplay

final class CoverageMonitorTests: XCTestCase {
    private let display = CGRect(x: -2646, y: -1440, width: 2560, height: 1440)

    func testUncoveredShare() {
        func share(_ windows: [CGRect]) -> Double { CoverageMonitor.uncoveredShare(of: display, by: windows) }
        let left = CGRect(x: -2646, y: -1440, width: 1280, height: 1440)
        XCTAssertEqual(share([]), 1)
        XCTAssertEqual(share([display]), 0)
        XCTAssertEqual(share([left]), 0.5, accuracy: 1e-9)
        XCTAssertEqual(share([left, left.offsetBy(dx: -500, dy: 0)]), 0.5, accuracy: 1e-9, "overlaps count once")
        XCTAssertEqual(share([left, left.offsetBy(dx: 1280, dy: 0)]), 0, accuracy: 1e-9, "side by side")
        XCTAssertEqual(share([CGRect(x: 0, y: 0, width: 1728, height: 1117)]), 1, "window on another display")
        // A maximised window leaves only the menu bar strip.
        XCTAssertLessThan(share([CGRect(x: -2646, y: -1410, width: 2560, height: 1410)]), CoverageMonitor.threshold)
    }

    func testOnlyOpaqueOrdinaryWindowsCover() {
        func window(layer: Int, alpha: Double) -> [String: Any] {
            [kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: display.dictionaryRepresentation]
        }
        XCTAssertEqual(CoverageMonitor.coveringFrames(in: [window(layer: 0, alpha: 1)]), [display])
        XCTAssertEqual(CoverageMonitor.coveringFrames(in: [window(layer: 20, alpha: 1), window(layer: 0, alpha: 0.8)]), [])
    }

    func testReportsCoveringAndRevealingThenStops() {
        var windows: [CGRect] = []
        var reads = 0
        let monitor = CoverageMonitor { reads += 1; return windows }
        func waitForChange(_ change: () -> Void, within seconds: TimeInterval) {
            let changed = expectation(description: "coverage changed")
            monitor.onChange = { changed.fulfill() }
            change()
            wait(for: [changed], timeout: seconds)
            monitor.onChange = nil
        }

        monitor.watch([7: display])
        XCTAssertEqual(monitor.covered, [])
        waitForChange({ windows = [display] }, within: 3)
        XCTAssertEqual(monitor.covered, [7])
        waitForChange({ windows = [] }, within: 1)
        XCTAssertEqual(monitor.covered, [])

        windows = [display]
        monitor.watch([:])
        let readsWhenStopped = reads
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2.6))
        XCTAssertEqual(reads, readsWhenStopped, "no checks while stopped")
        monitor.watch([7: display])
        XCTAssertEqual(monitor.covered, [7], "current as soon as watching resumes")
        monitor.watch([:])
    }

    func testPauseWhenCoveredIsOnForExistingConfigFiles() throws {
        XCTAssertTrue(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)).pauseWhenCovered)
        XCTAssertFalse(try JSONDecoder().decode(Config.self, from: Data(#"{"pauseWhenCovered": false}"#.utf8)).pauseWhenCovered)
    }
}
