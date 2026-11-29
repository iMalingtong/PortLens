import SwiftUI

/// On-demand inspector for the selected process. CPU/memory are sampled once
/// per selection; missing values render as "unavailable".
struct InspectorView: View {
    static let width: CGFloat = 300

    @Bindable var store: AppStore
    @State private var copied = false
    @State private var showAlias = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(summary?.displayName ?? "")
                    .font(.headline)
                    .lineLimit(1)
                if summary?.project?.isGuess == true {
                    Text("Guess")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
                }
                Spacer()
                if let summary {
                    KillButton(isRunning: store.busyStopIdentities.contains(summary.identity)) {
                        store.requestStop([summary.identity])
                    }
                }
                Button(action: { store.select(nil) }) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help(Text("Close"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    field("Process", summary?.rawName ?? "—")
                    field("PID", summary.map { String($0.identity.pid) } ?? "—")
                    field("Type", categoryText)
                    field("Parent PID", detail?.parentPID.map(String.init) ?? String(localized: "Unavailable"))
                    field("User", detail?.ownerName ?? String(localized: "Unavailable"))
                    field("Started", startedText)
                    field("Uptime", uptimeText)
                    field("CPU", cpuText)
                    field("Memory", memoryText)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Listeners")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(listeners) { listener in
                            Text("\(listener.bindAddress):\(listener.port)")
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    pathField("Working directory", detail?.cwd)
                    pathField("Executable", detail?.executablePath)
                    pathField("Command", detail?.redactedCommand)

                    Button(action: copyInfo) {
                        Label(copied ? "Copied" : "Copy info", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    Button(action: { showAlias = true }) {
                        Label("Modify alias", systemImage: "pencil")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showAlias) {
            if let summary {
                AliasSheet(store: store, summary: summary)
            }
        }
    }

    private var summary: ProcessSummary? {
        guard let identity = store.selectedIdentity else { return nil }
        return store.snapshot?.summaries.first { $0.identity == identity }
    }

    private var detail: ProcessDetail? { store.selectedDetail }

    private var listeners: [Listener] {
        guard let identity = store.selectedIdentity else { return [] }
        return store.listeners(for: identity)
    }

    private var categoryText: String {
        switch summary?.category {
        case .development: String(localized: "Development")
        case .infrastructure: String(localized: "Services")
        case .container: String(localized: "Containers")
        case .other: String(localized: "Other")
        case nil: "—"
        }
    }

    private var startedText: String {
        guard let start = detail?.startTime ?? summary?.identity.startTime else {
            return String(localized: "Unavailable")
        }
        return Date(timeIntervalSince1970: start).formatted(date: .abbreviated, time: .shortened)
    }

    private var uptimeText: String {
        guard let start = detail?.startTime ?? summary?.identity.startTime else {
            return String(localized: "Unavailable")
        }
        let interval = Date().timeIntervalSince1970 - start
        guard interval >= 0 else { return String(localized: "Unavailable") }
        return Duration.seconds(interval).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow))
    }

    private var cpuText: String {
        guard let percent = detail?.cpuPercent, let cores = detail?.coreCount, cores > 0 else {
            return String(localized: "Unavailable")
        }
        let machine = percent / Double(cores)
        return String(format: "%.1f%% / %.1f%%", percent, machine)
    }

    private var memoryText: String {
        guard let bytes = detail?.memoryBytes else { return String(localized: "Unavailable") }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    private func field(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LocalizedStringKey(title))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private func pathField(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LocalizedStringKey(title))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value ?? String(localized: "Unavailable"))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copyInfo() {
        guard let summary else { return }
        var lines = [
            summary.displayName,
            "PID \(summary.identity.pid)",
            listeners.map { "\($0.bindAddress):\($0.port)" }.joined(separator: ", "),
        ]
        if let cwd = detail?.cwd { lines.append(cwd) }
        if let command = detail?.redactedCommand { lines.append(command) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        copied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }
}