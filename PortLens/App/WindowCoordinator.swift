import AppKit
import SwiftUI

/// Owns the singleton manager window and settings window, and coordinates the
/// Dock / accessory activation policy. Closing the last window returns the app
/// to menu-bar standby; it never quits the app.
@MainActor
final class WindowCoordinator: NSObject, NSWindowDelegate {
    private let store: AppStore
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?

    init(store: AppStore) {
        self.store = store
        super.init()
    }

    var hasVisibleWindows: Bool {
        [mainWindow, settingsWindow].compactMap { $0 }.contains { $0.isVisible || $0.isMiniaturized }
    }

    func showMainWindow() {
        let window = mainWindow ?? makeMainWindow()
        mainWindow = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        store.setInterfaceVisible(.mainWindow, true)
    }

    func showSettings() {
        let window = settingsWindow ?? makeSettingsWindow()
        settingsWindow = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        store.setInterfaceVisible(.settings, true)
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === mainWindow {
            store.setInterfaceVisible(.mainWindow, false)
        } else if closing === settingsWindow {
            store.setInterfaceVisible(.settings, false)
        }
        // Defer so isVisible reflects the closed state; miniaturized windows
        // still count as present (minimize is not close).
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !self.hasVisibleWindows {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    // MARK: - Window factories

    private func makeMainWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "PortLens"
        let hosting = NSHostingController(rootView: MainWindowView(store: store))
        // Keep window size under user/control; do not let SwiftUI content
        // changes resize the window behind the user's back.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        // NSHostingController resizes the window to the SwiftUI fitting size;
        // restore the intended initial content size explicitly.
        window.setContentSize(NSSize(width: 880, height: 560))
        window.contentMinSize = NSSize(width: 650, height: 420)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setFrameAutosaveName("PortLensMainWindow")
        window.center()
        return window
    }

    private func makeSettingsWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 540),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Settings")
        let hosting = NSHostingController(rootView: SettingsView(store: store))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 500, height: 680))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }
}