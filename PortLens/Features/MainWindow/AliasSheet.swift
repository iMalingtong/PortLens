import SwiftUI

/// Alias / group override editor. Persisted only for verifiable project or
/// module paths; otherwise the alias is session-scoped.
struct AliasSheet: View {
    @Bindable var store: AppStore
    let summary: ProcessSummary
    @Environment(\.dismiss) private var dismiss
    @State private var nameText = ""
    @State private var groupText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Modify alias").font(.headline)
            TextField("Display name (empty restores auto)", text: $nameText)
                .textFieldStyle(.roundedBorder)
            TextField("Group override (optional)", text: $groupText)
                .textFieldStyle(.roundedBorder)
            if store.stableKey(for: summary) == nil {
                Text("This process has no verifiable path; the alias applies to this session only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    store.setAlias(for: summary, displayName: nameText, groupOverride: groupText)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            let rule = store.alias(for: summary)
            nameText = rule?.displayName ?? store.sessionAliases[summary.identity] ?? ""
            groupText = rule?.groupOverride ?? ""
        }
    }
}