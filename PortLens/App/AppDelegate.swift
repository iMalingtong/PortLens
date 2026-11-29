import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let store = AppStore(scanner: LsofRunner(), resolver: ProjectResolver(inspector: ProcessInspector()))
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var appearanceObservation: NSKeyValueObservation?
    private var windowCoordinator: WindowCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        applyAppearance()
        installMainMenu()

        let coordinator = WindowCoordinator(store: store)
        windowCoordinator = coordinator

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = NSSize(width: 400, height: 540)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPanelView(
                store: store,
                onOpenMainWindow: { [weak self] in
                    self?.closePopover()
                    self?.windowCoordinator?.showMainWindow()
                },
                onOpenSettings: { [weak self] in
                    self?.closePopover()
                    self?.windowCoordinator?.showSettings()
                },
                onClosePopover: { [weak self] in self?.closePopover() }
            )
        )
        self.popover = popover
        syncPopoverAppearance()
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.syncPopoverAppearance() }
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(named: "MenuBarIcon")
            image?.accessibilityDescription = "PortLens"
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item
        updateStatusItem()
        store.onStatusUpdate = { [weak self] in
            self?.applyAppearance()
            self?.updateStatusItem()
        }
        store.onHotKeyTrigger = { [weak self] in
            guard let self else { return }
            if self.popover?.isShown != true {
                self.togglePopover(nil)
            }
            self.store.searchFocusTick += 1
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(openSettingsFromNotification),
            name: .portLensOpenSettings,
            object: nil
        )
    }

    @objc private func openSettingsFromNotification() {
        windowCoordinator?.showSettings()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.shutdown()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
    }

    private func applyAppearance() {
        let name: NSAppearance.Name? = switch store.preferences.appearance {
        case .light: .aqua
        case .dark: .darkAqua
        case .automatic: nil
        }
        if NSApp.appearance?.name != name {
            NSApp.appearance = name.flatMap { NSAppearance(named: $0) }
        }
        syncPopoverAppearance()
    }

    private func syncPopoverAppearance() {
        // A status item popover has its own appearance, separate from the app's windows.
        let appearance = NSApp.effectiveAppearance
        if popover?.appearance?.name != appearance.name {
            popover?.appearance = appearance
        }
    }

    // MARK: - Status item presentation

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        switch store.preferences.statusStyle {
        case .icon:
            button.title = ""
        case .count:
            button.title = " \(store.snapshot?.listeners.count ?? 0)"
        case .watched:
            button.title = " \(store.occupiedFavoriteCount)"
        }
    }

    // MARK: - Popover

    @objc private func togglePopover(_ sender: Any?) {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            syncPopoverAppearance()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            store.setInterfaceVisible(.popover, true)
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
        store.setInterfaceVisible(.popover, false)
    }

    func popoverDidClose(_ notification: Notification) {
        store.setInterfaceVisible(.popover, false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            windowCoordinator?.showMainWindow()
        }
        return true
    }

    // MARK: - Main menu (Edit menu is required for text field copy/paste)

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: String(localized: "Quit PortLens"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: String(localized: "Edit"))
        editMenu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }
}