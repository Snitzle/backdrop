// WallSpike — Phase 0 spike for a native live wallpaper.
//
// Question it answers: when one video is shown on N displays, what does each
// playback strategy cost?
//
//   perscreen  one AVQueuePlayer + AVPlayerLayer per display (the common approach in commercial live wallpaper apps)
//   shared     one AVQueuePlayer driving N AVPlayerLayers
//   fanout     one AVAssetReader decode → IOSurface frames → CALayer.contents on N layers
//   none       no video, no windows (baseline for WindowServer / GPU)
//
// It runs for --warmup + --duration seconds, then prints one RESULT line with
// CPU %, memory footprint and frame stats measured over the --duration window.

import AppKit
import AVFoundation
import CoreVideo
import Darwin
import QuartzCore

// MARK: - Options

struct Options {
    var mode = "fanout"
    var screens = "all"
    var duration: Double = 25
    var warmup: Double = 5
    var file = ""
    var format = "420f"
    var level = "desktop"
}

func parseOptions() -> Options {
    var o = Options()
    var it = CommandLine.arguments.dropFirst().makeIterator()
    func value(_ flag: String) -> String {
        guard let v = it.next() else { fail("\(flag) needs a value") }
        return v
    }
    while let a = it.next() {
        switch a {
        case "--mode": o.mode = value(a)
        case "--screens": o.screens = value(a)
        case "--duration": o.duration = Double(value(a)) ?? o.duration
        case "--warmup": o.warmup = Double(value(a)) ?? o.warmup
        case "--file": o.file = value(a)
        case "--format": o.format = value(a)
        case "--level": o.level = value(a)
        case "-h", "--help":
            print("""
            usage: WallSpike --file video.mp4 [--mode perscreen|shared|fanout|none]
                             [--screens all|N] [--warmup s] [--duration s]
                             [--format 420f|420v|bgra] [--level desktop|normal]
            """)
            exit(0)
        default: fail("unknown argument \(a)")
        }
    }
    guard ["perscreen", "shared", "fanout", "none"].contains(o.mode) else { fail("bad --mode \(o.mode)") }
    if o.mode != "none", o.file.isEmpty { fail("--file is required") }
    return o
}

func fail(_ msg: String) -> Never {
    fputs("WallSpike: \(msg)\n", stderr)
    exit(2)
}

func log(_ msg: String) { fputs("[spike] \(msg)\n", stderr) }

/// Runs an async loader synchronously at startup (spike-only convenience).
final class ResultBox<T>: @unchecked Sendable { var r: Result<T, Error>? }

func loadSync<T>(_ op: @escaping @Sendable () async throws -> T) -> T {
    let box = ResultBox<T>()
    let sem = DispatchSemaphore(value: 0)
    Task.detached {
        do { box.r = .success(try await op()) } catch { box.r = .failure(error) }
        sem.signal()
    }
    sem.wait()
    switch box.r! {
    case .success(let v): return v
    case .failure(let e): fail("load failed: \(e)")
    }
}

// MARK: - Process metrics

func cpuSeconds() -> Double {
    var r = rusage()
    getrusage(RUSAGE_SELF, &r)
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return s(r.ru_utime) + s(r.ru_stime)
}

func footprintBytes() -> (current: UInt64, peak: UInt64) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return (0, 0) }
    return (info.phys_footprint, UInt64(max(0, info.ledger_phys_footprint_peak)))
}

func threadCount() -> Int {
    var list: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return 0 }
    for i in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[i]) }
    vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)),
                  vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
    return Int(count)
}

// MARK: - Desktop windows

func makeWallpaperWindow(for screen: NSScreen, level: String) -> NSWindow {
    let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.setFrame(screen.frame, display: false)
    w.level = level == "desktop"
        ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        : .normal
    w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    w.ignoresMouseEvents = true
    w.isOpaque = true
    w.hasShadow = false
    w.backgroundColor = .black
    w.isReleasedWhenClosed = false

    let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
    v.wantsLayer = true
    v.layer!.backgroundColor = NSColor.black.cgColor
    v.layer!.isOpaque = true
    w.contentView = v
    w.orderFrontRegardless()
    return w
}

// MARK: - AVPlayer strategies

final class LoopingPlayer {
    let player = AVQueuePlayer()
    private let looper: AVPlayerLooper

    init(url: URL) {
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        player.allowsExternalPlayback = false
        player.play()
    }

    func attach(to view: NSView) {
        let pl = AVPlayerLayer(player: player)
        pl.frame = view.bounds
        pl.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        pl.videoGravity = .resizeAspectFill
        pl.isOpaque = true
        view.layer!.addSublayer(pl)
    }
}

// MARK: - Fan-out strategy: decode once, share the IOSurface

final class FrameSource: @unchecked Sendable {
    struct Frame { let pts: Double; let buffer: CVPixelBuffer }

    let fps: Double
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private let loopDuration: Double
    private let pixelFormat: OSType
    private let queue = DispatchQueue(label: "spike.decode", qos: .userInitiated)
    private let space: DispatchSemaphore
    private let lock = NSLock()
    private var ring: [Frame] = []
    private var running = true
    private var loopIndex = 0
    private(set) var decodedCount = 0

    init(url: URL, format: String, capacity: Int = 4) {
        asset = AVURLAsset(url: url)
        let a = asset
        let (track, duration, rate) = loadSync { () -> (AVAssetTrack, CMTime, Float) in
            guard let t = try await a.loadTracks(withMediaType: .video).first else {
                throw NSError(domain: "spike", code: 1, userInfo: [NSLocalizedDescriptionKey: "no video track"])
            }
            let (range, rate) = try await t.load(.timeRange, .nominalFrameRate)
            return (t, range.duration, rate)
        }
        self.track = track
        loopDuration = duration.seconds
        fps = Double(rate > 0 ? rate : 30)
        switch format {
        case "420v": pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case "bgra": pixelFormat = kCVPixelFormatType_32BGRA
        default: pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }
        space = DispatchSemaphore(value: capacity)
        log(String(format: "source: %.2fs loop @ %.0f fps, format %@", loopDuration, fps, format))
    }

    func start() { queue.async { self.produce() } }

    func stop() {
        running = false
        space.signal()
    }

    private func makeReader() -> (AVAssetReader, AVAssetReaderTrackOutput) {
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { fail("AVAssetReader: \(error)") }
        let settings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        out.alwaysCopiesSampleData = false
        reader.add(out)
        reader.startReading()
        return (reader, out)
    }

    private func produce() {
        var (reader, out) = makeReader()
        while running {
            space.wait()
            guard running else { break }
            guard let sample = out.copyNextSampleBuffer() else {
                if reader.status == .failed { log("reader failed: \(String(describing: reader.error))") }
                reader.cancelReading()
                loopIndex += 1
                (reader, out) = makeReader()
                space.signal()
                continue
            }
            guard let pb = CMSampleBufferGetImageBuffer(sample) else { space.signal(); continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds + Double(loopIndex) * loopDuration
            lock.lock()
            ring.append(Frame(pts: pts, buffer: pb))
            decodedCount += 1
            lock.unlock()
        }
        reader.cancelReading()
    }

    var firstPTS: Double? {
        lock.lock(); defer { lock.unlock() }
        return ring.first?.pts
    }

    /// Removes every frame due by `t` and returns the newest one plus how many were skipped.
    func take(dueBy t: Double) -> (frame: Frame?, skipped: Int) {
        lock.lock()
        var latest: Frame?
        var n = 0
        while let f = ring.first, f.pts <= t {
            latest = f
            ring.removeFirst()
            n += 1
        }
        lock.unlock()
        for _ in 0..<n { space.signal() }
        return (latest, max(0, n - 1))
    }
}

// MARK: - App

final class Spike: NSObject, NSApplicationDelegate {
    let opts: Options
    var windows: [NSWindow] = []
    var players: [LoopingPlayer] = []
    var source: FrameSource?
    var contentLayers: [CALayer] = []
    var link: CADisplayLink?
    var clockStart: CFTimeInterval?
    var held: [CVPixelBuffer] = []
    var presented = 0
    var skipped = 0

    // measurement window
    var cpu0 = 0.0, wall0 = 0.0, presented0 = 0, decoded0 = 0, skipped0 = 0
    var maxFootprint: UInt64 = 0
    var maxThreads = 0
    var measuring = false

    init(opts: Options) { self.opts = opts }

    func applicationDidFinishLaunching(_ note: Notification) {
        let all = NSScreen.screens
        let n = opts.screens == "all" ? all.count : min(all.count, max(1, Int(opts.screens) ?? 1))
        let screens = Array(all.prefix(opts.mode == "none" ? 0 : n))
        for s in screens {
            log("screen \(s.localizedName) \(Int(s.frame.width))x\(Int(s.frame.height)) @\(s.backingScaleFactor)x")
            windows.append(makeWallpaperWindow(for: s, level: opts.level))
        }
        let url = URL(fileURLWithPath: opts.file)

        switch opts.mode {
        case "perscreen":
            for w in windows {
                let p = LoopingPlayer(url: url)
                p.attach(to: w.contentView!)
                players.append(p)
            }
        case "shared":
            let p = LoopingPlayer(url: url)
            for w in windows { p.attach(to: w.contentView!) }
            players.append(p)
        case "fanout":
            let src = FrameSource(url: url, format: opts.format)
            for w in windows {
                let root = w.contentView!.layer!
                let l = CALayer()
                l.frame = root.bounds
                l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
                l.contentsGravity = .resizeAspectFill
                l.masksToBounds = true
                l.isOpaque = true
                root.addSublayer(l)
                contentLayers.append(l)
            }
            src.start()
            source = src
            let dl = (NSScreen.main ?? screens[0]).displayLink(target: self, selector: #selector(tick(_:)))
            let f = Float(src.fps)
            dl.preferredFrameRateRange = CAFrameRateRange(minimum: min(f, 24), maximum: 60, preferred: f)
            dl.add(to: .main, forMode: .common)
            link = dl
        default:
            break
        }

        Timer.scheduledTimer(withTimeInterval: opts.warmup, repeats: false) { [weak self] _ in self?.beginMeasuring() }
        Timer.scheduledTimer(withTimeInterval: opts.warmup + opts.duration, repeats: false) { [weak self] _ in self?.finish() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.poll() }
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let source else { return }
        if clockStart == nil {
            guard let first = source.firstPTS else { return }
            clockStart = link.timestamp - first
        }
        let t = link.timestamp - clockStart!
        let (frame, skip) = source.take(dueBy: t)
        skipped += skip
        guard let frame, let surface = CVPixelBufferGetIOSurface(frame.buffer)?.takeUnretainedValue() else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in contentLayers { l.contents = surface }
        CATransaction.commit()
        // Keep the on-screen frame and the previous one alive so the pool can't recycle them mid-composite.
        held.append(frame.buffer)
        if held.count > 2 { held.removeFirst() }
        presented += 1
    }

    func beginMeasuring() {
        cpu0 = cpuSeconds()
        wall0 = CACurrentMediaTime()
        presented0 = presented
        decoded0 = source?.decodedCount ?? 0
        skipped0 = skipped
        measuring = true
        log("measuring for \(opts.duration)s")
    }

    func poll() {
        guard measuring else { return }
        maxFootprint = max(maxFootprint, footprintBytes().current)
        maxThreads = max(maxThreads, threadCount())
    }

    func finish() {
        poll()
        let wall = CACurrentMediaTime() - wall0
        let cpu = cpuSeconds() - cpu0
        let fp = footprintBytes()
        let mb = { (b: UInt64) in String(format: "%.1f", Double(b) / 1_048_576) }
        var fields = [
            "mode=\(opts.mode)\(opts.mode == "fanout" ? "-\(opts.format)" : "")",
            "screens=\(windows.count)",
            String(format: "cpu_pct=%.2f", cpu / wall * 100),
            "footprint_mb=\(mb(fp.current))",
            "footprint_max_mb=\(mb(maxFootprint))",
            "footprint_peak_mb=\(mb(fp.peak))",
            "threads_max=\(maxThreads)",
        ]
        if let source {
            fields.append(String(format: "decoded_fps=%.1f", Double(source.decodedCount - decoded0) / wall))
            fields.append(String(format: "presented_fps=%.1f", Double(presented - presented0) / wall))
            fields.append("skipped=\(skipped - skipped0)")
        }
        if !players.isEmpty {
            let drops = players.compactMap { $0.player.currentItem?.accessLog()?.events.last?.numberOfDroppedVideoFrames }
            fields.append("dropped=\(drops.reduce(0, +))")
        }
        print("RESULT " + fields.joined(separator: " "))
        fflush(stdout)
        source?.stop()
        exit(0)
    }
}

let opts = parseOptions()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let spike = Spike(opts: opts)
app.delegate = spike
app.run()
