import Foundation

enum StopMode: String, Codable, Sendable {
    case term
    case kill
}

enum StopResultCode: String, Codable, Sendable {
    case success
    case permissionDenied
    case alreadyExited
    case identityChanged
    case timeout
    case reoccupied
    case protectedProcess
    case busy
    case unknown
}

struct StopResult: Sendable {
    let targetIdentity: ProcessIdentity
    let code: StopResultCode
    let remainingListeners: [Listener]
    let newOwners: [ProcessIdentity]
    let message: String?
}

struct StopRequest: Identifiable, Sendable {
    let id: UUID
    let targets: [ProcessIdentity]
    let expectedListeners: [Listener]
    let mode: StopMode
}

/// Outcome of pre-stop verification shown in the confirmation sheet.
struct StopPreparation: Identifiable, Sendable {
    struct Target: Identifiable, Sendable {
        let identity: ProcessIdentity
        let displayName: String
        let category: ServiceCategory
        let listeners: [Listener]
        /// Non-empty when the target must not be stopped.
        let protectionReasons: [String]
        var id: ProcessIdentity { identity }
        var isProtected: Bool { !protectionReasons.isEmpty }
    }

    let id: UUID
    let targets: [Target]
    let mode: StopMode
    /// Coverage of the verification scan; incomplete coverage adds a warning.
    let coverage: ScanCoverage
    var hasProtected: Bool { targets.contains(where: \.isProtected) }
    var stoppable: [Target] { targets.filter { !$0.isProtected } }
}