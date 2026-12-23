import CoreGraphics
import Foundation

/// Finds displays whose wallpaper is almost entirely behind app windows.
///
/// macOS reports a wallpaper window as visible while any sliver shows, and the menu bar strip
/// always does, so a display full of windows never counts as hidden. macOS sends no event when
/// that changes either, so this compares window frames on a timer (about 1 ms per check).
final class CoverageMonitor {
    /// A display counts as covered when less than this share of its wallpaper shows.
    static let threshold = 0.10

    private(set) var covered: Set<CGDirectDisplayID> = []
    var onChange: (() -> Void)?

    private var displays: [CGDirectDisplayID: CGRect] = [:]
    private var timer: Timer?
    private let windowFrames: () -> [CGRect]

    init(windowFrames: @escaping () -> [CGRect] = CoverageMonitor.onScreenWindowFrames) {
        self.windowFrames = windowFrames
    }

    deinit { timer?.invalidate() }

    /// Starts watching these displays, or stops when empty. `covered` is current on return.
    func watch(_ displays: [CGDirectDisplayID: CGRect]) {
        guard displays != self.displays else { return }
        self.displays = displays
        update()
    }

    @discardableResult
    private func update() -> Bool {
        let previous = covered
        if displays.isEmpty {
            covered = []
        } else {
            let frames = windowFrames()
            covered = Set(displays.filter { Self.uncoveredShare(of: $0.value, by: frames) < Self.threshold }.keys)
        }
        schedule()
        return covered != previous
    }

    /// Checks more often while something is covered, so video resumes soon after it's revealed.
    private func schedule() {
        let interval: TimeInterval? = displays.isEmpty ? nil : covered.isEmpty ? 2 : 0.5
        guard interval != timer?.timeInterval else { return }
        timer?.invalidate()
        timer = interval.map { interval in
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                guard let self, self.update() else { return }
                self.onChange?()
            }
            timer.tolerance = interval / 5
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    // MARK: Measuring

    /// Frames of ordinary app windows, in the same coordinates as CGDisplayBounds.
    static func onScreenWindowFrames() -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return coveringFrames(in: list as? [[String: Any]] ?? [])
    }

    /// Skips see-through windows and other window levels: the Dock, for one, keeps an
    /// invisible window over the whole main display.
    static func coveringFrames(in windows: [[String: Any]]) -> [CGRect] {
        windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowAlpha as String] as? Double ?? 1 >= 1,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }

    /// Share (0 to 1) of `display` that no window overlaps.
    static func uncoveredShare(of display: CGRect, by windows: [CGRect]) -> Double {
        guard !display.isEmpty else { return 0 }
        let parts = windows.map { $0.intersection(display) }.filter { !$0.isEmpty }
        // Window edges cut the display into cells that are each fully covered or fully clear.
        let xs = Set(parts.flatMap { [$0.minX, $0.maxX] } + [display.minX, display.maxX]).sorted()
        let ys = Set(parts.flatMap { [$0.minY, $0.maxY] } + [display.minY, display.maxY]).sorted()
        var clear: CGFloat = 0
        for (left, right) in zip(xs, xs.dropFirst()) {
            for (top, bottom) in zip(ys, ys.dropFirst()) {
                let centre = CGPoint(x: (left + right) / 2, y: (top + bottom) / 2)
                if !parts.contains(where: { $0.contains(centre) }) { clear += (right - left) * (bottom - top) }
            }
        }
        return Double(clear / (display.width * display.height))
    }
}
