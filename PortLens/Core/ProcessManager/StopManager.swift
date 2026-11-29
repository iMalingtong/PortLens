import Darwin
import Foundation

/// Safety state machine for stopping processes. Category is display info and
/// never an authorization; protection is based on verifiable identity, owner,
/// executable path and container-host evidence. No privilege escalation.
@MainActor
final class StopManager {
    private let scanner: PortScanning
    private let inspector: ProcessInspecting
    private let sender: SignalSending
    private var inFlight: Set<ProcessIdentity> = []

    /// Poll budget after SIGTERM before offering force termination.
    var exitWaitSeconds: Double = 5

    init(scanner: PortScanning, inspector: ProcessInspecting, sender: SignalSending) {
        self.scanner = scanner
        self.inspector = inspector
        self.sender = sender
    }

    // MARK: - Prepare (verification + risk assessment)

    func prepare(
        _ identities: [ProcessIdentity],
        mode: StopMode,
        knownSummaries: [ProcessSummary] = []
    ) async -> StopPreparation {
        let snapshot = try? await scanner.scan()
        var targets: [StopPreparation.Target] = []
        for identity in dedupe(identities) {
            let summary = snapshot?.summaries.first { $0.identity == identity }
            let listeners = snapshot?.listeners.filter { $0.identity == identity } ?? []
            let reasons = protectionReasons(for: identity, category: summary?.category)
            let displayName = knownSummaries.first { $0.identity == identity }?.displayName
                ?? summary?.displayName
                ?? "PID \(identity.pid)"
            targets.append(
                StopPreparation.Target(
                    identity: identity,
                    displayName: displayName,
                    category: summary?.category ?? .other,
                    listeners: listeners,
                    protectionReasons: reasons
                )
            )
        }
        return StopPreparation(
            id: UUID(),
            targets: targets,
            mode: mode,
            coverage: snapshot?.coverage ?? .unknown
        )
    }

    // MARK: - Execute

    func execute(_ request: StopRequest) async -> [StopResult] {
        var results: [StopResult] = []
        for identity in dedupe(request.targets) {
            guard !inFlight.contains(identity) else {
                results.append(StopResult(targetIdentity: identity, code: .busy, remainingListeners: [], newOwners: [], message: nil))
                continue
            }
            inFlight.insert(identity)
            let result = await stopOne(identity, expected: request.expectedListeners.filter { $0.identity == identity }, mode: request.mode)
            inFlight.remove(identity)
            results.append(result)
        }
        return results
    }

    private func stopOne(_ identity: ProcessIdentity, expected: [Listener], mode: StopMode) async -> StopResult {
        func result(_ code: StopResultCode, remaining: [Listener] = [], newOwners: [ProcessIdentity] = [], message: String? = nil) -> StopResult {
            StopResult(targetIdentity: identity, code: code, remainingListeners: remaining, newOwners: newOwners, message: message)
        }

        // 1-2. Live re-verification of identity and existence.
        if !processExists(identity.pid) {
            return result(.alreadyExited)
        }
        guard let live = liveIdentity(identity.pid) else {
            return result(.protectedProcess, message: "Protected: identity unverifiable")
        }
        guard live == identity else {
            return result(.identityChanged)
        }

        // 3. Risk assessment immediately before signaling.
        let snapshot = try? await scanner.scan()
        let category = snapshot?.summaries.first { $0.identity == identity }?.category
        let reasons = protectionReasons(for: identity, category: category)
        if !reasons.isEmpty {
            return result(.protectedProcess, message: reasons.joined(separator: ", "))
        }

        // 5. Signal; keep the gap to verification minimal.
        do {
            try sender.send(mode == .term ? SIGTERM : SIGKILL, to: identity)
        } catch SignalError.permissionDenied {
            return result(.permissionDenied)
        } catch SignalError.noSuchProcess {
            return result(.alreadyExited)
        } catch SignalError.invalidTarget {
            return result(.protectedProcess)
        } catch {
            return result(.unknown, message: String(describing: error))
        }

        // 6. Poll for exit, then rescan to confirm release.
        let deadline = Date().addingTimeInterval(exitWaitSeconds)
        while processExists(identity.pid) && Date() < deadline {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        let after = try? await scanner.scan()
        let remaining = after?.listeners.filter { $0.identity == identity } ?? []
        if !processExists(identity.pid) {
            guard let after, remaining.isEmpty else {
                return result(.unknown, remaining: remaining)
            }
            let expectedPorts = Set(expected.map(\.port))
            let newOwners = after.listeners
                .filter { expectedPorts.contains($0.port) && $0.identity != identity }
                .map(\.identity)
            if !newOwners.isEmpty {
                return result(.reoccupied, newOwners: Array(Set(newOwners)))
            }
            return result(after.coverage == .userVisible ? .success : .unknown)
        }
        let now = liveIdentity(identity.pid)
        if now == identity {
            return result(.timeout, remaining: remaining)
        }
        return result(.identityChanged, remaining: remaining)
    }

    // MARK: - Protection rules

    private static let protectedPathPrefixes = [
        "/System/", "/usr/libexec/", "/sbin/", "/usr/sbin/", "/usr/lib/",
    ]

    func protectionReasons(for identity: ProcessIdentity, category: ServiceCategory?) -> [String] {
        var reasons: [String] = []
        if identity.pid <= 1 {
            reasons.append("Protected: system process")
        }
        if identity.pid == getpid() {
            reasons.append("Protected: own process")
        }
        let live = liveIdentity(identity.pid)
        if let live {
            if live != identity {
                reasons.append("Protected: identity changed")
            }
            if let uid = live.ownerUID, uid != getuid() {
                reasons.append("Protected: other user")
            }
            if let path = live.executablePath,
               Self.protectedPathPrefixes.contains(where: { path.hasPrefix($0) }) {
                reasons.append("Protected: system process")
            }
        } else if processExists(identity.pid) {
            reasons.append("Protected: identity unverifiable")
        }
        if category == .container {
            reasons.append("Protected: container host")
        }
        return Array(Set(reasons))
    }

    // MARK: - Helpers

    private func dedupe(_ identities: [ProcessIdentity]) -> [ProcessIdentity] {
        var seen = Set<ProcessIdentity>()
        return identities.filter { seen.insert($0).inserted }
    }

    private func liveIdentity(_ pid: Int32) -> ProcessIdentity? {
        guard let start = inspector.startTime(pid: pid) else { return nil }
        return ProcessIdentity(
            pid: pid,
            startTime: start,
            ownerUID: inspector.ownerUID(pid: pid),
            executablePath: inspector.executablePath(pid: pid)
        )
    }

    private func processExists(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if Darwin.kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }
}