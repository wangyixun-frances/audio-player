import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @State private var showImporter = false
    @State private var trackToDelete: Track?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                FilterBar()
                trackList
            }
            .background(Theme.background)
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { sortMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showImporter = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Import audio files")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if player.currentTrack != nil {
                    PlayerPanel()
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: AudioTypes.supported,
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    Task { await library.importFiles(urls) }
                }
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $library.sortOrder) {
                ForEach(SortOrder.allCases) { order in
                    Text(order.label).tag(order)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort")
    }

    @ViewBuilder
    private var trackList: some View {
        let tracks = library.visibleTracks
        if library.tracks.isEmpty {
            message("Tap + to import audio files")
        } else if tracks.isEmpty {
            message("No tracks match this filter")
        } else {
            List(tracks) { track in
                Button { player.select(track) } label: {
                    TrackRow(track: track, isCurrent: track.id == player.currentTrack?.id)
                }
                .buttonStyle(.plain)
                .listRowBackground(Theme.surface)
                .listRowSeparatorTint(Theme.background)
                // Swipe left: delete (after confirmation). No destructive role,
                // so the row doesn't animate away before the user confirms.
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button { trackToDelete = track } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(.red)
                }
                // Swipe right: star / unstar
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button { library.toggleStar(track) } label: {
                        Label(track.isStarred ? "Unstar" : "Star",
                              systemImage: track.isStarred ? "star.slash" : "star.fill")
                    }
                    .tint(Theme.accent)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .alert(
                "Delete \"\(trackToDelete?.title ?? "")\"?",
                isPresented: Binding(
                    get: { trackToDelete != nil },
                    set: { if !$0 { trackToDelete = nil } }
                ),
                presenting: trackToDelete
            ) { track in
                Button("Delete", role: .destructive) {
                    player.trackDeleted(track.id)
                    library.delete(track)
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The audio file will be removed from the app. This can't be undone.")
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.text)
                    .lineLimit(1)
                if let author = track.author {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if track.isStarred {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel("Starred")
            }
            Text(formatTime(track.duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
