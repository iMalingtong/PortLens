import SwiftUI

/// Full manager window content. Shares the same store (and therefore the same
/// scan state) as the menu bar panel.
struct MainWindowView: View {
    @Bindable var store: AppStore
    @FocusState private var searchFocused: Bool
    @State private var contentWidth: CGFloat = 880

    private var showSecondaryColumns: Bool {
        let inspectorWidth: CGFloat = store.selectedIdentity == nil ? 0 : InspectorView.width + 1
        return contentWidth - inspectorWidth >= 700
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controlsBar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                if !store.markedIdentities.isEmpty {
                    HStack(spacing: 10) {
                        Text("Selected \(store.markedIdentities.count) processes")
                            .font(.caption)
                        Button(role: .destructive) {
                            store.requestStop(Array(store.markedIdentities))
                        } label: {
                            Label {
                                Text("Batch stop")
                            } icon: {
                                Image("KillIcon")
                                    .resizable()
                                    .frame(width: 18, height: 18)
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(!store.busyStopIdentities.isDisjoint(with: store.markedIdentities))
                        Button("Clear") { store.clearMarks() }
                            .buttonStyle(.borderless)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Color(nsColor: .controlBackgroundColor))
                }
                Divider()
                HStack(spacing: 0) {
                    listArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if store.selectedIdentity != nil {
                        Divider()
                        InspectorView(store: store)
                    }
                }
                Divider()
                footer
            }
            .navigationTitle("PortLens")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: { store.refresh() }) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help(Text("Refresh"))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: openSettings) {
                        Image(systemName: "gearshape")
                    }
                    .help(Text("Settings"))
                }
            }
        }
        .frame(minWidth: 650, idealWidth: 880, minHeight: 420, idealHeight: 560)
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { contentWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, new in contentWidth = new }
            }
        )
        .onExitCommand { store.select(nil) }
        .onMoveCommand { direction in
            let ids = store.visibleSummaries.map(\.identity)
            guard !ids.isEmpty else { return }
            let current = store.selectedIdentity.flatMap { ids.firstIndex(of: $0) } ?? -1
            let next: Int
            switch direction {
            case .up: next = max(0, current - 1)
            case .down: next = min(ids.count - 1, current + 1)
            default: return
            }
            store.select(ids[next])
        }
        .onKeyPress(.return) {
            if let selected = store.selectedIdentity {
                store.select(selected)
            } else if let first = store.visibleSummaries.first {
                store.select(first.identity)
            }
            return .handled
        }
        .sheet(item: $store.stopPreparation) { preparation in
            StopConfirmationSheet(store: store, preparation: preparation)
        }
        .alert(item: $store.stopResultsSummary) { summary in
            Alert(
                title: Text("Stop results"),
                message: Text(summary.results.map { result in
                    var line = "PID \(result.targetIdentity.pid): \(result.code.localizedTitle)"
                    if !result.newOwners.isEmpty {
                        line += " (" + result.newOwners.map { "PID \($0.pid)" }.joined(separator: ", ") + ")"
                    }
                    return line
                }.joined(separator: "\n")),
                dismissButton: .default(Text("OK")) { store.dismissStopResults() }
            )
        }
        .alert(item: $store.forceOffer) { offer in
            Alert(
                title: Text("Force terminate?"),
                message: Text("The process did not exit after SIGTERM. Force termination sends SIGKILL and cannot be undone."),
                primaryButton: .destructive(Text("Force terminate")) { store.confirmForceStop() },
                secondaryButton: .cancel(Text("Cancel")) { store.dismissForceOffer() }
            )
        }
        .background {
            Button("") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            TextField("Search ports, projects, or PID", text: $store.searchText)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .frame(maxWidth: 260)

            Picker("", selection: $store.viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Text(mode.localizedTitle).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Picker("", selection: $store.filter) {
                ForEach(ServiceFilter.allCases) { filter in
                    Text(filter.localizedTitle).tag(filter)
                }
            }
            .labelsHidden()
            .fixedSize()

            Picker("", selection: $store.sortKey) {
                ForEach(SortKey.allCases) { key in
                    Text(key.localizedTitle).tag(key)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help(Text("Sort"))

            Button(action: { store.sortAscending.toggle() }) {
                Image(systemName: store.sortAscending ? "arrow.up" : "arrow.down")
            }
            .buttonStyle(.borderless)
            .help(Text("Sort"))

            Spacer()

            Text(summaryText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var listArea: some View {
        if store.filter == .favorites {
            FavoritesView(store: store)
        } else if store.snapshot == nil {
            emptyScanView
        } else if store.visibleSummaries.isEmpty {
            emptyMatchView
        } else if store.viewMode == .port {
            portTable
        } else {
            projectList
        }
    }

    private var emptyScanView: some View {
        ContentUnavailableView(
            "No scan results yet",
            systemImage: "network",
            description: Text(store.scanState == .unavailable ? "Scan engine not ready" : "Not scanned yet")
        )
    }

    private var emptyMatchView: some View {
        ContentUnavailableView("No matching listeners", systemImage: "magnifyingglass")
    }

    @ViewBuilder
    private var portTable: some View {
        if showSecondaryColumns {
            Table(store.sortedPortRows()) {
                TableColumn("") { row in markCell(row) }
                    .width(28)
                TableColumn("Port") { row in portCell(row) }
                    .width(min: 80, ideal: 90, max: 110)
                TableColumn("Process") { row in processCell(row) }
                TableColumn("PID") { row in pidCell(row) }
                    .width(min: 60, ideal: 80, max: 100)
                TableColumn("Address") { row in addressCell(row) }
                TableColumn("Actions") { row in actionsCell(row) }
                    .width(min: 50, ideal: 60, max: 80)
            }
        } else {
            Table(store.sortedPortRows()) {
                TableColumn("") { row in markCell(row) }
                    .width(28)
                TableColumn("Port") { row in portCell(row) }
                    .width(min: 80, ideal: 90, max: 110)
                TableColumn("Process") { row in processCell(row) }
                TableColumn("Actions") { row in actionsCell(row) }
                    .width(min: 50, ideal: 60, max: 80)
            }
        }
    }

    private var projectList: some View {
        List {
            ForEach(store.projectGroups, id: \.key) { group in
                Section {
                    ForEach(group.summaries) { summary in
                        ForEach(store.listeners(for: summary.identity)) { listener in
                            ListenerRowView(
                                summary: summary,
                                listener: listener,
                                isSelected: store.selectedIdentity == summary.identity,
                                onSelect: { store.select(summary.identity) },
                                isStopping: store.busyStopIdentities.contains(summary.identity),
                                onStop: { store.requestStop([summary.identity]) },
                                isFavorite: store.isFavorite(listener.port),
                                onToggleFavorite: { store.toggleFavorite(listener.port) }
                            )
                            .portLensRowMenu(store: store, summary: summary, listener: listener)
                            .listRowInsets(EdgeInsets())
                        }
                    }
                } header: {
                    groupHeader(group)
                }
            }
        }
        .listStyle(.inset)
    }

    private func groupHeader(_ group: (key: String, name: String, isGuess: Bool, summaries: [ProcessSummary])) -> some View {
        HStack(spacing: 6) {
            Text(group.name).lineLimit(1)
            if group.isGuess {
                Text("Guess")
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
            }
            Spacer()
            Text("\(group.summaries.reduce(0) { $0 + $1.listenerIDs.count }) listeners")
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.semibold))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.secondary)
                .frame(width: 6, height: 6)
            Text(coverageText)
            Spacer()
            Text("Local only · TCP listeners")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Table cells (kept small so the Table builder type-checks fast)

    private func markCell(_ row: PortRow) -> some View {
        Button(action: { store.toggleMark(row.summary.identity) }) {
            Image(systemName: store.markedIdentities.contains(row.summary.identity) ? "checkmark.square.fill" : "square")
        }
        .buttonStyle(.borderless)
    }

    private func portCell(_ row: PortRow) -> some View {
        HStack(spacing: 4) {
            Button(action: { store.toggleFavorite(row.listener.port) }) {
                Image(systemName: store.isFavorite(row.listener.port) ? "star.fill" : "star")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            Text(String(row.listener.port))
                .font(.system(.body, design: .monospaced))
        }
    }

    private func processCell(_ row: PortRow) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(row.summary.displayName).lineLimit(1)
            Text(row.summary.rawName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { store.select(row.summary.identity) }
        .portLensRowMenu(store: store, summary: row.summary, listener: row.listener)
    }

    private func pidCell(_ row: PortRow) -> some View {
        Text(String(row.summary.identity.pid))
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(.secondary)
    }

    private func addressCell(_ row: PortRow) -> some View {
        Text("\(row.listener.addressFamily == .ipv6 ? "IPv6" : "IPv4") \(row.listener.bindAddress)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func actionsCell(_ row: PortRow) -> some View {
        KillButton(isRunning: store.busyStopIdentities.contains(row.summary.identity)) {
            store.requestStop([row.summary.identity])
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var summaryText: String {
        guard let snapshot = store.snapshot else {
            return String(localized: "Not scanned yet")
        }
        return String(localized: "\(snapshot.listeners.count) ports · \(snapshot.summaries.count) processes")
    }

    private var coverageText: String {
        guard let snapshot = store.snapshot else {
            return String(localized: "Not scanned yet")
        }
        var base = String(localized: "Visible listening ports")
        if store.scanState == .failed {
            base += " · " + String(localized: "Results may be stale")
        } else if snapshot.coverage == .partial {
            base += " · " + String(localized: "Partial results")
        }
        return base
    }

    private func openSettings() {
        // The coordinator owns the singleton settings window; route through
        // the app delegate's coordinator via the shared notification.
        NotificationCenter.default.post(name: .portLensOpenSettings, object: nil)
    }
}

extension Notification.Name {
    static let portLensOpenSettings = Notification.Name("PortLensOpenSettings")
}