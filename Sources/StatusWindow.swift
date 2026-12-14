import AppKit

@MainActor
final class StatusWindow: NSWindow {
    private let status = NSTextField(wrappingLabelWithString: "")
    private let pause = NSButton()
    private let permission = NSButton()

    init(display: String, target: AnyObject, pauseAction: Selector, permissionAction: Selector) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 380, height: 178),
                   styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        title = "副屏保护"
        isReleasedWhenClosed = false
        isRestorable = false

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let monitor = NSTextField(labelWithString: display)
        monitor.font = .systemFont(ofSize: 18, weight: .semibold)
        status.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [monitor, status])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 6
        let header = NSStackView(views: [icon, labels])
        header.spacing = 14
        pause.target = target
        pause.action = pauseAction
        permission.target = target
        permission.action = permissionAction
        permission.title = "允许读取窗口画面…"
        for button in [pause, permission] {
            button.bezelStyle = .rounded
            button.setButtonType(.momentaryPushIn)
        }
        let actions = NSStackView(views: [pause, permission])
        actions.spacing = 8
        let body = NSStackView(views: [header, actions])
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 18
        body.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        contentView = view
        view.addSubview(body)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 58),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22),
            body.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -22),
            body.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        if let primary = NSScreen.screens.first {
            let area = primary.visibleFrame
            setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2))
        }
    }

    func update(message: String, paused: Bool, hasPermission: Bool) {
        status.stringValue = message
        pause.title = paused ? "恢复保护" : "暂停保护"
        permission.isHidden = hasPermission
    }
}
