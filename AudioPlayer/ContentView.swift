import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @State private var showImporter = false
    /// Which picker `showImporter` opens: audio files to import, or the source folder.
    @State private var picker: PickerKind = .audio
    /// Tracks waiting for the delete confirmation (one from a swipe, or several from selection).
    @State private var tracksToDelete: [Track] = []
    /// Selection mode, started by long-pressing a track.
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []

    var body: some View {
        NavigationStack {
            trackList
                .background(Theme.background)
                .navigationTitle(isSelecting ? "\(selection.count) Selected" : "Library")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Theme.background, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                // Hidden shared backgrounds remove iOS's glass circles, so the
                // buttons are only as tall as their icons (≈ the "Library" text).
                .toolbar {
                    if isSelecting {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Cancel") { endSelecting() }
                        }
                        .sharedBackgroundVisibility(.hidden)
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(allVisibleSelected ? "Deselect All" : "Select All") { toggleSelectAll() }
                        }
                        .sharedBackgroundVisibility(.hidden)
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { tracksToDelete = selectedTracks } label: {
                                headerIcon("trash")
                            }
                            .tint(.red)
                            .disabled(selection.isEmpty)
                            .accessibilityLabel("Delete selected tracks")
                        }
                        .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) { sortMenu }
                            .sharedBackgroundVisibility(.hidden)
                        ToolbarItem(placement: .topBarTrailing) { folderButton }
                            .sharedBackgroundVisibility(.hidden)
                        ToolbarItem(placement: .topBarTrailing) { importButton }
                            .sharedBackgroundVisibility(.hidden)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if player.currentTrack != nil {
                        PlayerPanel()
                    }
                }
                // One picker for both buttons (SwiftUI handles only one per view).
                .fileImporter(
                    isPresented: $showImporter,
                    allowedContentTypes: picker == .folder ? [.folder] : AudioTypes.supported,
                    allowsMultipleSelection: picker == .audio
                ) { result in
                    guard case .success(let urls) = result else { return }
                    switch picker {
                    case .folder:
                        if let folder = urls.first { library.setSourceFolder(folder) }
                    case .audio:
                        Task { await library.importFiles(urls) }
                    }
                }
                .fileDialogDefaultDirectory(picker == .audio ? library.sourceFolder : nil)
        }
    }

    /// Chooses the folder the + button opens in.
    private var folderButton: some View {
        Button {
            picker = .folder
            showImporter = true
        } label: {
            headerIcon(library.sourceFolder == nil ? "folder" : "folder.fill")
        }
        .accessibilityLabel("Choose import folder")
        .accessibilityValue(library.sourceFolder?.lastPathComponent ?? "None")
    }

    /// Imports audio. Opens in the chosen folder if there is one; otherwise
    /// iOS opens wherever you last picked files from.
    private var importButton: some View {
        Button {
            picker = .audio
            showImporter = true
        } label: {
            headerIcon("plus")
        }
        .accessibilityLabel("Import audio files")
    }

    /// Icon sized to the "Library" title, with a larger invisible tap area.
    private func headerIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .regular))
            .frame(height: 22)
            .frame(minWidth: 32, minHeight: 32)
            .contentShape(Rectangle())
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $library.sortOrder) {
                ForEach(SortOrder.allCases) { order in
                    Text(order.label).tag(order)
                }
            }
        } label: {
            headerIcon("arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort")
    }

    @ViewBuilder
    private var trackList: some View {
        let tracks = library.visibleTracks
        if library.tracks.isEmpty || tracks.isEmpty {
            // Nothing to scroll, so the filter bar just sits on top.
            VStack(spacing: filterBarGap) {
                FilterBar()
                message(library.tracks.isEmpty ? "Tap + to import audio files" : "No tracks match this filter")
            }
        } else {
            List {
                // First row of the list, so it scrolls away under the Library bar.
                FilterBar()
                    .padding(.bottom, filterBarGap)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Theme.background)

                ForEach(tracks) { track in
                    let isSelected = selection.contains(track.id)
                    HStack(spacing: 12) {
                        if isSelecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? Theme.accent : Theme.secondaryText)
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        TrackRow(track: track, isCurrent: track.id == player.currentTrack?.id)
                    }
                    .contentShape(Rectangle())
                    // Tap: play (or select, in selection mode). Long press: start selecting.
                    .onTapGesture { rowTapped(track) }
                    .onLongPressGesture(minimumDuration: 0.4) { startSelecting(with: track) }
                    .accessibilityAddTraits(isSelecting && isSelected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction(named: "Select multiple") { startSelecting(with: track) }
                    .listRowInsets(EdgeInsets(top: trackRowPadding, leading: 16,
                                              bottom: trackRowPadding, trailing: 16))
                    .listRowBackground(Theme.surface)
                    .listRowSeparatorTint(Theme.background)
                    // The black divider only goes between tracks, not under the last one.
                    .listRowSeparator(track.id == tracks.last?.id ? .hidden : .automatic, edges: .bottom)
                    // Swipe left: delete (after confirmation). No destructive role,
                    // so the row doesn't animate away before the user confirms.
                    // Swipes are off while selecting.
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if !isSelecting {
                            Button { tracksToDelete = [track] } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                    }
                    // Swipe right: star / unstar
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        if !isSelecting {
                            Button { library.toggleStar(track) } label: {
                                Label(track.isStarred ? "Unstar" : "Star",
                                      systemImage: track.isStarred ? "star.slash" : "star.fill")
                            }
                            .tint(Theme.accent)
                        }
                    }
                }
            }
            .listStyle(.plain)
            // Lets rows be shorter than iOS's default 44-point minimum.
            .environment(\.defaultMinListRowHeight, 0)
            .scrollContentBackground(.hidden)
            .sensoryFeedback(.impact(weight: .medium), trigger: isSelecting) { _, started in started }
            .alert(
                deleteTitle,
                isPresented: Binding(
                    get: { !tracksToDelete.isEmpty },
                    set: { if !$0 { tracksToDelete = [] } }
                )
            ) {
                Button("Delete", role: .destructive) { deleteConfirmed() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(tracksToDelete.count == 1
                     ? "The audio file will be removed from the app. This can't be undone."
                     : "The audio files will be removed from the app. This can't be undone.")
            }
        }
    }

    // MARK: - Selection

    private func rowTapped(_ track: Track) {
        if isSelecting {
            if selection.contains(track.id) { selection.remove(track.id) } else { selection.insert(track.id) }
        } else {
            player.select(track)
        }
    }

    private func startSelecting(with track: Track) {
        guard !isSelecting else { rowTapped(track); return }
        withAnimation(.snappy) {
            selection = [track.id]
            isSelecting = true
        }
    }

    private func endSelecting() {
        withAnimation(.snappy) {
            isSelecting = false
            selection = []
        }
    }

    private var allVisibleSelected: Bool {
        let visible = Set(library.visibleTracks.map(\.id))
        return !visible.isEmpty && visible.isSubset(of: selection)
    }

    private func toggleSelectAll() {
        selection = allVisibleSelected ? [] : Set(library.visibleTracks.map(\.id))
    }

    private var selectedTracks: [Track] {
        library.visibleTracks.filter { selection.contains($0.id) }
    }

    // MARK: - Delete

    private var deleteTitle: String {
        if tracksToDelete.count == 1, let track = tracksToDelete.first {
            return "Delete \"\(track.title)\"?"
        }
        return "Delete \(tracksToDelete.count) Tracks?"
    }

    private func deleteConfirmed() {
        for track in tracksToDelete {
            player.trackDeleted(track.id)
            library.delete(track)
        }
        tracksToDelete = []
        if isSelecting { endSelecting() }
    }

    /// Space above and below each track's text, inside its green box.
    private let trackRowPadding: CGFloat = 13

    /// Space between the filter bar and the first track.
    private let filterBarGap: CGFloat = 5

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum PickerKind {
    case audio, folder
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                // Scrolls once to show the full title when this track is selected.
                MarqueeText(text: track.title, isActive: isCurrent)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.text)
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
        .contentShape(Rectangle())
    }
}

/// One line of text that, when `isActive` turns on and the text doesn't fit,
/// scrolls left once to reveal the end, pauses, then slides back to the start.
/// The rest of the time it's a normal truncated ("…") line.
struct MarqueeText: View {
    let text: String
    let isActive: Bool

    /// Scroll speed in points per second.
    private let speed: CGFloat = 40
    @State private var visibleWidth: CGFloat = 0
    @State private var fullWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var isScrolling = false
    /// Bumped each time selection changes; 0 means "never", so nothing
    /// scrolls on launch or when the row scrolls back into view.
    @State private var runID = 0

    var body: some View {
        Text(text)
            .lineLimit(1)
            .opacity(isScrolling ? 0 : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { visibleWidth = $0 }
            .overlay(alignment: .leading) {
                // Full-length copy that slides; clipped to the truncated line's width.
                Text(text)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullWidth = $0 }
                    .offset(x: offset)
                    .frame(width: visibleWidth, alignment: .leading)
                    .clipped()
                    .opacity(isScrolling ? 1 : 0)
                    .accessibilityHidden(true)
            }
            // Any change restarts the task: selecting starts a scroll, deselecting cancels one.
            .onChange(of: isActive) { runID += 1 }
            .task(id: runID) {
                guard runID > 0, isActive else { return }
                await scrollOnce()
            }
    }

    private func scrollOnce() async {
        offset = 0
        let overflow = fullWidth - visibleWidth
        guard overflow > 1 else { return }   // fits already: nothing to show
        let duration = Double(overflow / speed)
        isScrolling = true
        defer { isScrolling = false; offset = 0 }

        try? await Task.sleep(for: .seconds(0.6))
        guard !Task.isCancelled else { return }
        withAnimation(.linear(duration: duration)) { offset = -overflow }

        try? await Task.sleep(for: .seconds(duration + 1.2))   // scroll, then hold on the end
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.4)) { offset = 0 }
        try? await Task.sleep(for: .seconds(0.4))
    }
}
