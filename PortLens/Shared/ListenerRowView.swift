import SwiftUI

/// One listener row shared by the menu bar panel and the manager window.
struct ListenerRowView: View {
    let summary: ProcessSummary
    let listener: Listener
    var compact: Bool = false
    var isSelected: Bool = false
    var onSelect: () -> Void = {}
    var isStopping = false
    var onStop: (() -> Void)? = nil
    var isFavorite: Bool = false
    var onToggleFavorite: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let onToggleFavorite {
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help(Text(isFavorite ? "Remove favorite" : "Favorite"))
            }
            Text(String(listener.port))
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .frame(minWidth: 48, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(summary.displayName)
                    .font(.system(size: compact ? 12 : 13, weight: .semibold))
                    .lineLimit(1)
                Text("\(summary.rawName) · PID \(summary.identity.pid)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(listener.bindAddress)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let onStop {
                KillButton(isRunning: isStopping, action: onStop)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, compact ? 5 : 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .accessibilityElement(children: .contain)
    }
}

/// Flattened port-view row model for the native Table.
struct PortRow: Identifiable {
    let id: UUID
    let summary: ProcessSummary
    let listener: Listener
}

enum ListRows {
    static func portRows(_ summaries: [ProcessSummary], listeners: (ProcessIdentity) -> [Listener]) -> [PortRow] {
        summaries.flatMap { summary in
            listeners(summary.identity).map { PortRow(id: $0.id, summary: summary, listener: $0) }
        }
    }
}