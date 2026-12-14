import AppKit
import Metal

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

private final class SurfacePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, canvas: Canvas, desktop: Bool = false) {
        super.init(contentRect: screen.frame,
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = desktop
        backgroundColor = desktop ? NSColor(srgbRed: 0.40, green: 0.56, blue: 0.67, alpha: 1) : .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications]
        self.level = NSWindow.Level(rawValue: desktop ? Int(CGWindowLevelForKey(.desktopIconWindow)) - 1 :
                                       Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
        contentView = canvas
        setFrame(screen.frame, display: true)
    }

    // A borderless panel can occupy the menu bar strip as well as the usable desktop.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class Protection {
    let screen: NSScreen
    let screenFrame: CGRect
    let scale: CGFloat
    private let overlay: Canvas
    private let panel: SurfacePanel
    private let desktop: Canvas
    private let wallpaperPanel: SurfacePanel
    var systemWallpaper = false { didSet { if !ended { draw() } } }
    private var capture: WindowCapture?
    var windowCount: Int { capture?.windowCount ?? 0 }
    var isCapturing: Bool { capture?.isCapturing == true }
    private var emptyDesktop = true
    private var frame: CVMetalTexture?
    private var timer: Timer?
    private var dock = SIMD4<Float>.zero
    private var top: Float = 0
    private let start = ProcessInfo.processInfo.systemUptime
    private var nextGeometry = 0.0
    private var retryAt = 0.0
    private var filterRefreshAt = 0.0
    private var lastPointerUse = -Double.infinity
    private var mouseMonitor: Any?
    private var ended = false
    var onStatus: ((String) -> Void)?
    var onNeedsAccess: (() -> Void)?
    private(set) var status = "" {
        didSet { if oldValue != status { onStatus?(status) } }
    }

    init(screen: NSScreen, painter: Painter, systemWallpaper: Bool) {
        self.screen = screen
        screenFrame = screen.frame
        scale = screen.backingScaleFactor
        self.systemWallpaper = systemWallpaper
        overlay = Canvas(size: screenFrame.size, scale: scale, painter: painter, opaque: false)
        desktop = Canvas(size: screenFrame.size, scale: scale, painter: painter, opaque: true)
        wallpaperPanel = SurfacePanel(screen: screen, canvas: desktop, desktop: true)
        panel = SurfacePanel(screen: screen, canvas: overlay)
    }

    func begin() {
        if !systemWallpaper { wallpaperPanel.orderFrontRegardless() }
        panel.orderFrontRegardless()
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged,
            .rightMouseDragged, .otherMouseDragged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .scrollWheel]) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerActivity() }
        }
        tick()
        let clock = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        clock.tolerance = 0.08
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    private func pointerActivity() {
        guard !ended, screenFrame.contains(NSEvent.mouseLocation) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let wasDrifting = now - lastPointerUse > 20
        lastPointerUse = now
        if wasDrifting && frame != nil { draw() }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let ids = CaptureScope.candidates(on: screen.displayID)
        emptyDesktop = ids.isEmpty
        if now >= nextGeometry {
            updateBars()
            nextGeometry = now + 1
        }
        if emptyDesktop {
            capture?.stop()
            capture = nil
            frame = nil
            retryAt = 0
            status = "动态背景保护中 · 无副屏窗口采集"
            draw()
            return
        }
        if capture == nil && now >= retryAt {
            retryAt = now + 5
            startCaptureIfAllowed(ids: ids)
        } else if let capture {
            // Window moves and minimization need no application lifecycle notification.
            let force = now >= filterRefreshAt
            if force { filterRefreshAt = now + 30 }
            capture.refresh(ids: ids, force: force)
        }
        draw()
    }

    func refreshApps() {
        filterRefreshAt = 0
    }

    private func startCaptureIfAllowed(ids: Set<CGWindowID>) {
        guard CGPreflightScreenCaptureAccess() else {
            status = "背景保护中 · 窗口位移需要录屏权限"
            onNeedsAccess?()
            return
        }
        let session = WindowCapture(displayID: screen.displayID, size: overlay.surface.drawableSize)
        session.onFrame = { [weak self] pixels in self?.receive(pixels) }
        session.onEmpty = { [weak self] in self?.status = "动态背景保护中 · 无副屏窗口采集" }
        session.onError = { [weak self] error in
            guard let self else { return }
            capture?.stop()
            capture = nil
            retryAt = ProcessInfo.processInfo.systemUptime + 10
            receive(nil)
            status = "背景保护中 · 窗口采集将重试（\(error.localizedDescription)）"
        }
        capture = session
        status = "背景保护中 · 正在连接窗口"
        session.refresh(ids: ids)
    }

    private func receive(_ pixels: CVPixelBuffer?) {
        guard !ended else { return }
        if let pixels, CVPixelBufferGetWidth(pixels) == Int(overlay.surface.drawableSize.width),
           CVPixelBufferGetHeight(pixels) == Int(overlay.surface.drawableSize.height),
           let next = overlay.painter.wrap(pixels) {
            frame = next
            if draw() {
                status = "背景与窗口保护中"
            }
        } else {
            frame = nil
            updateBars()
            draw()
            status = "背景保护中 · 等待窗口画面"
        }
    }

    @discardableResult
    private func draw() -> Bool {
        let size = overlay.surface.drawableSize
        let now = ProcessInfo.processInfo.systemUptime
        let time = now - start
        if NSEvent.pressedMouseButtons != 0 && screenFrame.contains(NSEvent.mouseLocation) { lastPointerUse = now }
        let mode: UInt32 = frame != nil ? 2 : (emptyDesktop ? 0 : 1)
        var scene = Scene(size: SIMD2(Float(size.width), Float(size.height)),
            shift: Scene.offset(at: time, idleFor: now - lastPointerUse),
            time: Float(time), mode: mode, dock: dock, top: top, systemWallpaper: systemWallpaper ? 1 : 0)
        if !systemWallpaper && mode == 1 {
            if !wallpaperPanel.isVisible { wallpaperPanel.orderFrontRegardless() }
            scene.mode = 0
            desktop.draw(scene)
            scene.mode = mode
        } else if wallpaperPanel.isVisible { wallpaperPanel.orderOut(nil) }
        return overlay.draw(scene, frame: frame)
    }

    private func updateBars() {
        let visible = screen.visibleFrame
        top = Float(max(0, screenFrame.maxY - visible.maxY) * scale)
        dock = .zero
        // The Dock can migrate to this screen or auto-hide without a display reconfiguration.
        let bounds = CGDisplayBounds(screen.displayID)
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for window in windows where window[kCGWindowOwnerName as String] as? String == "Dock" {
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  layer == Int(CGWindowLevelForKey(.dockWindow)),
                  let value = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: value),
                  rect.width > 6, rect.height > 6 else { continue }
            let area = bounds.intersection(rect)
            guard !area.isNull, area.width * area.height < bounds.width * bounds.height / 3 else { continue }
            dock = SIMD4(Float((area.minX - bounds.minX) * scale), Float((area.minY - bounds.minY) * scale),
                         Float((area.maxX - bounds.minX) * scale), Float((area.maxY - bounds.minY) * scale))
            break
        }
    }

    func stop() {
        ended = true
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        timer?.invalidate()
        capture?.stop()
        capture = nil
        panel.orderOut(nil)
        wallpaperPanel.orderOut(nil)
        frame = nil
    }
}
