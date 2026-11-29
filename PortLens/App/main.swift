import AppKit

// PortLens uses an AppKit-managed lifecycle (NSStatusItem + NSPopover + singleton
// windows) with SwiftUI content layers, per the development specification.
// Top-level code runs on the main thread.
MainActor.assumeIsolated {
    let application = NSApplication.shared
    let appDelegate = AppDelegate()
    application.delegate = appDelegate
    application.run()
}