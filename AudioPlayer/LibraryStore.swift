import AVFoundation
import Foundation
import UniformTypeIdentifiers

enum SortOrder: String, CaseIterable, Identifiable {
    case name
    case importDate

    var id: Self { self }

    var label: String {
        switch self {
        case .name: return "Name"
        case .importDate: return "Import date (newest first)"
        }
    }
}

enum AudioTypes {
    /// mp3, m4a, aac and wav.
    static let supported: [UTType] = {
        var types: [UTType] = [.mp3, .mpeg4Audio, .wav]
        for identifier in ["com.apple.m4a-audio", "public.aac-audio"] {
            if let type = UTType(identifier) { types.append(type) }
        }
        if let aac = UTType(filenameExtension: "aac") { types.append(aac) }
        return types
    }()
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published var sortOrder: SortOrder = .name
    @Published var showStarredOnly = false
    /// nil means "All authors".
    @Published var authorFilter: String?
    /// Folder the import picker opens in. Chosen with the folder button; nil until then.
    @Published private(set) var sourceFolder: URL?
    private let sourceFolderKey = "importSourceFolderBookmark"

    /// Documents/All-Audios: where imported files are copied.
    let audioFolder: URL
    private let libraryFile: URL

    init() {
        let fm = FileManager.default
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        audioFolder = documents.appendingPathComponent("All-Audios", isDirectory: true)
        libraryFile = support.appendingPathComponent("library.json")
        try? fm.createDirectory(at: audioFolder, withIntermediateDirectories: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        load()
        restoreSourceFolder()
    }

    // MARK: - Derived lists

    /// Authors found in the imported tracks' metadata. Empty until tracks with an author are imported.
    var authors: [String] {
        Array(Set(tracks.compactMap(\.author)))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Tracks after applying the filters and sort order. Previous/next follow this order.
    var visibleTracks: [Track] {
        var result = tracks
        if showStarredOnly { result = result.filter(\.isStarred) }
        if let author = authorFilter { result = result.filter { $0.author == author } }
        switch sortOrder {
        case .name:
            result.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .importDate:
            result.sort { $0.importDate > $1.importDate }
        }
        return result
    }

    func track(withID id: UUID) -> Track? {
        tracks.first { $0.id == id }
    }

    func fileURL(for track: Track) -> URL {
        audioFolder.appendingPathComponent(track.fileName)
    }

    // MARK: - Import source folder

    /// Remembers the folder (as a bookmark, so access survives relaunches).
    func setSourceFolder(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData() else { return }
        UserDefaults.standard.set(bookmark, forKey: sourceFolderKey)
        sourceFolder?.stopAccessingSecurityScopedResource()
        sourceFolder = url
        _ = url.startAccessingSecurityScopedResource()
    }

    private func restoreSourceFolder() {
        guard let bookmark = UserDefaults.standard.data(forKey: sourceFolderKey) else { return }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else {
            // Folder was deleted or is no longer reachable: forget it.
            UserDefaults.standard.removeObject(forKey: sourceFolderKey)
            return
        }
        // Kept open while the app runs so the picker can start there.
        _ = url.startAccessingSecurityScopedResource()
        sourceFolder = url
        if isStale, let fresh = try? url.bookmarkData() {
            UserDefaults.standard.set(fresh, forKey: sourceFolderKey)
        }
    }

    // MARK: - Import

    func importFiles(_ urls: [URL]) async {
        for url in urls {
            guard let destination = copyIntoLibrary(url) else { continue }
            let info = await Self.readMetadata(from: destination)
            tracks.append(Track(
                id: UUID(),
                fileName: destination.lastPathComponent,
                title: info.title ?? url.deletingPathExtension().lastPathComponent,
                author: info.author,
                importDate: Date(),
                isStarred: false,
                lastPosition: 0,
                duration: info.duration
            ))
        }
        save()
    }

    private func copyIntoLibrary(_ source: URL) -> URL? {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }

        let destination = uniqueDestination(for: source.lastPathComponent)
        var copied = false
        var coordinationError: NSError?
        // Coordinated read makes iCloud Drive download the file first if needed.
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readURL in
            copied = (try? FileManager.default.copyItem(at: readURL, to: destination)) != nil
        }
        return copied ? destination : nil
    }

    private func uniqueDestination(for fileName: String) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = audioFolder.appendingPathComponent(fileName)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            candidate = audioFolder.appendingPathComponent(name)
            counter += 1
        }
        return candidate
    }

    nonisolated private static func readMetadata(from url: URL) async -> (title: String?, author: String?, duration: TimeInterval) {
        let asset = AVURLAsset(url: url)
        var duration: TimeInterval = 0
        if let time = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(time)
            if seconds.isFinite { duration = seconds }
        }
        var title: String?
        var author: String?
        if let items = try? await asset.load(.commonMetadata) {
            title = await stringValue(in: items, for: .commonIdentifierTitle)
            author = await stringValue(in: items, for: .commonIdentifierArtist)
            if author == nil {
                author = await stringValue(in: items, for: .commonIdentifierCreator)
            }
        }
        return (title, author, duration)
    }

    nonisolated private static func stringValue(in items: [AVMetadataItem], for identifier: AVMetadataIdentifier) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first,
              let value = try? await item.load(.stringValue) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Editing

    func delete(_ track: Track) {
        try? FileManager.default.removeItem(at: fileURL(for: track))
        tracks.removeAll { $0.id == track.id }
        if let author = authorFilter, !authors.contains(author) { authorFilter = nil }
        save()
    }

    func toggleStar(_ track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[index].isStarred.toggle()
        save()
    }

    func setPosition(_ position: TimeInterval, for id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }),
              tracks[index].lastPosition != position else { return }
        tracks[index].lastPosition = position
        save()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: libraryFile),
              let saved = try? JSONDecoder().decode([Track].self, from: data) else { return }
        // Drop entries whose audio file no longer exists.
        tracks = saved.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(tracks) else { return }
        try? data.write(to: libraryFile, options: .atomic)
    }
}
