import Foundation

enum StatusStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case icon
    case count
    case watched

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .icon: String(localized: "Icon only")
        case .count: String(localized: "Port count")
        case .watched: String(localized: "Watched status")
        }
    }
}

enum AppAppearance: String, Codable, Sendable, CaseIterable, Identifiable {
    case light
    case dark
    case automatic

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        case .automatic: String(localized: "Automatic")
        }
    }
}

/// Persisted preferences. Codable with a schema version; missing keys fall
/// back to defaults, corrupt or newer schemas reset to defaults with a notice.
struct AppPreferences: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let defaultsKey = "PortLensPreferences"

    var schemaVersion = currentSchemaVersion
    var appearance: AppAppearance = .automatic
    var launchAtLogin = false
    var visibleRefreshSeconds: Double = 3
    var backgroundEnabled = false
    var backgroundRefreshSeconds: Double = 15
    var statusStyle: StatusStyle = .icon
    var confirmDevStop = true
    var defaultViewMode: ViewMode = .port
    var defaultFilter: ServiceFilter = .common
    var shortcutEnabled = true
    /// kVK_ANSI_P
    var shortcutKeyCode: UInt16 = 35
    /// NSEvent.ModifierFlags control + option device-independent raw value.
    var shortcutModifiers: UInt = 786_432

    init() {}

    /// Missing keys fall back to defaults so older payloads stay readable.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        appearance = try container.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .automatic
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        visibleRefreshSeconds = try container.decodeIfPresent(Double.self, forKey: .visibleRefreshSeconds) ?? 3
        backgroundEnabled = try container.decodeIfPresent(Bool.self, forKey: .backgroundEnabled) ?? false
        backgroundRefreshSeconds = try container.decodeIfPresent(Double.self, forKey: .backgroundRefreshSeconds) ?? 15
        statusStyle = try container.decodeIfPresent(StatusStyle.self, forKey: .statusStyle) ?? .icon
        confirmDevStop = try container.decodeIfPresent(Bool.self, forKey: .confirmDevStop) ?? true
        defaultViewMode = try container.decodeIfPresent(ViewMode.self, forKey: .defaultViewMode) ?? .port
        defaultFilter = try container.decodeIfPresent(ServiceFilter.self, forKey: .defaultFilter) ?? .common
        shortcutEnabled = try container.decodeIfPresent(Bool.self, forKey: .shortcutEnabled) ?? true
        shortcutKeyCode = try container.decodeIfPresent(UInt16.self, forKey: .shortcutKeyCode) ?? 35
        shortcutModifiers = try container.decodeIfPresent(UInt.self, forKey: .shortcutModifiers) ?? 786_432
    }

    static func load(from defaults: UserDefaults = .standard) -> (preferences: AppPreferences, didReset: Bool) {
        guard let data = defaults.data(forKey: defaultsKey) else {
            return (AppPreferences(), false)
        }
        do {
            var preferences = try JSONDecoder().decode(AppPreferences.self, from: data)
            guard preferences.schemaVersion <= currentSchemaVersion else {
                return (AppPreferences(), true)
            }
            // Future schema migrations go here.
            preferences.schemaVersion = currentSchemaVersion
            return (preferences, false)
        } catch {
            return (AppPreferences(), true)
        }
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}