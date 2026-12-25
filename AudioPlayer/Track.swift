import Foundation

struct Track: Identifiable, Codable, Equatable {
    let id: UUID
    /// File name inside the All-Audios folder (stored relative, since the sandbox path can change).
    var fileName: String
    var title: String
    var author: String?
    var importDate: Date
    var isStarred: Bool
    /// Saved playback position in seconds.
    var lastPosition: TimeInterval
    var duration: TimeInterval
}
