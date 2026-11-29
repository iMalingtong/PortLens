import Foundation

/// Favorite port keyed by protocol + port (V1 protocol fixed to TCP).
struct FavoritePort: Codable, Sendable, Identifiable, Equatable {
    let port: UInt16
    var label: String?
    var sortIndex: Int

    var id: UInt16 { port }
}

/// User alias / group override. Persisted keys use verifiable project or
/// module paths plus runtime characteristics, never temporary PIDs.
struct AliasRule: Codable, Sendable, Equatable {
    let stableKey: String
    var displayName: String?
    var groupOverride: String?
}

enum FavoriteStatus: Sendable, Equatable {
    case occupied(owners: [ProcessSummary])
    case noListenerFound
    case unknown
}