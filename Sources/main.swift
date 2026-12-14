import AppKit
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = "DELL U2720Q"
    private var item: NSStatusItem!
    private var stateItem: NSMenuItem!
    private var pauseItem: NSMenuItem!
    private var permissionItem: NSMenuItem!
    private var statusWindow: StatusWindow?
    private var tideItem: NSMenuItem!
    private var systemItem: NSMenuItem!
    private var systemWallpaper: Bool { UserDefaults.standard.bool(forKey: "systemWallpaper") }
    private var painter: Painter?
    private var protection: Protection?
    private var paused = false
    private var sleeping = false
    private let log = Logger(subsystem: "local.second-monitor.DisplayDrift", category: "protection")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let applicationMenu = NSMenu()
        applicationMenu.addItem(withTitle: "显示保护状态", action: #selector(showStatus), keyEquivalent: "").target = self
        applicationMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: "退出副屏保护", action: #selector(quit), keyEquivalent: "q").target = self
        mainMenu.addItem(NSMenuItem())
        mainMenu.items[0].submenu = applicationMenu
        NSApp.mainMenu = mainMenu
        let menu = NSMenu()
        let target = menu.addItem(withTitle: model, action: nil, keyEquivalent: "")
        target.isEnabled = false
        stateItem = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let backgrounds = NSMenu()
        tideItem = backgrounds.addItem(withTitle: "潮汐", action: #selector(selectWallpaper(_:)), keyEquivalent: "")
        systemItem = backgrounds.addItem(withTitle: "跟随 macOS 墙纸", action: #selector(selectWallpaper(_:)), keyEquivalent: "")
        for entry in backgrounds.items { entry.target = self }
        updateWallpaperMenu()
        menu.addItem(withTitle: "动态墙纸", action: nil, keyEquivalent: "").submenu = backgrounds
        permissionItem = menu.addItem(withTitle: "允许读取窗口画面…", action: #selector(authorize), keyEquivalent: "")
        pauseItem = menu.addItem(withTitle: "暂停保护", action: #selector(togglePause), keyEquivalent: "")
        menu.addItem(withTitle: "退出副屏保护", action: #selector(quit), keyEquivalent: "q")
        for entry in menu.items where entry.action != nil { entry.target = self }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "副屏保护")
        item.menu = menu
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reconcile), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            workspace.addObserver(self, selector: #selector(refreshApps), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(sleep), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(wake), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(report),
            name: .init("local.second-monitor.DisplayDrift.query"), object: nil)
        reconcile()
        if NSApp.isActive { showStatus() }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "显示保护状态", action: #selector(showStatus), keyEquivalent: "").target = self
        menu.addItem(withTitle: paused ? "恢复保护" : "暂停保护", action: #selector(togglePause), keyEquivalent: "").target = self
        return menu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showStatus()
        return false
    }

    @objc private func showStatus() {
        if statusWindow == nil {
            statusWindow = StatusWindow(display: model, target: self, pauseAction: #selector(togglePause),
                                        permissionAction: #selector(authorize))
        }
        statusWindow?.update(message: stateItem.title, paused: paused, hasPermission: permissionItem.isHidden)
        if statusWindow?.isMiniaturized == true { statusWindow?.deminiaturize(nil) }
        statusWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc private func report(_ notification: Notification) {
        guard let query = notification.object as? String else { return }
        let info: [String: Any] = ["state": stateItem.title, "target": model,
            "permission": CGPreflightScreenCaptureAccess(), "displayID": protection?.screen.displayID ?? 0,
            "windowCount": protection?.windowCount ?? 0, "capturing": protection?.isCapturing ?? false,
            "wallpaper": systemWallpaper ? "macOS" : "潮汐"]
        DistributedNotificationCenter.default().postNotificationName(.init("local.second-monitor.DisplayDrift.reply"),
            object: query, userInfo: info, deliverImmediately: true)
    }

    private func setStatus(_ message: String) {
        if stateItem.title != message { log.info("\(message, privacy: .public)") }
        stateItem.title = message
        item.button?.toolTip = "\(model) · \(message)"
        permissionItem.isHidden = CGPreflightScreenCaptureAccess()
        statusWindow?.update(message: message, paused: paused, hasPermission: permissionItem.isHidden)
    }

    @objc private func reconcile() {
        let matches = NSScreen.screens.filter { $0.localizedName.caseInsensitiveCompare(model) == .orderedSame }
        let target = matches.count == 1 ? matches.first : nil
        if !paused, !sleeping, let target, target.displayID != CGMainDisplayID(),
           CGDisplayIsInMirrorSet(target.displayID) == 0 {
            if let protection, protection.screen.displayID == target.displayID,
               protection.screenFrame == target.frame, protection.scale == target.backingScaleFactor { return }
            stop()
            do {
                if painter == nil {
                    guard let shader = Bundle.main.url(forResource: "Protection", withExtension: "metal") else {
                        throw GraphicsError(message: "缺少图形资源")
                    }
                    painter = try Painter(shader: shader)
                }
                guard let painter else { return }
                let next = Protection(screen: target, painter: painter, systemWallpaper: systemWallpaper)
                protection = next
                next.onStatus = { [weak self] text in self?.setStatus(text) }
                next.onNeedsAccess = {
                    let key = "requestedCapture.build3"
                    guard !UserDefaults.standard.bool(forKey: key) else { return }
                    UserDefaults.standard.set(true, forKey: key)
                    CGRequestScreenCaptureAccess()
                }
                next.begin()
            } catch { setStatus(error.localizedDescription) }
        } else {
            stop()
            if paused { setStatus("已暂停") }
            else if sleeping { setStatus("显示器休眠") }
            else if matches.count > 1 { setStatus("有多块同名显示器，保护已暂停") }
            else if target != nil { setStatus("目标为主屏或镜像屏，保护已暂停") }
            else { setStatus("等待连接 DELL U2720Q") }
        }
    }

    @objc private func authorize() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func updateWallpaperMenu() {
        tideItem.state = systemWallpaper ? .off : .on
        systemItem.state = systemWallpaper ? .on : .off
    }

    @objc private func selectWallpaper(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender === systemItem, forKey: "systemWallpaper")
        protection?.systemWallpaper = systemWallpaper
        updateWallpaperMenu()
    }

    @objc private func refreshApps() { protection?.refreshApps() }
    @objc private func sleep() { sleeping = true; reconcile() }
    @objc private func wake() { sleeping = false; reconcile() }
    @objc private func togglePause() {
        paused.toggle()
        pauseItem.title = paused ? "恢复保护" : "暂停保护"
        reconcile()
    }
    @objc private func quit() { NSApp.terminate(nil) }
    private func stop() { protection?.stop(); protection = nil }
    func applicationWillTerminate(_ notification: Notification) { stop() }
}

if CommandLine.arguments.contains("--status") {
    let queryID = UUID().uuidString
    let center = DistributedNotificationCenter.default()
    var received = false
    let token = center.addObserver(forName: .init("local.second-monitor.DisplayDrift.reply"), object: queryID,
                                    queue: .main) { message in
        if let info = message.userInfo as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
            received = true
        }
    }
    center.postNotificationName(.init("local.second-monitor.DisplayDrift.query"), object: queryID,
                                userInfo: nil, deliverImmediately: true)
    let timeout = Date().addingTimeInterval(3)
    while !received && Date() < timeout { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    center.removeObserver(token)
    if !received { print("副屏保护未响应"); exit(1) }
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
