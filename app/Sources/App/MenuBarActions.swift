import AppKit
import ServiceManagement

/// One controller per application. The host owns its window and its hardware sessions.
@MainActor
final class MenuBarActions: NSObject {
    static let shared = MenuBarActions()
    private var item: NSStatusItem?
    private var openWindow: (() -> Void)?
    private var extraItems: ((NSMenu) -> Void)?

    func attach(_ item: NSStatusItem, open: @escaping () -> Void, extras: ((NSMenu) -> Void)? = nil) {
        self.item = item
        openWindow = open
        extraItems = extras
        item.isVisible = true
        item.menu = nil
        item.button?.target = self
        item.button?.action = #selector(click(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func click(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else {
            open()
            return
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(open), keyEquivalent: "").target = self
        let settings = NSMenu()
        let login = settings.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Settings", action: nil, keyEquivalent: "").submenu = settings
        extraItems?(menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
    }

    @objc private func open() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow?()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { NSApp.presentError(error) }
    }
}

/// Hold an advisory lock for the process lifetime, before constructing any device clients.
func claimMenuBarInstance(_ identifier: String) {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(identifier + ".instance").path
    let fd = Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { perror("open instance lock"); exit(1) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        if errno != EWOULDBLOCK { perror("lock instance"); exit(1) }
        exit(0)
    }
}
