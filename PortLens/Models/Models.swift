import Foundation

// MARK: - Process identity

/// Stable process identity: PID plus verifiable start time. Supplementary
/// fields (owner, executable path) do not participate in equality, but PID
/// reuse is detected through a changed start time whenever it is available.
struct ProcessIdentity: Hashable, Codable, Sendable {
    let pid: Int32
    /// Process start time (seconds since 1970), nil when it cannot be verified.
    let startTime: TimeInterval?
    let ownerUID: UInt32?
    let executablePath: String?

    init(pid: Int32, startTime: TimeInterval? = nil, ownerUID: UInt32? = nil, executablePath: String? = nil) {
        self.pid = pid
        self.startTime = startTime
        self.ownerUID = ownerUID
        self.executablePath = executablePath
    }

    static func == (lhs: ProcessIdentity, rhs: ProcessIdentity) -> Bool {
        lhs.pid == rhs.pid && lhs.startTime == rhs.startTime
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(pid)
        hasher.combine(startTime)
    }
}

// MARK: - Listeners

enum AddressFamily: String, Codable, Sendable {
    case ipv4
    case ipv6
}

struct Listener: Identifiable, Codable, Sendable {
    let id: UUID
    let identity: ProcessIdentity
    let addressFamily: AddressFamily
    let bindAddress: String
    let port: UInt16
    let scanTime: Date

    init(
        id: UUID = UUID(),
        identity: ProcessIdentity,
        addressFamily: AddressFamily,
        bindAddress: String,
        port: UInt16,
        scanTime: Date
    ) {
        self.id = id
        self.identity = identity
        self.addressFamily = addressFamily
        self.bindAddress = bindAddress
        self.port = port
        self.scanTime = scanTime
    }
}

// MARK: - Classification

enum ServiceCategory: String, Codable, Sendable, CaseIterable {
    case development
    case infrastructure
    case container
    case other
}

enum IdentificationConfidence: String, Codable, Sendable {
    case userAlias
    case commandEvidence
    case buildMetadata
    case gitRoot
    case processName
}

struct ProcessSummary: Identifiable, Codable, Sendable, Equatable {
    let identity: ProcessIdentity
    let rawName: String
    let category: ServiceCategory
    let projectKey: String?
    let displayName: String
    let confidence: IdentificationConfidence
    let listenerIDs: [UUID]
    var project: ProjectInfo?

    var id: ProcessIdentity { identity }
}

// MARK: - Scan snapshot

/// The scanner can only claim visibility within the current user's permission
/// scope; it never claims complete system-wide coverage.
enum ScanCoverage: String, Codable, Sendable {
    case userVisible
    case partial
    case unknown
}

struct ScanSnapshot: Codable, Sendable {
    let timestamp: Date
    let listeners: [Listener]
    let summaries: [ProcessSummary]
    let coverage: ScanCoverage
    let errors: [String]
    let lastSuccessfulTime: Date?
}

// MARK: - View state

enum ViewMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case port
    case project

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .port: String(localized: "Port")
        case .project: String(localized: "Project")
        }
    }
}

enum ServiceFilter: String, Codable, Sendable, CaseIterable, Identifiable {
    case common
    case development
    case infrastructure
    case container
    case other
    case all
    case favorites

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .common: String(localized: "Common")
        case .development: String(localized: "Development")
        case .infrastructure: String(localized: "Services")
        case .container: String(localized: "Containers")
        case .other: String(localized: "Other")
        case .all: String(localized: "All")
        case .favorites: String(localized: "Favorites")
        }
    }

    /// Category matching for summary-based filters. Favorites are port-based
    /// and handled separately.
    func matches(_ category: ServiceCategory) -> Bool {
        switch self {
        case .all: true
        case .common: category != .other
        case .development: category == .development
        case .infrastructure: category == .infrastructure
        case .container: category == .container
        case .other: category == .other
        case .favorites: false
        }
    }
}