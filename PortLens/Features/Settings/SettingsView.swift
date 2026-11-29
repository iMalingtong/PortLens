import SwiftUI

/// Settings shell (P1). Values persist immediately; scan scheduling, login
/// item registration and global shortcut wiring land in later phases.
struct SettingsView: View {
    @Bindable var store: AppStore
    @State private var recording = false
    @State private var keyMonitor: Any?

    var body: some View {
        Form {
            if store.preferencesDidReset {
                Section {
                    Label(
                        "Settings were reset to defaults because the stored configuration could not be read.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption)
                }
            }

            Section("General") {
                Picker("Appearance", selection: $store.preferences.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.localizedTitle).tag(appearance)
                    }
                }
                Picker("Default view", selection: $store.preferences.defaultViewMode) {
                    ForEach(ViewMode.allCases) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                }
                Picker("Default filter", selection: $store.preferences.defaultFilter) {
                    ForEach(ServiceFilter.allCases) { filter in
                        Text(filter.localizedTitle).tag(filter)
                    }
                }
            }

            Section("Refresh") {
                Picker("Visible refresh interval", selection: $store.preferences.visibleRefreshSeconds) {
                    ForEach([2.0, 3.0, 5.0, 10.0], id: \.self) { seconds in
                        Text("\(Int(seconds)) seconds").tag(seconds)
                    }
                }
                Toggle("Background watch", isOn: $store.preferences.backgroundEnabled)
                Picker("Background refresh interval", selection: $store.preferences.backgroundRefreshSeconds) {
                    ForEach([10.0, 15.0, 30.0, 60.0], id: \.self) { seconds in
                        Text("\(Int(seconds)) seconds").tag(seconds)
                    }
                }
                .disabled(!store.preferences.backgroundEnabled)
            }

            Section("Menu bar") {
                Picker("Display", selection: $store.preferences.statusStyle) {
                    ForEach(StatusStyle.allCases) { style in
                        Text(style.localizedTitle).tag(style)
                    }
                }
            }

            Section("Safety") {
                Toggle(
                    "Confirm before stopping development processes",
                    isOn: $store.preferences.confirmDevStop
                )
            }

            Section("Keyboard shortcut") {
                Toggle("Enable global shortcut", isOn: $store.preferences.shortcutEnabled)
                LabeledContent("Global shortcut") {
                    Text(Self.shortcutText(keyCode: store.preferences.shortcutKeyCode, modifiers: store.preferences.shortcutModifiers))
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button(recording ? "Press keys…" : "Record shortcut") {
                        startRecording()
                    }
                    Button("Reset to default") {
                        store.resetShortcutToDefault()
                    }
                }
                if let error = store.hotKey.registrationError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Launch at login") {
                Toggle("Launch at login", isOn: $store.preferences.launchAtLogin)
                Text(loginStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 680)
        .onDisappear { stopRecording() }
        .onChange(of: store.preferences) { old, new in
            store.preferencesDidChange()
            if old.defaultViewMode != new.defaultViewMode {
                store.viewMode = new.defaultViewMode
            }
            if old.defaultFilter != new.defaultFilter {
                store.filter = new.defaultFilter
            }
        }
    }

    private var loginStatusText: String {
        switch store.loginStatus {
        case .enabled: String(localized: "Registered")
        case .requiresApproval: String(localized: "Requires approval in System Settings")
        case .notRegistered: String(localized: "Not registered")
        case .notFound: String(localized: "Not found")
        @unknown default: String(localized: "Unknown")
        }
    }

    private func startRecording() {
        stopRecording()
        recording = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            store.preferences.shortcutKeyCode = event.keyCode
            store.preferences.shortcutModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue
            store.preferencesDidChange()
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        recording = false
    }

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J",
        39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
        49: "Space", 50: "`",
    ]

    static func shortcutText(keyCode: UInt16, modifiers: UInt) -> String {
        var parts: [String] = []
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        if flags.contains(.control) { parts.append("Control") }
        if flags.contains(.option) { parts.append("Option") }
        if flags.contains(.shift) { parts.append("Shift") }
        if flags.contains(.command) { parts.append("Command") }
        parts.append(keyNames[keyCode] ?? "Key \(keyCode)")
        return parts.joined(separator: "+")
    }
}