import XCTest
@testable import PortLens

final class ModelTests: XCTestCase {
    func testIdentityEqualityIgnoresSupplementaryFields() {
        let a = ProcessIdentity(pid: 100, startTime: 1000, ownerUID: 501, executablePath: "/a")
        let b = ProcessIdentity(pid: 100, startTime: 1000, ownerUID: 0, executablePath: "/b")
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
    }

    func testIdentityDetectsPIDReuseViaStartTime() {
        let a = ProcessIdentity(pid: 100, startTime: 1000)
        let b = ProcessIdentity(pid: 100, startTime: 2000)
        XCTAssertNotEqual(a, b)
    }

    func testCommonFilterExcludesOnlyOther() {
        XCTAssertTrue(ServiceFilter.common.matches(.development))
        XCTAssertTrue(ServiceFilter.common.matches(.infrastructure))
        XCTAssertTrue(ServiceFilter.common.matches(.container))
        XCTAssertFalse(ServiceFilter.common.matches(.other))
    }

    func testAllFilterMatchesEverything() {
        for category in ServiceCategory.allCases {
            XCTAssertTrue(ServiceFilter.all.matches(category))
        }
    }

    func testSpecificFiltersMatchOnlyTheirCategory() {
        let pairs: [(ServiceFilter, ServiceCategory)] = [
            (.development, .development),
            (.infrastructure, .infrastructure),
            (.container, .container),
            (.other, .other),
        ]
        for (filter, category) in pairs {
            for candidate in ServiceCategory.allCases {
                XCTAssertEqual(filter.matches(candidate), candidate == category)
            }
        }
    }

    func testFavoritesFilterIsNotSummaryBased() {
        for category in ServiceCategory.allCases {
            XCTAssertFalse(ServiceFilter.favorites.matches(category))
        }
    }
}

@MainActor
final class AppStoreTests: XCTestCase {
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

    func testStoreInitializesFromPreferences() {
        var preferences = AppPreferences()
        preferences.defaultViewMode = .project
        preferences.defaultFilter = .all
        preferences.save(to: defaults)

        let store = AppStore(defaults: defaults)
        XCTAssertEqual(store.viewMode, .project)
        XCTAssertEqual(store.filter, .all)
        XCTAssertNil(store.snapshot)
        XCTAssertFalse(store.isAnyInterfaceVisible)
    }

    func testRefreshWithoutScannerReportsUnavailable() {
        let store = AppStore(defaults: defaults)
        store.refresh()
        XCTAssertEqual(store.scanState, .unavailable)
        XCTAssertNil(store.snapshot)
    }

    func testInterfaceVisibilityTracking() {
        let store = AppStore(defaults: defaults)
        store.setInterfaceVisible(.popover, true)
        XCTAssertTrue(store.isAnyInterfaceVisible)
        store.setInterfaceVisible(.mainWindow, true)
        store.setInterfaceVisible(.popover, false)
        XCTAssertTrue(store.isAnyInterfaceVisible)
        store.setInterfaceVisible(.mainWindow, false)
        XCTAssertFalse(store.isAnyInterfaceVisible)
    }

    func testPersistPreferencesWritesToDefaults() {
        let store = AppStore(defaults: defaults)
        store.preferences.visibleRefreshSeconds = 5
        store.persistPreferences()
        let loaded = AppPreferences.load(from: defaults)
        XCTAssertEqual(loaded.preferences.visibleRefreshSeconds, 5)
    }
}