import XCTest
import os
@testable import PortLens

private func output(_ fields: [String]) -> Data {
    var data = Data()
    for field in fields {
        data.append(Data(field.utf8))
        data.append(0)
    }
    return data
}

final class LsofOutputParserTests: XCTestCase {
    func testWildcardIPv4AndIPv6SamePortAreDistinct() {
        let result = LsofOutputParser.parse(output([
            "p597", "crapportd", "u501", "",
            "f8", "tIPv4", "PTCP", "n*:57054", "TST=LISTEN", "TQR=0", "TQS=0", "",
            "f9", "tIPv6", "PTCP", "n*:57054", "TST=LISTEN", "",
            "",
        ]))
        XCTAssertEqual(result.listeners.count, 2)
        XCTAssertEqual(result.listeners[0].addressFamily, .ipv4)
        XCTAssertEqual(result.listeners[1].addressFamily, .ipv6)
        XCTAssertEqual(result.listeners[0].port, 57054)
        XCTAssertEqual(result.listeners[0].bindAddress, "*")
        XCTAssertEqual(result.listeners[0].command, "rapportd")
        XCTAssertEqual(result.listeners[0].uid, 501)
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testBracketedIPv6Address() {
        let result = LsofOutputParser.parse(output([
            "p10", "cnode", "u501", "",
            "f3", "tIPv6", "PTCP", "n[::1]:8080", "TST=LISTEN", "",
            "",
        ]))
        XCTAssertEqual(result.listeners.count, 1)
        XCTAssertEqual(result.listeners[0].bindAddress, "[::1]")
        XCTAssertEqual(result.listeners[0].port, 8080)
    }

    func testSamePortDifferentAddressesDifferentProcesses() {
        let result = LsofOutputParser.parse(output([
            "p1", "ca", "u501", "",
            "f1", "tIPv4", "PTCP", "n127.0.0.1:8080", "TST=LISTEN", "",
            "p2", "cb", "u501", "",
            "f1", "tIPv4", "PTCP", "n192.168.1.2:8080", "TST=LISTEN", "",
            "",
        ]))
        XCTAssertEqual(result.listeners.count, 2)
        XCTAssertEqual(result.listeners[0].pid, 1)
        XCTAssertEqual(result.listeners[1].pid, 2)
    }

    func testNonListenAndNonTCPRecordsSkipped() {
        let result = LsofOutputParser.parse(output([
            "p1", "ca", "u501", "",
            "f1", "tIPv4", "PTCP", "n127.0.0.1:8080", "TST=ESTABLISHED", "",
            "f2", "tIPv4", "PUDP", "n*:53", "TST=LISTEN", "",
            "",
        ]))
        XCTAssertTrue(result.listeners.isEmpty)
    }

    func testUnparseableAddressProducesIssue() {
        let result = LsofOutputParser.parse(output([
            "p1", "ca", "u501", "",
            "f1", "tIPv4", "PTCP", "nfoobar", "TST=LISTEN", "",
            "f2", "tIPv4", "PTCP", "n127.0.0.1:", "TST=LISTEN", "",
            "",
        ]))
        XCTAssertTrue(result.listeners.isEmpty)
        XCTAssertEqual(result.issues.count, 2)
    }

    func testFileRecordWithoutProcessProducesIssue() {
        let result = LsofOutputParser.parse(output([
            "f1", "tIPv4", "PTCP", "n*:80", "TST=LISTEN", "",
        ]))
        XCTAssertTrue(result.listeners.isEmpty)
        XCTAssertEqual(result.issues.count, 1)
    }

    func testEmptyInput() {
        let result = LsofOutputParser.parse(Data())
        XCTAssertTrue(result.listeners.isEmpty)
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testUnknownFieldLettersIgnored() {
        let result = LsofOutputParser.parse(output([
            "p1", "ca", "u501", "xWhatever", "",
            "f1", "tIPv4", "PTCP", "n*:80", "TST=LISTEN", "",
            "",
        ]))
        XCTAssertEqual(result.listeners.count, 1)
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testUnparseablePIDProducesIssue() {
        let result = LsofOutputParser.parse(output([
            "pabc", "ca", "",
            "f1", "tIPv4", "PTCP", "n*:80", "TST=LISTEN", "",
            "",
        ]))
        XCTAssertTrue(result.listeners.isEmpty)
        XCTAssertFalse(result.issues.isEmpty)
    }

    func testRealWorldNULPlusLFSetBoundaries() {
        // Captured byte layout from macOS lsof: sets end with NUL+LF, so the
        // LF prefixes the next field (e.g. "\nf8", "\np685").
        let result = LsofOutputParser.parse(output([
            "p597", "crapportd", "u501",
            "\nf8", "tIPv4", "PTCP", "n*:57054", "TST=LISTEN", "TQR=0", "TQS=0",
            "\nf9", "tIPv6", "PTCP", "n*:57054", "TST=LISTEN", "TQR=0", "TQS=0",
            "\np685", "cWeChat", "u501",
            "\nf173", "tIPv4", "PTCP", "n127.0.0.1:14013", "TST=LISTEN", "TQR=0", "TQS=0",
            "\n",
        ]))
        XCTAssertEqual(result.listeners.count, 3)
        XCTAssertEqual(result.listeners[0].pid, 597)
        XCTAssertEqual(result.listeners[1].addressFamily, .ipv6)
        XCTAssertEqual(result.listeners[2].pid, 685)
        XCTAssertEqual(result.listeners[2].port, 14013)
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testSplitAddressPort() {
        XCTAssertEqual(LsofOutputParser.splitAddressPort("*:8080")?.0, "*")
        XCTAssertEqual(LsofOutputParser.splitAddressPort("*:8080")?.1, 8080)
        XCTAssertEqual(LsofOutputParser.splitAddressPort("127.0.0.1:80")?.0, "127.0.0.1")
        XCTAssertEqual(LsofOutputParser.splitAddressPort("[fe80::1%en0]:443")?.0, "[fe80::1%en0]")
        XCTAssertEqual(LsofOutputParser.splitAddressPort("[fe80::1%en0]:443")?.1, 443)
        XCTAssertEqual(LsofOutputParser.splitAddressPort("fe80::1:443")?.0, "fe80::1")
        XCTAssertNil(LsofOutputParser.splitAddressPort("noport"))
        XCTAssertNil(LsofOutputParser.splitAddressPort("*:0"))
        XCTAssertNil(LsofOutputParser.splitAddressPort("*:99999"))
        XCTAssertNil(LsofOutputParser.splitAddressPort(":80"))
    }
}

final class NameClassifierTests: XCTestCase {
    func testCategories() {
        XCTAssertEqual(NameClassifier.category(forCommand: "java"), .development)
        XCTAssertEqual(NameClassifier.category(forCommand: "node"), .development)
        XCTAssertEqual(NameClassifier.category(forCommand: "mysqld"), .infrastructure)
        XCTAssertEqual(NameClassifier.category(forCommand: "/opt/homebrew/bin/redis-server"), .infrastructure)
        XCTAssertEqual(NameClassifier.category(forCommand: "com.docker.backend"), .container)
        XCTAssertEqual(NameClassifier.category(forCommand: "docker-proxy"), .container)
        XCTAssertEqual(NameClassifier.category(forCommand: "rapportd"), .other)
        XCTAssertEqual(NameClassifier.category(forCommand: "ControlCenter"), .other)
    }
}

/// Controllable scanner for scheduler tests. Never used in production paths.
private final class FakeScanner: PortScanning, @unchecked Sendable {
    private struct State {
        var result: Result<ScanSnapshot, Error>
        var delay: UInt64
        var count = 0
    }

    private let lock: OSAllocatedUnfairLock<State>

    init(result: Result<ScanSnapshot, Error>, delayNanoseconds: UInt64 = 0) {
        lock = OSAllocatedUnfairLock(initialState: State(result: result, delay: delayNanoseconds))
    }

    var scanCount: Int { lock.withLock { $0.count } }

    var delayNanoseconds: UInt64 {
        get { lock.withLock { $0.delay } }
        set { lock.withLock { $0.delay = newValue } }
    }

    var result: Result<ScanSnapshot, Error> {
        get { lock.withLock { $0.result } }
        set { lock.withLock { $0.result = newValue } }
    }

    func scan() async throws -> ScanSnapshot {
        let (delay, result) = lock.withLock { state -> (UInt64, Result<ScanSnapshot, Error>) in
            state.count += 1
            return (state.delay, state.result)
        }
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        return try result.get()
    }
}

private func makeSnapshot(port: UInt16) -> ScanSnapshot {
    let identity = ProcessIdentity(pid: 4242, startTime: 1000)
    let listener = Listener(
        identity: identity,
        addressFamily: .ipv4,
        bindAddress: "127.0.0.1",
        port: port,
        scanTime: Date()
    )
    let summary = ProcessSummary(
        identity: identity,
        rawName: "faketest",
        category: .development,
        projectKey: nil,
        displayName: "faketest",
        confidence: .processName,
        listenerIDs: [listener.id]
    )
    return ScanSnapshot(
        timestamp: Date(),
        listeners: [listener],
        summaries: [summary],
        coverage: .userVisible,
        errors: [],
        lastSuccessfulTime: Date()
    )
}

@MainActor
final class ScanSchedulerTests: XCTestCase {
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

    private func waitUntil(_ condition: @escaping () -> Bool, timeout: TimeInterval = 3) async {
        let start = Date()
        while !condition() && Date().timeIntervalSince(start) < timeout {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testHiddenWithoutBackgroundDoesNotScan() async {
        let fake = FakeScanner(result: .success(makeSnapshot(port: 8080)))
        let store = AppStore(scanner: fake, defaults: defaults)
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(fake.scanCount, 0)
        XCTAssertEqual(store.scanState, .idle)
        store.shutdown()
    }

    func testVisibleInterfaceTriggersImmediateScan() async {
        let fake = FakeScanner(result: .success(makeSnapshot(port: 8080)))
        let store = AppStore(scanner: fake, defaults: defaults)
        store.setInterfaceVisible(.popover, true)
        await waitUntil { store.snapshot != nil }
        XCTAssertNotNil(store.snapshot)
        XCTAssertEqual(store.scanState, .upToDate)
        XCTAssertEqual(store.visibleSummaries.count, 1)
        store.shutdown()
    }

    func testConcurrentTriggersMergeIntoOneFollowUpScan() async {
        let fake = FakeScanner(result: .success(makeSnapshot(port: 8080)), delayNanoseconds: 300_000_000)
        let store = AppStore(scanner: fake, defaults: defaults)
        store.setInterfaceVisible(.mainWindow, true)
        store.refresh()
        store.refresh()
        store.refresh()
        await waitUntil { fake.scanCount >= 2 && store.scanState == .upToDate }
        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(fake.scanCount, 2)
        store.shutdown()
    }

    func testFailureKeepsLastSnapshotAndMarksStale() async {
        let fake = FakeScanner(result: .success(makeSnapshot(port: 8080)))
        let store = AppStore(scanner: fake, defaults: defaults)
        store.setInterfaceVisible(.popover, true)
        await waitUntil { store.snapshot != nil }
        let first = store.snapshot
        fake.result = .failure(ScanError.timeout)
        store.refresh()
        await waitUntil { store.scanState == .failed }
        XCTAssertEqual(store.snapshot?.timestamp, first?.timestamp)
        XCTAssertEqual(store.scanState, .failed)
        store.shutdown()
    }

    func testBackgroundWatchScansWithoutVisibleInterface() async {
        var preferences = AppPreferences()
        preferences.backgroundEnabled = true
        preferences.save(to: defaults)
        let fake = FakeScanner(result: .success(makeSnapshot(port: 8080)))
        let store = AppStore(scanner: fake, defaults: defaults)
        await waitUntil { fake.scanCount >= 1 }
        XCTAssertGreaterThanOrEqual(fake.scanCount, 1)
        XCTAssertFalse(store.isAnyInterfaceVisible)
        store.shutdown()
    }

    func testPeriodicScanStopsWhenInterfaceCloses() async {
        var preferences = AppPreferences()
        preferences.visibleRefreshSeconds = 1
        preferences.save(to: defaults)
        let fake = FakeScanner(result: .success(makeSnapshot(port: 8080)))
        let store = AppStore(scanner: fake, defaults: defaults)
        store.setInterfaceVisible(.popover, true)
        await waitUntil { fake.scanCount >= 2 }
        store.setInterfaceVisible(.popover, false)
        let countAfterClose = fake.scanCount
        try? await Task.sleep(nanoseconds: 1_300_000_000)
        XCTAssertEqual(fake.scanCount, countAfterClose)
        store.shutdown()
    }

    func testSearchAndFilterNarrowVisibleSummaries() async {
        let fake = FakeScanner(result: .success(makeSnapshot(port: 8080)))
        let store = AppStore(scanner: fake, defaults: defaults)
        store.setInterfaceVisible(.popover, true)
        await waitUntil { store.snapshot != nil }
        store.searchText = "8080"
        XCTAssertEqual(store.visibleSummaries.count, 1)
        store.searchText = "9999"
        XCTAssertEqual(store.visibleSummaries.count, 0)
        store.searchText = ""
        store.filter = .infrastructure
        XCTAssertEqual(store.visibleSummaries.count, 0)
        store.filter = .common
        XCTAssertEqual(store.visibleSummaries.count, 1)
        store.shutdown()
    }
}

final class LsofRunnerIntegrationTests: XCTestCase {
    func testRealScanReturnsVisibleListeners() async throws {
        let snapshot = try await LsofRunner().scan()
        XCTAssertNotEqual(snapshot.coverage, .unknown)
        for listener in snapshot.listeners {
            XCTAssertGreaterThan(listener.port, 0)
            XCTAssertGreaterThan(listener.identity.pid, 0)
        }
        XCTAssertLessThanOrEqual(snapshot.summaries.count, snapshot.listeners.count)
        // Dedup key: identity + family + address + port must be unique.
        let keys = snapshot.listeners.map {
            "\($0.identity.pid)|\($0.identity.startTime ?? -1)|\($0.addressFamily.rawValue)|\($0.bindAddress)|\($0.port)"
        }
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func testStartTimeOfOwnProcessIsVerifiable() {
        XCTAssertNotNil(LsofRunner.startTime(pid: getpid()))
    }

    func testScanLatencyUnderOneSecond() async throws {
        var durations: [Double] = []
        for _ in 0..<5 {
            let start = Date()
            _ = try await LsofRunner().scan()
            durations.append(Date().timeIntervalSince(start))
        }
        let average = durations.reduce(0, +) / Double(durations.count)
        let worst = durations.max() ?? 0
        let line = "SCAN_LATENCY avg=\(String(format: "%.3f", average))s max=\(String(format: "%.3f", worst))s samples=\(durations.count)"
        print(line)
        try? line.write(toFile: NSTemporaryDirectory() + "portlens-scan-latency.txt", atomically: true, encoding: .utf8)
        XCTAssertLessThan(worst, 1.0)
    }
}