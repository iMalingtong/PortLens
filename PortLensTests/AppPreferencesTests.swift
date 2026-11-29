import XCTest
@testable import PortLens

final class AppPreferencesTests: XCTestCase {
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

    func testDefaultValues() {
        let preferences = AppPreferences()
        XCTAssertEqual(preferences.schemaVersion, 1)
        XCTAssertEqual(preferences.appearance, .automatic)
        XCTAssertFalse(preferences.launchAtLogin)
        XCTAssertEqual(preferences.visibleRefreshSeconds, 3)
        XCTAssertFalse(preferences.backgroundEnabled)
        XCTAssertEqual(preferences.backgroundRefreshSeconds, 15)
        XCTAssertEqual(preferences.statusStyle, .icon)
        XCTAssertTrue(preferences.confirmDevStop)
        XCTAssertEqual(preferences.defaultViewMode, .port)
        XCTAssertEqual(preferences.defaultFilter, .common)
        XCTAssertTrue(preferences.shortcutEnabled)
        XCTAssertEqual(preferences.shortcutKeyCode, 35)
    }

    func testLoadWithoutStoredDataReturnsDefaults() {
        let loaded = AppPreferences.load(from: defaults)
        XCTAssertEqual(loaded.preferences, AppPreferences())
        XCTAssertFalse(loaded.didReset)
    }

    func testSaveAndLoadRoundTrip() {
        var preferences = AppPreferences()
        preferences.appearance = .dark
        preferences.visibleRefreshSeconds = 10
        preferences.backgroundEnabled = true
        preferences.defaultViewMode = .project
        preferences.defaultFilter = .all
        preferences.statusStyle = .count
        preferences.confirmDevStop = false
        preferences.save(to: defaults)

        let loaded = AppPreferences.load(from: defaults)
        XCTAssertEqual(loaded.preferences, preferences)
        XCTAssertFalse(loaded.didReset)
    }

    func testCorruptDataResetsToDefaults() {
        defaults.set(Data("not json".utf8), forKey: AppPreferences.defaultsKey)
        let loaded = AppPreferences.load(from: defaults)
        XCTAssertEqual(loaded.preferences, AppPreferences())
        XCTAssertTrue(loaded.didReset)
    }

    func testNewerSchemaResetsToDefaults() {
        var preferences = AppPreferences()
        preferences.schemaVersion = 99
        preferences.save(to: defaults)
        let loaded = AppPreferences.load(from: defaults)
        XCTAssertEqual(loaded.preferences, AppPreferences())
        XCTAssertTrue(loaded.didReset)
    }

    func testMissingKeysFallBackToDefaults() {
        defaults.set(Data(#"{"visibleRefreshSeconds":5}"#.utf8), forKey: AppPreferences.defaultsKey)
        let loaded = AppPreferences.load(from: defaults)
        var expected = AppPreferences()
        expected.visibleRefreshSeconds = 5
        XCTAssertEqual(loaded.preferences, expected)
        XCTAssertFalse(loaded.didReset)
    }
}