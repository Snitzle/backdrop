import AppKit
import AVFoundation

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Stable identifier for this physical display (survives reboots and reconnects).
    var displayUUID: String {
        guard let id = displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else {
            return "unknown-\(localizedName)"
        }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

/// A borderless, click-through window that sits at desktop level on one display:
/// above the system wallpaper, below desktop icons, on every Space.
final class WallpaperWindow: NSWindow {
    let displayUUID: String
    let playerLayer = AVPlayerLayer()
    var onOcclusionChange: (() -> Void)?

    init(screen: NSScreen) {
        displayUUID = screen.displayUUID
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false
        animationBehavior = .none

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer!.backgroundColor = NSColor.black.cgColor
        view.layer!.isOpaque = true
        playerLayer.frame = view.bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.isOpaque = true
        view.layer!.addSublayer(playerLayer)
        contentView = view

        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusionChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: self)
        orderFrontRegardless()
    }

    /// True when any part of this window can be seen (not covered by full-screen
    /// apps or maximised windows, and its display is awake).
    var isShowing: Bool { occlusionState.contains(.visible) }

    func move(to screen: NSScreen) {
        setFrame(screen.frame, display: true)
    }

    func tearDown() {
        NotificationCenter.default.removeObserver(self)
        playerLayer.player = nil
        orderOut(nil)
        close()
    }

    @objc private func occlusionChanged() { onOcclusionChange?() }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
