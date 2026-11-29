import SwiftUI

/// Compact menu bar panel: fixed header / controls / footer, scrolling list.
struct MenuBarPanelView: View {
    @Bindable var store: AppStore
    let onOpenMainWindow: () -> Void
    let onOpenSettings: () -> Void
    let onClosePopover: () -> Void

    @FocusState private var searchFocused: Bool
    @FocusState private var resultsFocused: Bool
    @State private var keyboardSelection: ProcessIdentity?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            controls
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            Divider()
            listArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let summary = selectedSummary {
                Divider()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(summary.displayName)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text("PID \(summary.identity.pid) · \(store.listeners(for: summary.identity).map { String($0.port) }.joined(separator: ", "))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(action: { store.select(nil) }) {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
            Divider()
            footer
        }
        .frame(width: 400)
        .frame(maxHeight: 540)
        .sheet(item: $store.stopPreparation) { preparation in
            StopConfirmationSheet(store: store, preparation: preparation)
        }
        .alert(item: $store.stopResultsSummary) { summary in
            Alert(
                title: Text("Stop results"),
                message: Text(summary.results.map { "PID \($0.targetIdentity.pid): \($0.code.localizedTitle)" }.joined(separator: "\n")),
                dismissButton: .default(Text("OK")) { store.dismissStopResults() }
            )
        }
        .alert(item: $store.forceOffer) { _ in
            Alert(
                title: Text("Force terminate?"),
                message: Text("The process did not exit after SIGTERM. Force termination sends SIGKILL and cannot be undone."),
                primaryButton: .destructive(Text("Force terminate")) { store.confirmForceStop() },
                secondaryButton: .cancel(Text("Cancel")) { store.dismissForceOffer() }
            )
        }
        .onExitCommand {
            if selectedSummary != nil {
                store.select(nil)
            } else {
                onClosePopover()
            }
        }
        .onChange(of: resultsFocused) {
            if !resultsFocused { keyboardSelection = nil }
        }
        .onChange(of: store.searchFocusTick) {
            searchFocused = true
        }
        .background {
            // Cmd+F focuses search without hijacking system shortcuts.
            Button("") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("PortLens")
                .font(.headline)
            Spacer()
            Button(action: { store.refresh() }) {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(Text("Refresh"))
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help(Text("Settings"))
            Button(action: onClosePopover) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help(Text("Close"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            TextField("Search ports, projects, or PID", text: $store.searchText)
                .textFieldStyle(.roundedBorder)
                .font(.body)
                .focused($searchFocused)
                .onSubmit {
                    guard let first = keyboardRows.first else { return }
                    store.select(first.identity)
                    resultsFocused = true
                }

            HStack(spacing: 12) {
                Picker("View mode", selection: $store.viewMode) {
                    ForEach(ViewMode.allCases) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity)

                Picker("Service category", selection: $store.filter) {
                    ForEach(ServiceFilter.allCases) { filter in
                        Text(filter.localizedTitle).tag(filter)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder
    private var listArea: some View {
        if store.filter == .favorites {
            FavoritesView(store: store, compact: true)
        } else if store.snapshot == nil {
            ContentUnavailableView(
                "No scan results yet",
                systemImage: "network",
                description: Text(store.scanState == .unavailable ? "Scan engine not ready" : "Not scanned yet")
            )
        } else if store.visibleSummaries.isEmpty {
            ContentUnavailableView("No matching listeners", systemImage: "magnifyingglass")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if store.viewMode == .port {
                            ForEach(store.sortedPortRows()) { row in
                                ListenerRowView(
                                    summary: row.summary,
                                    listener: row.listener,
                                    compact: true,
                                    isSelected: (keyboardSelection ?? store.selectedIdentity) == row.summary.identity,
                                    onSelect: { showDetails(for: row.summary.identity) },
                                    isStopping: store.busyStopIdentities.contains(row.summary.identity),
                                    onStop: { store.requestStop([row.summary.identity]) },
                                    isFavorite: store.isFavorite(row.listener.port),
                                    onToggleFavorite: { store.toggleFavorite(row.listener.port) }
                                )
                                .portLensRowMenu(store: store, summary: row.summary, listener: row.listener)
                                .id(row.listener.id)
                                Divider().padding(.leading, 14)
                            }
                        } else {
                            ForEach(store.projectGroups, id: \.key) { group in
                                HStack(spacing: 6) {
                                    Text(group.name)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    if group.isGuess {
                                        Text("Guess")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("\(group.summaries.reduce(0) { $0 + $1.listenerIDs.count }) listeners")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                                .background(Color(nsColor: .controlBackgroundColor))
                                ForEach(group.summaries) { summary in
                                    ForEach(store.listeners(for: summary.identity)) { listener in
                                        ListenerRowView(
                                            summary: summary,
                                            listener: listener,
                                            compact: true,
                                            isSelected: (keyboardSelection ?? store.selectedIdentity) == summary.identity,
                                            onSelect: { showDetails(for: summary.identity) },
                                            isStopping: store.busyStopIdentities.contains(summary.identity),
                                            onStop: { store.requestStop([summary.identity]) },
                                            isFavorite: store.isFavorite(listener.port),
                                            onToggleFavorite: { store.toggleFavorite(listener.port) }
                                        )
                                        .portLensRowMenu(store: store, summary: summary, listener: listener)
                                        .id(listener.id)
                                    }
                                }
                            }
                        }
                    }
                }
                .focusable()
                .focused($resultsFocused)
                .onKeyPress(keys: [.upArrow, .downArrow, .return]) { press in
                    let rows = keyboardRows
                    guard !rows.isEmpty else { return .ignored }
                    let current = keyboardSelection ?? store.selectedIdentity
                    let index = rows.firstIndex { $0.identity == current }
                    if press.key == .return {
                        showDetails(for: rows[index ?? 0].identity)
                    } else {
                        let step = press.key == .upArrow ? -1 : 1
                        let next = index.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
                        keyboardSelection = rows[next].identity
                        proxy.scrollTo(rows[next].id)
                    }
                    return .handled
                }
            }
        }
    }

    private var keyboardRows: [Listener] {
        guard store.filter != .favorites else { return [] }
        let listeners = store.viewMode == .port
            ? store.sortedPortRows().map(\.listener)
            : store.projectGroups.flatMap { group in
                group.summaries.flatMap { store.listeners(for: $0.identity) }
            }
        var seen: Set<ProcessIdentity> = []
        return listeners.filter { seen.insert($0.identity).inserted }
    }

    private func showDetails(for identity: ProcessIdentity) {
        keyboardSelection = nil
        store.select(identity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(freshnessText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("Open Manager Window", action: onOpenMainWindow)
                .buttonStyle(.borderless)
                .font(.caption.weight(.semibold))
            Menu {
                Button("Quit PortLens") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "power")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(Text("Quit PortLens"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var selectedSummary: ProcessSummary? {
        guard let identity = store.selectedIdentity else { return nil }
        return store.snapshot?.summaries.first { $0.identity == identity }
    }

    private var freshnessText: String {
        guard let snapshot = store.snapshot else {
            return String(localized: "Not scanned yet")
        }
        var text = snapshot.timestamp.formatted(.relative(presentation: .named))
        if store.scanState == .failed {
            text += " · " + String(localized: "Results may be stale")
        } else if snapshot.coverage == .partial {
            text += " · " + String(localized: "Partial results")
        }
        return text
    }
}
