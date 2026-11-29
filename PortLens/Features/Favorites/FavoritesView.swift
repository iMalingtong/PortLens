import SwiftUI

/// Favorites list shared by both interfaces. Idle favorites stay visible and
/// report "no listener found" rather than claiming the port is free.
struct FavoritesView: View {
    @Bindable var store: AppStore
    var compact: Bool = false
    @State private var showAdd = false
    @State private var editingPort: UInt16?

    var body: some View {
        VStack(spacing: 0) {
            if store.favorites.isEmpty {
                ContentUnavailableView("No favorites yet", systemImage: "star")
            } else if compact {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.sortedFavorites) { favorite in
                            row(favorite)
                            Divider().padding(.leading, 14)
                        }
                    }
                }
            } else {
                List {
                    ForEach(store.sortedFavorites) { favorite in
                        row(favorite)
                            .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                    }
                    .onMove { source, destination in
                        store.moveFavorites(from: source, to: destination)
                    }
                }
                .listStyle(.inset)
            }
            Divider()
            Button(action: { showAdd = true }) {
                Label("Add favorite port", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $showAdd) {
            AddFavoriteSheet(store: store)
        }
        .sheet(item: $editingPort) { port in
            RenameFavoriteSheet(store: store, port: port)
        }
    }

    private func row(_ favorite: FavoritePort) -> some View {
        HStack(spacing: 10) {
            Text(String(favorite.port))
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .frame(minWidth: 48, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(favorite.label ?? String(localized: "Unnamed"))
                    .font(.system(size: compact ? 12 : 13, weight: .semibold))
                    .lineLimit(1)
                Text(statusText(favorite.port))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if case .occupied(let owners) = store.favoriteStatus(favorite.port) {
                Button("Stop", role: .destructive) {
                    store.requestStop(owners.map(\.identity))
                }
                .buttonStyle(.borderless)
            }
            Button(action: { editingPort = favorite.port }) {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help(Text("Edit name"))
            Button(action: { store.removeFavorite(favorite.port) }) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help(Text("Remove favorite"))
        }
        .padding(.vertical, compact ? 5 : 2)
        .padding(.horizontal, compact ? 14 : 0)
    }

    private func statusText(_ port: UInt16) -> String {
        switch store.favoriteStatus(port) {
        case .occupied(let owners):
            return owners.map(\.displayName).joined(separator: ", ")
        case .noListenerFound:
            return String(localized: "No listener found")
        case .unknown:
            return String(localized: "Unknown")
        }
    }
}

extension UInt16: @retroactive Identifiable {
    public var id: UInt16 { self }
}

struct AddFavoriteSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var portText = ""
    @State private var nameText = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add favorite port").font(.headline)
            TextField("Port (1–65535)", text: $portText)
                .textFieldStyle(.roundedBorder)
            TextField("Name (optional)", text: $nameText)
                .textFieldStyle(.roundedBorder)
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add") {
                    guard let port = UInt16(portText), store.addFavorite(port: port, label: nameText) else {
                        error = String(localized: "Enter a valid port (1–65535) that is not already favorited.")
                        return
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}

struct RenameFavoriteSheet: View {
    @Bindable var store: AppStore
    let port: UInt16
    @Environment(\.dismiss) private var dismiss
    @State private var nameText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit name").font(.headline)
            TextField("Name (optional)", text: $nameText)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    store.renameFavorite(port, label: nameText)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            nameText = store.favorites.first { $0.port == port }?.label ?? ""
        }
    }
}