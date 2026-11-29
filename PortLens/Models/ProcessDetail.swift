import Foundation

/// Resolved project attribution. `canonicalRoot` is the grouping key (a
/// verified path, never a temporary PID); `modulePath` is the actually
/// running module/service inside a multi-module project.
struct ProjectInfo: Codable, Sendable, Equatable {
    enum Source: String, Codable, Sendable {
        case userAlias
        case commandEvidence
        case buildMetadata
        case gitRoot
        case processName
    }

    let canonicalRoot: String?
    let modulePath: String?
    let displayName: String
    let source: Source
    let confidence: IdentificationConfidence
    /// True when the display name is a guess (directory name fallback).
    let isGuess: Bool
}

/// On-demand process detail. Missing values stay nil and render as
/// "unavailable"; nothing is continuously monitored.
struct ProcessDetail: Sendable {
    let identity: ProcessIdentity
    let cwd: String?
    let executablePath: String?
    let redactedCommand: String?
    let parentPID: Int32?
    let startTime: TimeInterval?
    let ownerName: String?
    /// Percent of one core-second per wall second, averaged over the sample
    /// interval; nil when sampling failed. Multi-core口径: percent of total
    /// machine capacity is cpuPercent / coreCount, exposed separately.
    let cpuPercent: Double?
    let cpuSampleInterval: TimeInterval?
    let coreCount: Int?
    let memoryBytes: UInt64?
}