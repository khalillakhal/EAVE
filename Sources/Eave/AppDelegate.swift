import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: IslandController?
    private var menu: NSMenu?
    private var pageItems: [(tab: IslandTab, item: NSMenuItem)] = []
    private var loginItem: NSMenuItem?
    private var lockItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = IslandController()
        controller?.start()
        buildMenu()
        controller?.state.openMenu = { [weak self] in
            // After the click has finished, because showing a menu blocks until it closes.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.showMenu() } }
        }
    }

    private func showMenu() {
        guard let menu, let state = controller?.state else { return }
        state.menuOpen = true
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        state.menuOpen = false
    }

    /// Opened by right-clicking the island. There is no menu-bar icon, because the island would cover it.
    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        let pages: [(String, IslandTab)] = [("Music", .home), ("Weather", .weather), ("File Shelf", .shelf),
                                            ("Timer", .timer), ("Clipboard", .clips)]
        for (title, tab) in pages {
            pageItems.append((tab, add(title, #selector(openPage), to: menu)))
        }
        menu.addItem(.separator())
        lockItem = add("Lock Screen Player", #selector(toggleLockScreen), to: menu)
        menu.addItem(.separator())
        _ = add("Weather City\u{2026}", #selector(setCity), to: menu)
        menu.addItem(.separator())
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Eave", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        self.menu = menu
        loginItem = login
    }

    private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func openPage(_ sender: NSMenuItem) {
        guard let page = pageItems.first(where: { $0.item === sender }) else { return }
        controller?.state.tab = page.tab
        controller?.state.holdUntil = Date().addingTimeInterval(3)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for page in pageItems { page.item.state = controller?.state.tab == page.tab ? .on : .off }
        guard let settings = controller?.settings else { return }
        lockItem?.state = settings.showLockScreen ? .on : .off
    }

    @objc private func toggleLockScreen() { controller?.settings.showLockScreen.toggle() }

    @objc private func setCity() {
        guard let settings = controller?.settings,
              let city = ask("Weather city", "Leave it empty to use your current location.", settings.city)
        else { return }
        settings.city = city
    }

    /// Asks for one line of text. Nil means cancelled.
    private func ask(_ title: String, _ detail: String, _ current: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: current)
        field.frame = NSRect(x: 0, y: 0, width: 230, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("Eave: launch at login failed: \(error.localizedDescription)")
        }
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
