import AppKit
import Foundation
import Observation
import ServiceManagement

enum InterfaceKind: Hashable, Sendable {
    case popover
    case mainWindow
    case settings
}

enum ScanState: Equatable, Sendable {
    case idle
    case scanning
    case upToDate
    case partial
    case failed
    /// No scanner is connected (pre-P2 development state).
    case unavailable
}

enum SortKey: String, CaseIterable, Identifiable, Sendable {
    case port
    case name
    case pid
    case runtime

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .port: String(localized: "Port")
        case .name: String(localized: "Project")
        case .pid: "PID"
        case .runtime: String(localized: "Uptime")
        }
    }
}

struct ForceOffer: Identifiable, Sendable {
    let id: UUID
    let identities: [ProcessIdentity]
}

struct StopResultsSummary: Identifiable, Sendable {
    let id: UUID
    let results: [StopResult]
}

/// Single shared observable store for the menu bar panel, manager window and
/// settings. Scan scheduling reacts to interface visibility: with no visible
/// interface and background watch disabled there is no periodic scanning.
/// Both interfaces share one snapshot and at most one in-flight scan.
@MainActor
@Observable
final class AppStore: NSObject {
    var preferences: AppPreferences
    let preferencesDidReset: Bool

    var snapshot: ScanSnapshot?
    var scanState: ScanState = .idle
    var viewMode: ViewMode
    var filter: ServiceFilter
    var searchText = ""
    var selectedIdentity: ProcessIdentity?

    private(set) var visibleInterfaces: Set<InterfaceKind> = []
    var isAnyInterfaceVisible: Bool { !visibleInterfaces.isEmpty }

    private let scanner: PortScanning?
    private let resolver: ProjectResolver?
    private let inspector = ProcessInspector()
    private let defaults: UserDefaults
    private var scanTask: Task<Void, Never>?
    private var periodicTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?
    private var isScanning = false
    private var pendingRescan = false

    var selectedDetail: ProcessDetail?

    var sortKey: SortKey = .port
    var sortAscending = true
    var markedIdentities: Set<ProcessIdentity> = []
    var stopPreparation: StopPreparation?
    var stopResultsSummary: StopResultsSummary?
    var forceOffer: ForceOffer?
    private(set) var busyStopIdentities: Set<ProcessIdentity> = []

    let stopManager: StopManager

    // MARK: Favorites / aliases / shortcut / login item

    var favorites: [FavoritePort] = []
    var aliasRules: [AliasRule] = []
    var sessionAliases: [ProcessIdentity: String] = [:]
    let hotKey = GlobalHotKey()
    var loginStatus: SMAppService.Status = .notRegistered
    var searchFocusTick = 0
    var onStatusUpdate: (() -> Void)?
    var onHotKeyTrigger: (() -> Void)?

    private static let favoritesKey = "PortLensFavorites"
    private static let aliasesKey = "PortLensAliases"

    init(
        scanner: PortScanning? = nil,
        resolver: ProjectResolver? = nil,
        stopManager: StopManager? = nil,
        defaults: UserDefaults = .standard
    ) {
        let loaded = AppPreferences.load(from: defaults)
        preferences = loaded.preferences
        preferencesDidReset = loaded.didReset
        viewMode = loaded.preferences.defaultViewMode
        filter = loaded.preferences.defaultFilter
        self.scanner = scanner
        self.resolver = resolver
        self.stopManager = stopManager ?? StopManager(
            scanner: scanner ?? LsofRunner(),
            inspector: ProcessInspector(),
            sender: DarwinSignalSender()
        )
        self.defaults = defaults
        super.init()
        favorites = Self.loadFavorites(from: defaults)
        aliasRules = Self.loadAliases(from: defaults)
        loginStatus = SMAppService.mainApp.status
        hotKey.onTrigger = { [weak self] in self?.onHotKeyTrigger?() }
        if preferences.shortcutEnabled {
            hotKey.register(keyCode: preferences.shortcutKeyCode, nsModifiers: preferences.shortcutModifiers)
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(systemWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
        updateSchedule()
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Preferences

    func persistPreferences() {
        preferences.save(to: defaults)
    }

    /// Called by settings UI after any preference mutation.
    func preferencesDidChange() {
        persistPreferences()
        updateSchedule()
        if preferences.shortcutEnabled {
            hotKey.register(keyCode: preferences.shortcutKeyCode, nsModifiers: preferences.shortcutModifiers)
        } else {
            hotKey.unregister()
        }
        applyLaunchAtLogin()
        onStatusUpdate?()
    }

    func applyLaunchAtLogin() {
        if preferences.launchAtLogin {
            try? SMAppService.mainApp.register()
        } else {
            try? SMAppService.mainApp.unregister()
        }
        loginStatus = SMAppService.mainApp.status
    }

    func resetShortcutToDefault() {
        preferences.shortcutKeyCode = 35
        preferences.shortcutModifiers = 786_432
        preferences.shortcutEnabled = true
        preferencesDidChange()
    }

    // MARK: - Favorites

    private static func loadFavorites(from defaults: UserDefaults) -> [FavoritePort] {
        guard let data = defaults.data(forKey: favoritesKey),
              let decoded = try? JSONDecoder().decode([FavoritePort].self, from: data) else { return [] }
        return decoded
    }

    private static func loadAliases(from defaults: UserDefaults) -> [AliasRule] {
        guard let data = defaults.data(forKey: aliasesKey),
              let decoded = try? JSONDecoder().decode([AliasRule].self, from: data) else { return [] }
        return decoded
    }

    func persistFavorites() {
        guard let data = try? JSONEncoder().encode(favorites) else { return }
        defaults.set(data, forKey: Self.favoritesKey)
    }

    func persistAliases() {
        guard let data = try? JSONEncoder().encode(aliasRules) else { return }
        defaults.set(data, forKey: Self.aliasesKey)
    }

    var sortedFavorites: [FavoritePort] {
        favorites.sorted { $0.sortIndex < $1.sortIndex }
    }

    func isFavorite(_ port: UInt16) -> Bool {
        favorites.contains { $0.port == port }
    }

    @discardableResult
    func addFavorite(port: UInt16, label: String?) -> Bool {
        guard (1...65535).contains(Int(port)), !isFavorite(port) else { return false }
        let trimmed = label?.trimmingCharacters(in: .whitespaces)
        favorites.append(FavoritePort(port: port, label: trimmed?.isEmpty == false ? trimmed : nil, sortIndex: favorites.count))
        persistFavorites()
        onStatusUpdate?()
        return true
    }

    func removeFavorite(_ port: UInt16) {
        favorites.removeAll { $0.port == port }
        persistFavorites()
        onStatusUpdate?()
    }

    func renameFavorite(_ port: UInt16, label: String?) {
        guard let index = favorites.firstIndex(where: { $0.port == port }) else { return }
        let trimmed = label?.trimmingCharacters(in: .whitespaces)
        favorites[index].label = trimmed?.isEmpty == false ? trimmed : nil
        persistFavorites()
    }

    func moveFavorites(from source: IndexSet, to destination: Int) {
        var ordered = sortedFavorites
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, favorite) in ordered.enumerated() {
            if let real = favorites.firstIndex(where: { $0.port == favorite.port }) {
                favorites[real].sortIndex = index
            }
        }
        persistFavorites()
    }

    func toggleFavorite(_ port: UInt16) {
        if isFavorite(port) {
            removeFavorite(port)
        } else {
            let owner = snapshot?.summaries.first { listeners(for: $0.identity).contains(where: { $0.port == port }) }
            addFavorite(port: port, label: owner?.displayName)
        }
    }

    func favoriteStatus(_ port: UInt16) -> FavoriteStatus {
        guard let snapshot else { return .unknown }
        let owners = snapshot.summaries.filter { summary in
            listeners(for: summary.identity).contains { $0.port == port }
        }
        return owners.isEmpty ? .noListenerFound : .occupied(owners: owners)
    }

    var occupiedFavoriteCount: Int {
        guard snapshot != nil else { return 0 }
        return favorites.filter { favorite in
            if case .occupied = favoriteStatus(favorite.port) { return true }
            return false
        }.count
    }

    // MARK: - Aliases

    func stableKey(for summary: ProcessSummary) -> String? {
        summary.project?.modulePath ?? summary.project?.canonicalRoot ?? summary.identity.executablePath
    }

    func setAlias(for summary: ProcessSummary, displayName: String?, groupOverride: String?) {
        let name = displayName?.trimmingCharacters(in: .whitespaces)
        let group = groupOverride?.trimmingCharacters(in: .whitespaces)
        let cleanName = name?.isEmpty == false ? name : nil
        let cleanGroup = group?.isEmpty == false ? group : nil
        guard let key = stableKey(for: summary) else {
            // No verifiable path: session-only alias.
            if let cleanName {
                sessionAliases[summary.identity] = cleanName
            } else {
                sessionAliases.removeValue(forKey: summary.identity)
            }
            return
        }
        aliasRules.removeAll { $0.stableKey == key }
        if cleanName != nil || cleanGroup != nil {
            aliasRules.append(AliasRule(stableKey: key, displayName: cleanName, groupOverride: cleanGroup))
        }
        persistAliases()
        refresh()
    }

    func alias(for summary: ProcessSummary) -> AliasRule? {
        guard let key = stableKey(for: summary) else { return nil }
        return aliasRules.first { $0.stableKey == key }
    }

    // MARK: - Interface visibility (drives scan scheduling)

    func setInterfaceVisible(_ kind: InterfaceKind, _ visible: Bool) {
        if visible {
            visibleInterfaces.insert(kind)
        } else {
            visibleInterfaces.remove(kind)
        }
        updateSchedule()
    }

    private var shouldScan: Bool {
        isAnyInterfaceVisible || preferences.backgroundEnabled
    }

    private func updateSchedule() {
        periodicTask?.cancel()
        periodicTask = nil
        guard shouldScan else { return }
        requestScan()
        let interval = isAnyInterfaceVisible
            ? preferences.visibleRefreshSeconds
            : preferences.backgroundRefreshSeconds
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(interval, 1) * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.requestScan()
            }
        }
    }

    // MARK: - Scanning (single flight, merged triggers)

    func refresh() {
        requestScan()
    }

    private func requestScan() {
        guard let scanner else {
            scanState = .unavailable
            return
        }
        if isScanning {
            pendingRescan = true
            return
        }
        isScanning = true
        scanState = .scanning
        scanTask = Task { [weak self] in
            guard let self else { return }
            do {
                var snapshot = try await scanner.scan()
                if let resolver {
                    snapshot = await enrich(snapshot, resolver: resolver)
                }
                snapshot = applyAliases(snapshot)
                if !Task.isCancelled {
                    self.snapshot = snapshot
                    self.scanState = (snapshot.coverage == .partial || !snapshot.errors.isEmpty) ? .partial : .upToDate
                    self.onStatusUpdate?()
                    if let selected = self.selectedIdentity,
                       !snapshot.summaries.contains(where: { $0.identity == selected }) {
                        self.selectedIdentity = nil
                        self.selectedDetail = nil
                    }
                }
            } catch {
                if !Task.isCancelled {
                    // Keep the last successful snapshot; mark results stale.
                    self.scanState = .failed
                }
            }
            self.isScanning = false
            if self.pendingRescan {
                self.pendingRescan = false
                self.requestScan()
            }
        }
    }

    @objc private func systemDidWake() {
        updateSchedule()
    }

    @objc private func systemWillSleep() {
        periodicTask?.cancel()
        periodicTask = nil
        scanTask?.cancel()
    }

    func shutdown() {
        periodicTask?.cancel()
        periodicTask = nil
        scanTask?.cancel()
        scanTask = nil
        detailTask?.cancel()
        detailTask = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Project enrichment

    private func enrich(_ snapshot: ScanSnapshot, resolver: ProjectResolver) async -> ScanSnapshot {
        var summaries: [ProcessSummary] = []
        for var summary in snapshot.summaries {
            let info = await resolver.resolve(summary)
            summary.project = info
            summary = ProcessSummary(
                identity: summary.identity,
                rawName: summary.rawName,
                category: summary.category,
                projectKey: info.canonicalRoot,
                displayName: info.displayName,
                confidence: info.confidence,
                listenerIDs: summary.listenerIDs,
                project: info
            )
            summaries.append(summary)
        }
        await resolver.prune(keeping: Set(summaries.map(\.identity)))
        return ScanSnapshot(
            timestamp: snapshot.timestamp,
            listeners: snapshot.listeners,
            summaries: summaries,
            coverage: snapshot.coverage,
            errors: snapshot.errors,
            lastSuccessfulTime: snapshot.lastSuccessfulTime
        )
    }

    /// User aliases and group overrides apply with or without the resolver.
    private func applyAliases(_ snapshot: ScanSnapshot) -> ScanSnapshot {
        let summaries = snapshot.summaries.map { summary -> ProcessSummary in
            var projectKey = summary.projectKey
            var displayName = summary.displayName
            var confidence = summary.confidence
            if let key = summary.project?.modulePath ?? summary.project?.canonicalRoot,
               let rule = aliasRules.first(where: { $0.stableKey == key }) {
                displayName = rule.displayName ?? displayName
                projectKey = rule.groupOverride ?? projectKey
                confidence = .userAlias
            }
            if let session = sessionAliases[summary.identity] {
                displayName = session
                confidence = .userAlias
            }
            return ProcessSummary(
                identity: summary.identity,
                rawName: summary.rawName,
                category: summary.category,
                projectKey: projectKey,
                displayName: displayName,
                confidence: confidence,
                listenerIDs: summary.listenerIDs,
                project: summary.project
            )
        }
        return ScanSnapshot(
            timestamp: snapshot.timestamp,
            listeners: snapshot.listeners,
            summaries: summaries,
            coverage: snapshot.coverage,
            errors: snapshot.errors,
            lastSuccessfulTime: snapshot.lastSuccessfulTime
        )
    }

    // MARK: - Selection & on-demand detail

    func select(_ identity: ProcessIdentity?) {
        selectedIdentity = identity
        selectedDetail = nil
        detailTask?.cancel()
        guard let identity else { return }
        detailTask = Task { [weak self] in
            guard let self else { return }
            let detail = await self.inspector.detail(for: identity)
            guard !Task.isCancelled, self.selectedIdentity == identity else { return }
            self.selectedDetail = detail
        }
    }

    // MARK: - Derived list data

    func listeners(for identity: ProcessIdentity) -> [Listener] {
        snapshot?.listeners.filter { $0.identity == identity } ?? []
    }

    var visibleSummaries: [ProcessSummary] {
        guard let snapshot else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = snapshot.summaries.filter { summary in
            guard filter.matches(summary.category) else { return false }
            guard !query.isEmpty else { return true }
            if summaryMatches(summary, query: query) { return true }
            return listeners(for: summary.identity).contains { listenerMatches($0, query: query) }
        }
        let numeric = !query.isEmpty && query.allSatisfy(\.isNumber)
        return filtered.sorted { lhs, rhs in
            if numeric {
                let lr = matchRank(lhs, query: query)
                let rr = matchRank(rhs, query: query)
                if lr != rr { return lr < rr }
            }
            return sortLess(lhs, rhs)
        }
    }

    /// Exact port first, then exact PID, then substring matches.
    private func matchRank(_ summary: ProcessSummary, query: String) -> Int {
        if listeners(for: summary.identity).contains(where: { String($0.port) == query }) { return 0 }
        if String(summary.identity.pid) == query { return 1 }
        return 2
    }

    private func sortLess(_ lhs: ProcessSummary, _ rhs: ProcessSummary) -> Bool {
        let ascending = sortAscending
        switch sortKey {
        case .port:
            let lp = listeners(for: lhs.identity).map(\.port).min() ?? UInt16.max
            let rp = listeners(for: rhs.identity).map(\.port).min() ?? UInt16.max
            if lp != rp { return ascending ? lp < rp : lp > rp }
        case .name:
            let ln = lhs.displayName.lowercased()
            let rn = rhs.displayName.lowercased()
            if ln != rn { return ascending ? ln < rn : ln > rn }
        case .pid:
            if lhs.identity.pid != rhs.identity.pid {
                return ascending ? lhs.identity.pid < rhs.identity.pid : lhs.identity.pid > rhs.identity.pid
            }
        case .runtime:
            // Longer runtime first when ascending; unknown start times last.
            let ls = lhs.identity.startTime
            let rs = rhs.identity.startTime
            switch (ls, rs) {
            case (nil, nil): break
            case (nil, _): return false
            case (_, nil): return true
            case let (l?, r?):
                if l != r { return ascending ? l < r : l > r }
            }
        }
        return lhs.identity.pid < rhs.identity.pid
    }

    func sortedPortRows() -> [PortRow] {
        let rows = ListRows.portRows(visibleSummaries) { self.listeners(for: $0) }
        return rows.sorted { lhs, rhs in
            switch sortKey {
            case .port:
                if lhs.listener.port != rhs.listener.port {
                    return sortAscending ? lhs.listener.port < rhs.listener.port : lhs.listener.port > rhs.listener.port
                }
            case .name:
                let ln = lhs.summary.displayName.lowercased()
                let rn = rhs.summary.displayName.lowercased()
                if ln != rn { return sortAscending ? ln < rn : ln > rn }
            case .pid:
                if lhs.summary.identity.pid != rhs.summary.identity.pid {
                    return sortAscending ? lhs.summary.identity.pid < rhs.summary.identity.pid : lhs.summary.identity.pid > rhs.summary.identity.pid
                }
            case .runtime:
                let ls = lhs.summary.identity.startTime
                let rs = rhs.summary.identity.startTime
                switch (ls, rs) {
                case (nil, nil): break
                case (nil, _): return false
                case (_, nil): return true
                case let (l?, r?):
                    if l != r { return sortAscending ? l < r : l > r }
                }
            }
            return lhs.listener.port < rhs.listener.port
        }
    }

    // MARK: - Batch marking

    func toggleMark(_ identity: ProcessIdentity) {
        if markedIdentities.contains(identity) {
            markedIdentities.remove(identity)
        } else {
            markedIdentities.insert(identity)
        }
    }

    func clearMarks() {
        markedIdentities.removeAll()
    }

    // MARK: - Stop flow (single safety state machine for every entry point)

    func requestStop(_ identities: [ProcessIdentity], mode: StopMode = .term) {
        guard !identities.isEmpty, busyStopIdentities.isDisjoint(with: identities) else { return }
        busyStopIdentities.formUnion(identities)
        Task { [weak self] in
            guard let self else { return }
            defer { self.busyStopIdentities.subtract(identities) }
            let preparation = await self.stopManager.prepare(
                identities,
                mode: mode,
                knownSummaries: self.snapshot?.summaries ?? []
            )
            guard !preparation.stoppable.isEmpty else {
                self.stopPreparation = preparation
                return
            }
            if self.needsConfirmation(preparation) {
                self.stopPreparation = preparation
            } else {
                await self.executePreparation(preparation)
            }
        }
    }

    private func needsConfirmation(_ preparation: StopPreparation) -> Bool {
        if preparation.mode == .kill { return true }
        if preparation.stoppable.count > 1 { return true }
        if preparation.stoppable.contains(where: { $0.listeners.count > 1 }) { return true }
        if preparation.stoppable.contains(where: { $0.category == .infrastructure }) { return true }
        return preferences.confirmDevStop
    }

    func confirmStop() {
        guard let preparation = stopPreparation else { return }
        let identities = preparation.stoppable.map(\.identity)
        guard busyStopIdentities.isDisjoint(with: identities) else { return }
        busyStopIdentities.formUnion(identities)
        stopPreparation = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.busyStopIdentities.subtract(identities) }
            await self.executePreparation(preparation)
        }
    }

    func cancelStop() {
        stopPreparation = nil
    }

    private func executePreparation(_ preparation: StopPreparation) async {
        let request = StopRequest(
            id: preparation.id,
            targets: preparation.stoppable.map(\.identity),
            expectedListeners: preparation.targets.flatMap(\.listeners),
            mode: preparation.mode
        )
        let results = await stopManager.execute(request)
        markedIdentities.subtract(request.targets)
        stopResultsSummary = StopResultsSummary(id: UUID(), results: results)
        let timedOut = results.filter { $0.code == .timeout }.map(\.targetIdentity)
        if !timedOut.isEmpty {
            forceOffer = ForceOffer(id: UUID(), identities: timedOut)
        }
        refresh()
    }

    func confirmForceStop() {
        guard let offer = forceOffer else { return }
        forceOffer = nil
        requestStop(offer.identities, mode: .kill)
    }

    func dismissForceOffer() {
        forceOffer = nil
    }

    func dismissStopResults() {
        stopResultsSummary = nil
    }

    var visibleListenerCount: Int {
        visibleSummaries.reduce(0) { $0 + $1.listenerIDs.count }
    }

    /// Project-view groups keyed by canonical project root (or process when
    /// no verified root exists). Same name in different roots never merges.
    var projectGroups: [(key: String, name: String, isGuess: Bool, summaries: [ProcessSummary])] {
        var order: [String] = []
        var map: [String: [ProcessSummary]] = [:]
        var names: [String: (name: String, isGuess: Bool)] = [:]
        for summary in visibleSummaries {
            let key = summary.projectKey ?? "pid:\(summary.identity.pid)"
            if map[key] == nil {
                order.append(key)
                names[key] = (summary.project?.displayName ?? summary.displayName, summary.project?.isGuess ?? false)
            }
            map[key, default: []].append(summary)
        }
        return order.map { key in
            (key: key, name: names[key]!.name, isGuess: names[key]!.isGuess, summaries: map[key]!)
        }
    }

    private func summaryMatches(_ summary: ProcessSummary, query: String) -> Bool {
        if summary.displayName.lowercased().contains(query) { return true }
        if summary.rawName.lowercased().contains(query) { return true }
        if let projectKey = summary.projectKey, projectKey.lowercased().contains(query) { return true }
        if String(summary.identity.pid).contains(query) { return true }
        return false
    }

    private func listenerMatches(_ listener: Listener, query: String) -> Bool {
        if String(listener.port).contains(query) { return true }
        if listener.bindAddress.lowercased().contains(query) { return true }
        return false
    }
}