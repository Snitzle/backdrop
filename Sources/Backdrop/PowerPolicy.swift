import AppKit
import IOKit.ps

/// Decides whether video may play at all, based on system state.
/// Per-display visibility is handled separately by PlayerPool.
final class PowerPolicy {
    enum PauseReason: String {
        case manual = "Paused"
        case displaysAsleep = "Displays asleep"
        case screenLocked = "Screen locked"
        case userSwitched = "Another user is active"
        case thermal = "Mac is running hot"
        case lowPowerMode = "Low Power Mode"
        case onBattery = "On battery"
    }

    var manuallyPaused = false
    var pauseOnBattery = false
    var pauseInLowPowerMode = true
    var onChange: (() -> Void)?

    private var displaysAsleep = false
    private var screenLocked = false
    private var sessionInactive = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        let ws = NSWorkspace.shared.notificationCenter
        observe(ws, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true }
        observe(ws, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false }
        observe(ws, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        observe(ws, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }

        let dnc = DistributedNotificationCenter.default()
        observe(dnc, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        observe(dnc, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }

        let nc = NotificationCenter.default
        observe(nc, ProcessInfo.thermalStateDidChangeNotification) { _ in }
        observe(nc, Notification.Name.NSProcessInfoPowerStateDidChange) { _ in }

        // Power source changes (AC <-> battery).
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let policy = Unmanaged<PowerPolicy>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { policy.onChange?() }
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    deinit {
        for (center, token) in observers { center.removeObserver(token) }
    }

    /// Nil when video may play; otherwise the first reason it may not.
    var pauseReason: PauseReason? {
        if manuallyPaused { return .manual }
        if displaysAsleep { return .displaysAsleep }
        if screenLocked { return .screenLocked }
        if sessionInactive { return .userSwitched }
        let info = ProcessInfo.processInfo
        if info.thermalState == .serious || info.thermalState == .critical { return .thermal }
        if pauseInLowPowerMode, info.isLowPowerModeEnabled { return .lowPowerMode }
        if pauseOnBattery, Self.isOnBattery { return .onBattery }
        return nil
    }

    static var isOnBattery: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return false }
        return (type as String) == "Battery Power"
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ update: @escaping (PowerPolicy) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            guard let self else { return }
            update(self)
            Log.app.info("System event: \(note.name.rawValue, privacy: .public)")
            self.onChange?()
        }
        observers.append((center, token))
    }
}
