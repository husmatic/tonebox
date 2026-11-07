import SwiftUI

enum Theme {
    /// Apple Music–style red/pink accent.
    static let accent = Color(red: 0.98, green: 0.16, blue: 0.33)
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}
