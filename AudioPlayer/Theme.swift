import SwiftUI

enum Theme {
    static let background = Color(hex: 0x000000)
    static let surface = Color(hex: 0x00693E)
    static let accent = Color(hex: 0xC4DD88)
    static let text = Color.white
    static let secondaryText = Color.white.opacity(0.7)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Formats seconds as m:ss, or h:mm:ss for long tracks.
func formatTime(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0
        ? String(format: "%d:%02d:%02d", h, m, s)
        : String(format: "%d:%02d", m, s)
}
