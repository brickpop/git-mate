import GitMateCore
import SwiftUI

/// The hint bar at the bottom (HeadsUp's footer): keyboard hints on the left, or the model's
/// latest notice in their place for 2.6 s.
struct HintBar: View {
    let hints: [Hint]
    /// `AppModel.notice`: shown as a toast each time a new one comes.
    let notice: Notice?

    /// The notice on screen now, until its time is up.
    private let toast = State<String?>(initialValue: nil)

    var body: some View {
        HStack(spacing: HUDStyle.Footer.hintGap) {
            if let toast = toast.wrappedValue {
                Text(toast)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            } else {
                ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                    HintView(hint: hint)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: HUDStyle.Footer.fontSize))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, HUDStyle.Footer.padding)
        .frame(height: HUDStyle.Footer.height)
        .overlay(alignment: .top) { Hairline() }
        .task(id: notice) {
            toast.wrappedValue = notice?.text
            guard let notice else { return }
            AccessibilityNotification.Announcement(notice.text).post()
            try? await Task.sleep(for: .seconds(HUDStyle.Footer.toastSeconds))
            // A newer notice cancels this task and shows itself.
            if !Task.isCancelled { toast.wrappedValue = nil }
        }
    }
}

/// One hint: its keycaps, then what they do.
private struct HintView: View {
    let hint: Hint

    var body: some View {
        HStack(spacing: HUDStyle.Footer.keyGap) {
            ForEach(Array(hint.keys.enumerated()), id: \.offset) { _, key in
                Keycap(key: key)
            }
            Text(hint.label)
        }
        .accessibilityElement(children: .combine)
    }
}
