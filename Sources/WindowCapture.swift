import AppKit
import ScreenCaptureKit

enum CaptureScope {
    static func intersects(_ window: CGRect, display: CGRect) -> Bool {
        !window.intersection(display).isEmpty
    }

    static func includes(owner: String) -> Bool {
        let id = owner.lowercased()
        let chrome = ["com.apple.dock", "com.apple.controlcenter", "com.apple.systemuiserver",
                      "com.apple.windowmanager", "com.apple.windowserver"]
        return !chrome.contains(id) && !id.hasPrefix("com.apple.wallpaper")
    }
    // Window metadata suffices to detect an empty desktop before asking for capture access.
    static func candidates(on displayID: CGDirectDisplayID) -> Set<CGWindowID> {
        let bounds = CGDisplayBounds(displayID)
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return Set(info.compactMap { entry -> CGWindowID? in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let layer = entry[kCGWindowLayer as String] as? Int, layer >= 0,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let value = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: value),
                  intersects(rect, display: bounds),
                  let app = NSRunningApplication(processIdentifier: pid),
                  let bundle = app.bundleIdentifier, includes(owner: bundle) else { return nil }
            return entry[kCGWindowNumber as String] as? CGWindowID
        })
    }
}

// One capture session for one display. Only explicit window IDs go into the stream filter.
@MainActor
final class WindowCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    let displayID: CGDirectDisplayID
    let size: CGSize
    var onFrame: ((CVPixelBuffer?) -> Void)?
    var onEmpty: (() -> Void)?
    var onError: ((Error) -> Void)?
    private var stream: SCStream?
    private var requested: Set<CGWindowID>?
    private var included = Set<CGWindowID>()
    private var revision = 0
    private var worker: Task<Void, Never>?
    private var stopped = false
    private let clear = CGColor(gray: 0, alpha: 0)
    var windowCount: Int { included.count }
    var isCapturing: Bool { stream != nil }

    init(displayID: CGDirectDisplayID, size: CGSize) {
        self.displayID = displayID
        self.size = size
    }

    func refresh(ids: Set<CGWindowID>, force: Bool = false) {
        guard !stopped else { return }
        guard force || ids != requested else { return }
        requested = ids
        revision += 1
        if worker == nil { worker = Task { await applyChanges() } }
    }

    private func applyChanges() async {
        defer { worker = nil }
        while !stopped {
            let generation = revision
            do {
                try await configure(ids: requested ?? [], generation: generation)
            } catch {
                if !stopped && revision == generation { onError?(error); return }
            }
            if revision == generation { return }
        }
    }

    private func configure(ids: Set<CGWindowID>, generation: Int) async throws {
        guard !ids.isEmpty else { await idleDesktop(); return }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard !stopped, revision == generation else { return }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw GraphicsError(message: "系统暂时无法读取副屏")
        }
        let windows = content.windows.filter { window in
            guard ids.contains(window.windowID), window.isOnScreen, window.windowLayer >= 0,
                  CaptureScope.intersects(window.frame, display: display.frame),
                  let app = window.owningApplication, app.processID != getpid() else { return false }
            return CaptureScope.includes(owner: app.bundleIdentifier)
        }
        let next = Set(windows.map(\.windowID))
        guard !next.isEmpty else { await idleDesktop(); return }
        if stream != nil && next == included { return }
        let filter = SCContentFilter(display: display, including: windows)
        filter.includeMenuBar = false
        if let stream {
            try await stream.updateContentFilter(filter)
        } else {
            let config = SCStreamConfiguration()
            config.width = Int(size.width)
            config.height = Int(size.height)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.colorSpaceName = CGColorSpace.sRGB
            config.backgroundColor = clear
            config.shouldBeOpaque = false
            config.showsCursor = false
            config.capturesAudio = false
            config.includeChildWindows = false
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.queueDepth = 3
            config.streamName = "副屏保护 · DELL U2720Q"
            let created = SCStream(filter: filter, configuration: config, delegate: self)
            try created.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
            stream = created
            try await created.startCapture()
            if stopped { try? await created.stopCapture(); return }
        }
        included = next
    }

    private func idleDesktop() async {
        let previous = stream
        stream = nil
        included.removeAll()
        if previous != nil { onFrame?(nil) }
        onEmpty?()
        if let previous { try? await previous.stopCapture() }
    }

    func stop() {
        stopped = true
        onFrame = nil
        onEmpty = nil
        onError = nil
        if let stream {
            self.stream = nil
            Task { try? await stream.stopCapture() }
        }
    }

    nonisolated func stream(_ sender: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        MainActor.assumeIsolated {
            guard !stopped, stream === sender, type == .screen,
                  let attachment = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]])?.first,
                  let raw = attachment[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
            switch status {
            case .complete, .started:
                if let pixels = sample.imageBuffer { onFrame?(pixels) }
            case .blank, .suspended, .stopped:
                onFrame?(nil)
            default: break // Keep the last frame during idle; the separate animation clock continues.
            }
        }
    }

    nonisolated func stream(_ sender: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            if !stopped && stream === sender { onError?(error) }
        }
    }
}
