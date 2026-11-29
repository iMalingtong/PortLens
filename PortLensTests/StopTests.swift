import AppKit
import XCTest
@testable import PortLens

/// Sequence-controlled scanner for stop-flow tests. Test-only.
private final class SeqScanner: PortScanning, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [ScanSnapshot]
    private let fallback: ScanSnapshot?

    init(snapshots: [ScanSnapshot], fallback: ScanSnapshot?) {
        self.snapshots = snapshots
        self.fallback = fallback
    }

    func scan() async throws -> ScanSnapshot {
        lock.lock()
        defer { lock.unlock() }
        if !snapshots.isEmpty {
            return snapshots.removeFirst()
        }
        guard let fallback else { throw CocoaError(.fileReadUnknown) }
        return fallback
    }
}

private final class MapInspector: ProcessInspecting, @unchecked Sendable {
    private let lock = NSLock()
    var starts: [Int32: TimeInterval] = [:]
    var uids: [Int32: UInt32] = [:]
    var paths: [Int32: String] = [:]

    func cwd(pid: Int32) -> String? { nil }
    func commandLine(pid: Int32) -> String? { nil }
    func executablePath(pid: Int32) -> String? { lock.withLock { paths[pid] } }
    func startTime(pid: Int32) -> TimeInterval? { lock.withLock { starts[pid] } }
    func ownerUID(pid: Int32) -> UInt32? { lock.withLock { uids[pid] } }
}

/// Real signals except for pids configured to fail; test-only.
private final class RealExceptSender: SignalSending, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var sent: [(Int32, Int32)] = []
    var failWith: [Int32: SignalError] = [:]

    func send(_ signal: Int32, to identity: ProcessIdentity) throws {
        lock.withLock { sent.append((signal, identity.pid)) }
        if let error = failWith[identity.pid] {
            throw error
        }
        try DarwinSignalSender().send(signal, to: identity)
    }
}

private final class RecordingSender: SignalSending, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var sent: [(Int32, Int32)] = []
    var failWith: [Int32: SignalError] = [:]

    func send(_ signal: Int32, to identity: ProcessIdentity) throws {
        lock.withLock { sent.append((signal, identity.pid)) }
        if let error = failWith[identity.pid] {
            throw error
        }
    }
}

private func snapshot(pid: Int32, port: UInt16, start: TimeInterval, category: ServiceCategory = .development) -> ScanSnapshot {
    let identity = ProcessIdentity(pid: pid, startTime: start)
    let listener = Listener(identity: identity, addressFamily: .ipv4, bindAddress: "127.0.0.1", port: port, scanTime: Date())
    let summary = ProcessSummary(
        identity: identity,
        rawName: "testchild",
        category: category,
        projectKey: nil,
        displayName: "testchild",
        confidence: .processName,
        listenerIDs: [listener.id]
    )
    return ScanSnapshot(timestamp: Date(), listeners: [listener], summaries: [summary], coverage: .userVisible, errors: [], lastSuccessfulTime: Date())
}

private func emptySnapshot(coverage: ScanCoverage = .userVisible) -> ScanSnapshot {
    ScanSnapshot(timestamp: Date(), listeners: [], summaries: [], coverage: coverage, errors: [], lastSuccessfulTime: nil)
}

@MainActor
final class StopManagerTests: XCTestCase {
    /// Spawns a test-owned child; only such children are ever signaled.
    private func spawnChild(ignoreTerm: Bool = false) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ignoreTerm ? ["-c", "trap '' TERM; sleep 60"] : ["-c", "sleep 60"]
        try process.run()
        return process
    }

    private func realIdentity(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid,
            startTime: ProcessInspector().startTime(pid: pid),
            ownerUID: ProcessInspector().ownerUID(pid: pid),
            executablePath: ProcessInspector().executablePath(pid: pid)
        )
    }

    func testProtectionReasons() async {
        let inspector = MapInspector()
        let manager = StopManager(scanner: SeqScanner(snapshots: [], fallback: snapshot(pid: 1, port: 1, start: 1)), inspector: inspector, sender: RecordingSender())
        // Other user.
        inspector.starts[4242] = 1
        inspector.uids[4242] = 0
        let other = ProcessIdentity(pid: 4242, startTime: 1)
        let reasons = manager.protectionReasons(for: other, category: .development)
        XCTAssertTrue(reasons.contains("Protected: other user"))
        // System path.
        inspector.uids[4242] = getuid()
        inspector.paths[4242] = "/System/Library/CoreServices/test"
        XCTAssertTrue(manager.protectionReasons(for: other, category: .development).contains("Protected: system process"))
        // Container host.
        inspector.paths[4242] = "/Applications/Docker.app/test"
        XCTAssertTrue(manager.protectionReasons(for: other, category: .container).contains("Protected: container host"))
        // Self.
        let own = ProcessIdentity(pid: getpid(), startTime: 1)
        inspector.starts[getpid()] = 1
        inspector.uids[getpid()] = getuid()
        XCTAssertTrue(manager.protectionReasons(for: own, category: .development).contains("Protected: own process"))
        // PID 0/1.
        XCTAssertTrue(manager.protectionReasons(for: ProcessIdentity(pid: 1, startTime: 1), category: .other).contains("Protected: system process"))
    }

    func testNormalStopReleasesTestChild() async throws {
        let child = try spawnChild()
        defer { if child.isRunning { child.terminate() } }
        let identity = realIdentity(child.processIdentifier)
        let scan = snapshot(pid: identity.pid, port: 8080, start: identity.startTime ?? 0)
        let manager = StopManager(scanner: SeqScanner(snapshots: [scan, scan], fallback: emptySnapshot()), inspector: ProcessInspector(), sender: DarwinSignalSender())
        manager.exitWaitSeconds = 3
        let preparation = await manager.prepare([identity], mode: .term)
        XCTAssertFalse(preparation.hasProtected)
        let request = StopRequest(id: preparation.id, targets: [identity], expectedListeners: scan.listeners, mode: .term)
        let results = await manager.execute(request)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].code, .success)
        XCTAssertFalse(child.isRunning)
    }

    func testFailedOrPartialRescanCannotConfirmRelease() async throws {
        for rescan in [nil, emptySnapshot(coverage: .partial)] {
            let child = try spawnChild()
            defer { if child.isRunning { child.terminate() } }
            let identity = realIdentity(child.processIdentifier)
            let before = snapshot(pid: identity.pid, port: 8080, start: identity.startTime ?? 0)
            let manager = StopManager(
                scanner: SeqScanner(snapshots: [before], fallback: rescan),
                inspector: ProcessInspector(),
                sender: DarwinSignalSender()
            )
            let request = StopRequest(id: UUID(), targets: [identity], expectedListeners: before.listeners, mode: .term)
            let results = await manager.execute(request)
            XCTAssertEqual(results.first?.code, .unknown)
            XCTAssertFalse(child.isRunning)
        }
    }

    func testPermissionDeniedIsReported() async throws {
        let child = try spawnChild()
        defer { if child.isRunning { child.terminate() } }
        let identity = realIdentity(child.processIdentifier)
        let sender = RecordingSender()
        sender.failWith[identity.pid] = .permissionDenied
        let scan = snapshot(pid: identity.pid, port: 8080, start: identity.startTime ?? 0)
        let manager = StopManager(scanner: SeqScanner(snapshots: [], fallback: scan), inspector: ProcessInspector(), sender: sender)
        let request = StopRequest(id: UUID(), targets: [identity], expectedListeners: scan.listeners, mode: .term)
        let results = await manager.execute(request)
        XCTAssertEqual(results[0].code, .permissionDenied)
        XCTAssertTrue(child.isRunning)
    }

    func testTimeoutThenForceKill() async throws {
        let child = try spawnChild(ignoreTerm: true)
        defer { if child.isRunning { child.terminate() } }
        // Let the shell install its TERM trap before signaling.
        try? await Task.sleep(nanoseconds: 400_000_000)
        let identity = realIdentity(child.processIdentifier)
        let scan = snapshot(pid: identity.pid, port: 8080, start: identity.startTime ?? 0)
        let manager = StopManager(scanner: SeqScanner(snapshots: [scan, scan, scan], fallback: emptySnapshot()), inspector: ProcessInspector(), sender: DarwinSignalSender())
        manager.exitWaitSeconds = 0.6
        let term = StopRequest(id: UUID(), targets: [identity], expectedListeners: scan.listeners, mode: .term)
        let first = await manager.execute(term)
        XCTAssertEqual(first[0].code, .timeout)
        XCTAssertTrue(child.isRunning)
        let kill = StopRequest(id: UUID(), targets: [identity], expectedListeners: scan.listeners, mode: .kill)
        let second = await manager.execute(kill)
        XCTAssertEqual(second[0].code, .success)
        XCTAssertFalse(child.isRunning)
    }

    func testIdentityMismatchIsRejected() async throws {
        let child = try spawnChild()
        defer { if child.isRunning { child.terminate() } }
        var identity = realIdentity(child.processIdentifier)
        identity = ProcessIdentity(pid: identity.pid, startTime: (identity.startTime ?? 0) + 100)
        let scan = snapshot(pid: identity.pid, port: 8080, start: identity.startTime ?? 0)
        let sender = RecordingSender()
        let manager = StopManager(scanner: SeqScanner(snapshots: [], fallback: scan), inspector: ProcessInspector(), sender: sender)
        let request = StopRequest(id: UUID(), targets: [identity], expectedListeners: scan.listeners, mode: .term)
        let results = await manager.execute(request)
        XCTAssertEqual(results[0].code, .identityChanged)
        XCTAssertTrue(sender.sent.isEmpty)
        XCTAssertTrue(child.isRunning)
    }

    func testReoccupiedPortReportedWithNewOwner() async throws {
        let child = try spawnChild()
        defer { if child.isRunning { child.terminate() } }
        let identity = realIdentity(child.processIdentifier)
        let before = snapshot(pid: identity.pid, port: 8080, start: identity.startTime ?? 0)
        let after = snapshot(pid: 999_999, port: 8080, start: 1)
        let manager = StopManager(
            scanner: SeqScanner(snapshots: [before, after], fallback: after),
            inspector: ProcessInspector(),
            sender: DarwinSignalSender()
        )
        manager.exitWaitSeconds = 3
        let request = StopRequest(id: UUID(), targets: [identity], expectedListeners: before.listeners, mode: .term)
        let results = await manager.execute(request)
        XCTAssertEqual(results[0].code, .reoccupied)
        XCTAssertEqual(results[0].newOwners.map(\.pid), [999_999])
    }

    func testBatchDedupeAndPartialFailure() async throws {
        let childA = try spawnChild()
        let childB = try spawnChild()
        defer {
            if childA.isRunning { childA.terminate() }
            if childB.isRunning { childB.terminate() }
        }
        let a = realIdentity(childA.processIdentifier)
        let b = realIdentity(childB.processIdentifier)
        let scanA = snapshot(pid: a.pid, port: 8080, start: a.startTime ?? 0)
        let scanB = snapshot(pid: b.pid, port: 8081, start: b.startTime ?? 0)
        let combined = ScanSnapshot(
            timestamp: Date(),
            listeners: scanA.listeners + scanB.listeners,
            summaries: scanA.summaries + scanB.summaries,
            coverage: .userVisible,
            errors: [],
            lastSuccessfulTime: Date()
        )
        let sender = RealExceptSender()
        sender.failWith[b.pid] = .permissionDenied
        let manager = StopManager(scanner: SeqScanner(snapshots: [combined], fallback: scanB), inspector: ProcessInspector(), sender: sender)
        manager.exitWaitSeconds = 3
        let request = StopRequest(id: UUID(), targets: [a, b, a], expectedListeners: combined.listeners, mode: .term)
        let results = await manager.execute(request)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].code, .success)
        XCTAssertEqual(results[1].code, .permissionDenied)
        XCTAssertEqual(sender.sent.filter { $0.1 == a.pid }.count, 1)
    }

    func testConcurrentRequestsForSameIdentityAreSuppressed() async throws {
        let child = try spawnChild(ignoreTerm: true)
        defer { if child.isRunning { child.terminate() } }
        // Let the shell install its TERM trap before signaling.
        try? await Task.sleep(nanoseconds: 400_000_000)
        let identity = realIdentity(child.processIdentifier)
        let scan = snapshot(pid: identity.pid, port: 8080, start: identity.startTime ?? 0)
        let manager = StopManager(scanner: SeqScanner(snapshots: [], fallback: scan), inspector: ProcessInspector(), sender: DarwinSignalSender())
        manager.exitWaitSeconds = 1
        let request = StopRequest(id: UUID(), targets: [identity], expectedListeners: scan.listeners, mode: .term)
        async let first = manager.execute(request)
        try? await Task.sleep(nanoseconds: 100_000_000)
        let second = await manager.execute(request)
        let firstResults = await first
        XCTAssertEqual(second[0].code, .busy)
        XCTAssertEqual(firstResults[0].code, .timeout)
    }
}

@MainActor
final class QueryAndBatchTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "PortLensTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private func twoProcessSnapshot() -> ScanSnapshot {
        let a = ProcessIdentity(pid: 100, startTime: 2000)
        let b = ProcessIdentity(pid: 200, startTime: 1000)
        let la = Listener(identity: a, addressFamily: .ipv4, bindAddress: "*", port: 18080, scanTime: Date())
        let lb = Listener(identity: b, addressFamily: .ipv4, bindAddress: "*", port: 8080, scanTime: Date())
        let sa = ProcessSummary(identity: a, rawName: "alpha", category: .development, projectKey: nil, displayName: "alpha", confidence: .processName, listenerIDs: [la.id])
        let sb = ProcessSummary(identity: b, rawName: "beta", category: .development, projectKey: nil, displayName: "beta", confidence: .processName, listenerIDs: [lb.id])
        return ScanSnapshot(timestamp: Date(), listeners: [la, lb], summaries: [sa, sb], coverage: .userVisible, errors: [], lastSuccessfulTime: Date())
    }

    private func makeStore(inspector: MapInspector = MapInspector()) -> AppStore {
        let scan = twoProcessSnapshot()
        let scanner = SeqScanner(snapshots: [], fallback: scan)
        let manager = StopManager(scanner: scanner, inspector: inspector, sender: RecordingSender())
        manager.exitWaitSeconds = 0.3
        return AppStore(scanner: scanner, resolver: nil, stopManager: manager, defaults: defaults)
    }

    func testPortSortAscendingAndDescending() async {
        let store = makeStore()
        store.setInterfaceVisible(.popover, true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        store.sortKey = .port
        store.sortAscending = true
        XCTAssertEqual(store.sortedPortRows().map(\.listener.port), [8080, 18080])
        store.sortAscending = false
        XCTAssertEqual(store.sortedPortRows().map(\.listener.port), [18080, 8080])
        store.shutdown()
    }

    func testRuntimeSortPutsUnknownLast() async {
        let store = makeStore()
        store.setInterfaceVisible(.popover, true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        store.sortKey = .runtime
        store.sortAscending = true
        // Older start (longer runtime) first: pid 200 start 1000.
        XCTAssertEqual(store.visibleSummaries.map(\.identity.pid), [200, 100])
        store.shutdown()
    }

    func testNumericSearchPrefersExactPort() async {
        let store = makeStore()
        store.setInterfaceVisible(.popover, true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        store.searchText = "8080"
        XCTAssertEqual(store.visibleSummaries.map(\.identity.pid), [200, 100])
        store.searchText = "100"
        XCTAssertEqual(store.visibleSummaries.first?.identity.pid, 100)
        store.shutdown()
    }

    func testSelectionSurvivesRefresh() async {
        let store = makeStore()
        store.setInterfaceVisible(.popover, true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let identity = store.snapshot!.summaries[0].identity
        store.select(identity)
        store.refresh()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(store.selectedIdentity, identity)
        store.shutdown()
    }

    func testSleepPausesAndWakeResumesScanning() async {
        var preferences = AppPreferences()
        preferences.visibleRefreshSeconds = 1
        preferences.save(to: defaults)
        final class CountScanner: PortScanning, @unchecked Sendable {
            private let lock = NSLock()
            private(set) var count = 0
            let snapshot: ScanSnapshot
            init(_ snapshot: ScanSnapshot) { self.snapshot = snapshot }
            func scan() async throws -> ScanSnapshot {
                lock.withLock { count += 1 }
                return snapshot
            }
        }
        let identity = ProcessIdentity(pid: 4242, startTime: 1)
        let listener = Listener(identity: identity, addressFamily: .ipv4, bindAddress: "*", port: 8080, scanTime: Date())
        let summary = ProcessSummary(identity: identity, rawName: "x", category: .development, projectKey: nil, displayName: "x", confidence: .processName, listenerIDs: [listener.id])
        let scan = ScanSnapshot(timestamp: Date(), listeners: [listener], summaries: [summary], coverage: .userVisible, errors: [], lastSuccessfulTime: Date())
        let scanner = CountScanner(scan)
        let store = AppStore(scanner: scanner, defaults: defaults)
        store.setInterfaceVisible(.popover, true)
        let start = Date()
        while scanner.count < 2 && Date().timeIntervalSince(start) < 3 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let paused = scanner.count
        try? await Task.sleep(nanoseconds: 1_300_000_000)
        XCTAssertEqual(scanner.count, paused)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        let wakeStart = Date()
        while scanner.count <= paused && Date().timeIntervalSince(wakeStart) < 3 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertGreaterThan(scanner.count, paused)
        store.shutdown()
    }

    func testMarkingAndBatchStopClearsMarks() async {
        var preferences = AppPreferences()
        preferences.confirmDevStop = false
        preferences.save(to: defaults)
        let inspector = MapInspector()
        inspector.starts[100] = 2000
        inspector.starts[200] = 1000
        inspector.uids[100] = getuid()
        inspector.uids[200] = getuid()
        inspector.paths[100] = "/tmp/test-a"
        inspector.paths[200] = "/tmp/test-b"
        let store = makeStore(inspector: inspector)
        store.setInterfaceVisible(.popover, true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let ids = store.snapshot!.summaries.map(\.identity)
        store.toggleMark(ids[0])
        store.toggleMark(ids[1])
        store.toggleMark(ids[0])
        XCTAssertEqual(store.markedIdentities.count, 1)
        store.toggleMark(ids[0])
        store.requestStop(Array(store.markedIdentities))
        try? await Task.sleep(nanoseconds: 300_000_000)
        // Batch always requires confirmation.
        XCTAssertNotNil(store.stopPreparation)
        store.confirmStop()
        try? await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertNotNil(store.stopResultsSummary)
        XCTAssertTrue(store.markedIdentities.isEmpty)
        store.shutdown()
    }
}