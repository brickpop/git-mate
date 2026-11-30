import SwiftUI

/// A horizontal separator line: one device pixel, or a full point with Increase Contrast.
struct Hairline: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HUDStyle.Colors.line
            .frame(height: HUDStyle.lineWidth(contrast: contrast, displayScale: displayScale))
            .accessibilityHidden(true)
    }
}

extension View {
    /// Has VoiceOver announce `text` when this view appears, and again whenever the text changes
    /// while it shows; nothing when it is nil.
    func announcing(_ text: String?) -> some View {
        onAppear { if let text { AccessibilityNotification.Announcement(text).post() } }
            .onChange(of: text) { _, new in if let new { AccessibilityNotification.Announcement(new).post() } }
    }
}
