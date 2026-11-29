import SwiftUI

/// Shared right-click actions for listener rows in both interfaces.
extension View {
    func portLensRowMenu(store: AppStore, summary: ProcessSummary, listener: Listener?) -> some View {
        contextMenu {
            if let listener {
                Button("Copy port") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(String(listener.port), forType: .string)
                }
            }
            Button("Copy PID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(summary.identity.pid), forType: .string)
            }
            Button("Copy project path") {
                let path = summary.project?.modulePath ?? summary.project?.canonicalRoot
                if let path {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
            }
            .disabled(summary.project?.modulePath == nil && summary.project?.canonicalRoot == nil)
            Button("Copy command") {
                let pid = summary.identity.pid
                Task {
                    let command = ProcessInspector().commandLine(pid: pid).map(CommandRedactor.redact)
                    if let command {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                }
            }
            Divider()
            Button(store.isFavorite(listener?.port ?? 0) ? "Remove favorite" : "Favorite") {
                if let listener {
                    store.toggleFavorite(listener.port)
                }
            }
            .disabled(listener == nil)
            Button("Details") {
                store.select(summary.identity)
            }
            Button("Stop", role: .destructive) {
                store.requestStop([summary.identity])
            }
        }
    }
}

/// Confirmation sheet listing every known affected port and protection reason.
struct StopConfirmationSheet: View {
    @Bindable var store: AppStore
    let preparation: StopPreparation

    @State private var targetListHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("Stopping a process releases all of its listening ports and drops active connections.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if preparation.coverage != .userVisible {
                Label(
                    "Verification scan coverage is incomplete; unknown owners may exist.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(preparation.targets) { target in
                        if target.id != preparation.targets.first?.id {
                            Divider()
                        }
                        targetDetails(target)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                    targetListHeight = $0
                }
            }
            .frame(height: min(targetListHeight > 0 ? targetListHeight : 80, 240))
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { store.cancelStop() }
                    .keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    store.confirmStop()
                } label: {
                    Text(preparation.mode == .kill ? "Force terminate" : "Stop")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(preparation.stoppable.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 440)
    }

    private func targetDetails(_ target: StopPreparation.Target) -> some View {
        let ports = Set(target.listeners.map(\.port)).sorted().map { String($0) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if preparation.targets.count > 1 {
                    Text(target.displayName)
                        .font(.body.weight(.semibold))
                    Spacer(minLength: 0)
                }
                Text("PID \(String(target.identity.pid))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if !ports.isEmpty {
                Text("Listeners")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(ports.joined(separator: ", "))
                    .font(.body.monospacedDigit().weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            ForEach(target.protectionReasons, id: \.self) { reason in
                Label(LocalizedStringKey(reason), systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private var title: String {
        if preparation.targets.count == 1, let first = preparation.targets.first {
            return String(localized: "Stop \(first.displayName)?")
        }
        return String(localized: "Stop \(preparation.targets.count) processes?")
    }
}

/// Localized description of a stop result code.
extension StopResultCode {
    var localizedTitle: String {
        switch self {
        case .success: String(localized: "Stopped")
        case .permissionDenied: String(localized: "Permission denied")
        case .alreadyExited: String(localized: "Already exited")
        case .identityChanged: String(localized: "Identity changed")
        case .timeout: String(localized: "Did not exit in time")
        case .reoccupied: String(localized: "Port reoccupied")
        case .protectedProcess: String(localized: "Protected")
        case .busy: String(localized: "Busy")
        case .unknown: String(localized: "Could not confirm port release")
        }
    }
}