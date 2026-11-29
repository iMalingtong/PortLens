import Carbon
import XCTest
@testable import PortLens

@MainActor
final class FavoritesAndAliasTests: XCTestCase {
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

    private func makeStore(snapshot: ScanSnapshot? = nil) -> AppStore {
        final class FixedScanner: PortScanning, @unchecked Sendable {
            let snapshot: ScanSnapshot?
            init(_ snapshot: ScanSnapshot?) { self.snapshot = snapshot }
            func scan() async throws -> ScanSnapshot {
                guard let snapshot else { throw ScanError.failed("none") }
                return snapshot
            }
        }
        return AppStore(scanner: FixedScanner(snapshot), defaults: defaults)
    }

    private func snapshotWithPort(_ port: UInt16) -> ScanSnapshot {
        let identity = ProcessIdentity(pid: 4242, startTime: 1)
        let listener = Listener(identity: identity, addressFamily: .ipv4, bindAddress: "*", port: port, scanTime: Date())
        let summary = ProcessSummary(identity: identity, rawName: "java", category: .development, projectKey: "/proj", displayName: "proj", confidence: .buildMetadata, listenerIDs: [listener.id], project: ProjectInfo(canonicalRoot: "/proj", modulePath: "/proj/mod", displayName: "proj", source: .buildMetadata, confidence: .buildMetadata, isGuess: false))
        return ScanSnapshot(timestamp: Date(), listeners: [listener], summaries: [summary], coverage: .userVisible, errors: [], lastSuccessfulTime: Date())
    }

    func testAddDedupeAndInvalidPorts() {
        let store = makeStore()
        XCTAssertTrue(store.addFavorite(port: 8080, label: "API"))
        XCTAssertFalse(store.addFavorite(port: 8080, label: "dup"))
        XCTAssertFalse(store.addFavorite(port: 0, label: nil))
        XCTAssertEqual(store.favorites.count, 1)
        XCTAssertEqual(store.favorites[0].label, "API")
        store.shutdown()
    }

    func testFavoritesPersistAcrossStoreInstances() {
        let store = makeStore()
        store.addFavorite(port: 8080, label: "API")
        store.addFavorite(port: 3306, label: nil)
        store.shutdown()
        let second = makeStore()
        XCTAssertEqual(second.sortedFavorites.map(\.port), [8080, 3306])
        second.shutdown()
    }

    func testRenameRemoveAndMove() {
        let store = makeStore()
        store.addFavorite(port: 8080, label: "a")
        store.addFavorite(port: 3306, label: "b")
        store.addFavorite(port: 6379, label: "c")
        store.renameFavorite(3306, label: "  ")
        XCTAssertNil(store.favorites.first { $0.port == 3306 }?.label)
        store.moveFavorites(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(store.sortedFavorites.map(\.port), [6379, 8080, 3306])
        store.removeFavorite(8080)
        XCTAssertEqual(store.sortedFavorites.map(\.port), [6379, 3306])
        store.shutdown()
    }

    func testFavoriteStatusOccupiedAndIdle() async {
        let store = makeStore(snapshot: snapshotWithPort(8080))
        store.setInterfaceVisible(.popover, true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        store.addFavorite(port: 8080, label: nil)
        store.addFavorite(port: 9999, label: nil)
        if case .occupied(let owners) = store.favoriteStatus(8080) {
            XCTAssertEqual(owners.count, 1)
        } else {
            XCTFail("expected occupied")
        }
        XCTAssertEqual(store.favoriteStatus(9999), .noListenerFound)
        XCTAssertEqual(store.occupiedFavoriteCount, 1)
        store.shutdown()
    }

    func testFavoriteStatusUnknownWithoutSnapshot() {
        let store = makeStore()
        store.addFavorite(port: 8080, label: nil)
        XCTAssertEqual(store.favoriteStatus(8080), .unknown)
        store.shutdown()
    }

    func testAliasPersistsAndOverridesDisplayName() async {
        let store = makeStore(snapshot: snapshotWithPort(8080))
        store.setInterfaceVisible(.popover, true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let summary = store.snapshot!.summaries[0]
        store.setAlias(for: summary, displayName: "我的服务", groupOverride: "/group")
        store.shutdown()

        let second = makeStore(snapshot: snapshotWithPort(8080))
        second.setInterfaceVisible(.popover, true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let enriched = second.snapshot!.summaries[0]
        XCTAssertEqual(enriched.displayName, "我的服务")
        XCTAssertEqual(enriched.projectKey, "/group")
        XCTAssertEqual(enriched.confidence, .userAlias)
        second.shutdown()
    }

    func testSessionAliasForUnverifiableProcess() {
        let store = makeStore()
        let summary = ProcessSummary(identity: ProcessIdentity(pid: 999, startTime: 1), rawName: "mystery", category: .other, projectKey: nil, displayName: "mystery", confidence: .processName, listenerIDs: [])
        XCTAssertNil(store.stableKey(for: summary))
        store.setAlias(for: summary, displayName: "temp", groupOverride: nil)
        XCTAssertEqual(store.sessionAliases[summary.identity], "temp")
        XCTAssertTrue(store.aliasRules.isEmpty)
        store.shutdown()
    }

    func testShortcutModifierConversion() {
        let ns = NSEvent.ModifierFlags([.control, .option]).rawValue
        XCTAssertEqual(GlobalHotKey.carbonFlags(from: ns), GlobalHotKey.carbonModifiers)
        let cmdShift = NSEvent.ModifierFlags([.command, .shift]).rawValue
        XCTAssertEqual(GlobalHotKey.carbonFlags(from: cmdShift), UInt32(cmdKey | shiftKey))
    }

    func testShortcutTextFormatting() {
        XCTAssertEqual(SettingsView.shortcutText(keyCode: 35, modifiers: 786_432), "Control+Option+P")
    }
}