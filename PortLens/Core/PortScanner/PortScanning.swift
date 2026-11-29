import Foundation

/// Domain contract for port discovery. The concrete lsof-backed implementation
/// lands in P2; the store accepts any conforming scanner (including fakes in
/// tests). No simulated data is ever injected into production paths.
protocol PortScanning: Sendable {
    func scan() async throws -> ScanSnapshot
}