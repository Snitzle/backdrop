import AppKit
import ServiceManagement
import UniformTypeIdentifiers

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var config = Config.load()
    private let pool = PlayerPool()
    private let power = PowerPolicy()
    private let coverage = CoverageMonitor()
    private var windows: [String: WallpaperWindow] = [:]
    private var screenOrder: [String] = []
    private var statusItem: NSStatusItem!
    private var pendingRebuild: DispatchWorkItem?
    private var lastStatus = ""

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyPowerSettings()
        power.onChange = { [weak self] in self?.refreshPlayback() }
        coverage.onChange = { [weak self] in self?.refreshPlayback() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        rebuildDisplays()
        LockScreen.restoreAfterLaunch()

        if config.defaultVideo == nil, config.displays.values.allSatisfy({ $0.video == nil }) {
            DispatchQueue.main.async { self.chooseVideo(forDisplay: nil) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        for w in windows.values { w.tearDown() }
    }

    // MARK: Displays

    @objc private func screensChanged() {
        // Display changes arrive in bursts (resolution, arrangement, connect); settle first.
        pendingRebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuildDisplays() }
        pendingRebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func rebuildDisplays() {
        var seen: [String] = []
        var configChanged = false
        for screen in NSScreen.screens {
            let id = screen.displayUUID
            seen.append(id)
            if let existing = windows[id] {
                existing.move(to: screen)
            } else {
                let window = WallpaperWindow(screen: screen)
                window.onOcclusionChange = { [weak self, weak window] in
                    if let window, ProcessInfo.processInfo.environment["UNDERPLAY_DEBUG"] != nil {
                        let name = self?.config.displays[window.displayUUID]?.name ?? window.displayUUID
                        fputs("[underplay] \(Date().timeIntervalSince1970) occlusion \(name): visible=\(window.isShowing)\n", stderr)
                    }
                    self?.refreshPlayback()
                }
                windows[id] = window
            }
            if config.displays[id]?.name != screen.localizedName {
                config.displays[id, default: Config.DisplayConfig()].name = screen.localizedName
                configChanged = true
            }
        }
        for id in Array(windows.keys) where !seen.contains(id) {
            windows.removeValue(forKey: id)?.tearDown()
        }
        screenOrder = seen
        if configChanged { config.save() }
        Log.app.info("Displays: \(seen.count)")
        applyAssignments()
    }

    private func applyAssignments() {
        pool.assign(screenOrder.compactMap { id in
            windows[id].map { (window: $0, video: config.video(forDisplay: id)) }
        })
        refreshPlayback()
    }

    // MARK: Playback state

    private func applyPowerSettings() {
        power.manuallyPaused = config.manuallyPaused
        power.pauseOnBattery = config.pauseOnBattery
        power.pauseInLowPowerMode = config.pauseInLowPowerMode
    }

    private func refreshPlayback() {
        let reason = power.pauseReason
        updateCoverage(watching: reason == nil && config.pauseWhenCovered)
        let (playing, total) = pool.updatePlayback(allowed: reason == nil)
        let status: String
        if total == 0 {
            status = "No video chosen"
        } else if let reason {
            status = reason == .manual ? "Paused" : "Paused: \(reason.rawValue)"
        } else if playing == 0 {
            status = "Paused: not visible"
        } else {
            let shown = windows.values.filter { $0.isShowing && $0.playerLayer.player != nil }.count
            status = "Playing on \(shown) of \(windows.count) display\(windows.count == 1 ? "" : "s")"
        }
        let symbol = playing > 0 ? "play.rectangle.fill" : "pause.rectangle"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: status)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = "Underplay: \(status)"
        if status != lastStatus {
            lastStatus = status
            Log.app.info("\(status, privacy: .public)")
            fputs("[underplay] \(status)\n", stderr)
        }
    }

    private func updateCoverage(watching: Bool) {
        let ids = watching ? windows.values.compactMap(\.displayID) : []
        coverage.watch(Dictionary(ids.map { ($0, CGDisplayBounds($0)) }, uniquingKeysWith: { first, _ in first }))
        for window in windows.values {
            window.isCovered = window.displayID.map(coverage.covered.contains) ?? false
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: lastStatus, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        menu.addItem(item(config.manuallyPaused ? "Resume" : "Pause", #selector(togglePause), key: "p"))
        menu.addItem(item("Choose Video for All Displays…", #selector(chooseForAll), key: "o"))

        let displaysMenu = NSMenu()
        for id in screenOrder {
            let name = config.displays[id]?.name ?? "Display"
            let file = config.video(forDisplay: id)?.lastPathComponent ?? "none"
            let isOverride = config.displays[id]?.video != nil
            let entry = NSMenuItem(title: "\(name): \(file)\(isOverride ? "" : " (default)")", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let choose = item("Choose Video…", #selector(chooseForDisplay(_:)))
            choose.representedObject = id
            sub.addItem(choose)
            let reset = item("Use Default Video", #selector(resetDisplay(_:)))
            reset.representedObject = id
            reset.isEnabled = isOverride
            sub.addItem(reset)
            entry.submenu = sub
            displaysMenu.addItem(entry)
        }
        let displaysItem = NSMenuItem(title: "Displays", action: nil, keyEquivalent: "")
        displaysItem.submenu = displaysMenu
        menu.addItem(displaysItem)
        menu.addItem(.separator())

        let covered = item("Pause When Covered by Windows", #selector(toggleCovered))
        covered.state = config.pauseWhenCovered ? .on : .off
        menu.addItem(covered)
        let battery = item("Pause on Battery", #selector(toggleBattery))
        battery.state = config.pauseOnBattery ? .on : .off
        menu.addItem(battery)
        let lowPower = item("Pause in Low Power Mode", #selector(toggleLowPower))
        lowPower.state = config.pauseInLowPowerMode ? .on : .off
        menu.addItem(lowPower)
        let login = item("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())

        menu.addItem(item("Show Config File", #selector(showConfig)))
        menu.addItem(item("Reload Config", #selector(reloadConfig)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Underplay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func togglePause() {
        config.manuallyPaused.toggle()
        saveAndApply()
    }

    @objc private func toggleCovered() {
        config.pauseWhenCovered.toggle()
        saveAndApply()
    }

    @objc private func toggleBattery() {
        config.pauseOnBattery.toggle()
        saveAndApply()
    }

    @objc private func toggleLowPower() {
        config.pauseInLowPowerMode.toggle()
        saveAndApply()
    }

    @objc private func chooseForAll() { chooseVideo(forDisplay: nil) }

    @objc private func chooseForDisplay(_ sender: NSMenuItem) {
        chooseVideo(forDisplay: sender.representedObject as? String)
    }

    @objc private func resetDisplay(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        config.displays[id]?.video = nil
        config.save()
        applyAssignments()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert(error: error)
            alert.informativeText = "Open at Login only works when Underplay runs from its .app bundle. \(error.localizedDescription)"
            alert.runModal()
        }
    }

    @objc private func showConfig() {
        if !FileManager.default.fileExists(atPath: Config.fileURL.path) { config.save() }
        NSWorkspace.shared.activateFileViewerSelecting([Config.fileURL])
    }

    @objc private func reloadConfig() {
        config = Config.load()
        applyPowerSettings()
        applyAssignments()
    }

    private func saveAndApply() {
        config.save()
        applyPowerSettings()
        refreshPlayback()
    }

    private func chooseVideo(forDisplay id: String?) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let id {
            panel.message = "Choose a video for \(config.displays[id]?.name ?? "this display")"
        } else {
            panel.message = "Choose a video for all displays"
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let id {
            config.displays[id, default: Config.DisplayConfig()].video = url.path
        } else {
            config.chooseForAll(url)
        }
        config.save()
        applyAssignments()
    }
}
