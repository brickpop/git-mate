import GitMateCore
import SwiftUI

/// The hint bar at the bottom (HeadsUp's footer): keyboard hints on the left, or, for 2.6 s, the
/// model's latest notice or the window's reason why ⌘↩ did nothing in their place; the Fetching
/// and Offline pills on the right.
struct HintBar: View {
    let hints: [Hint]
    /// `AppModel.notice`: shown as a toast each time a new one comes.
    let notice: Notice?
    /// `Selection.reason`: shown the same way.
    var reason: Notice?
    /// The model, for the pills.
    let model: AppModel

    /// The text on screen now in place of the hints, until its time is up.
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
            FooterPills(model: model)
        }
        .font(.system(size: HUDStyle.Footer.fontSize))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, HUDStyle.Footer.padding)
        .frame(height: HUDStyle.Footer.height)
        .overlay(alignment: .top) { Hairline() }
        .task(id: notice) { await show(notice) }
        .task(id: reason) { await show(reason) }
    }

    /// Shows a new notice, announces it to VoiceOver, and brings the hints back after 2.6 s.
    /// A newer one cancels this and shows itself.
    private func show(_ notice: Notice?) async {
        guard let notice else { return }
        toast.wrappedValue = notice.text
        AccessibilityNotification.Announcement(notice.text).post()
        try? await Task.sleep(for: .seconds(HUDStyle.Footer.toastSeconds))
        // The other source may have shown its own since.
        if !Task.isCancelled && toast.wrappedValue == notice.text { toast.wrappedValue = nil }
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

/// "Fetching 3 repos…" while any repo fetches, and "Offline" while the network is down (§5.2).
private struct FooterPills: View {
    let model: AppModel

    var body: some View {
        let fetching = model.repos.filter { $0.activity == .fetch }.count
        HStack(spacing: HUDStyle.Pill.gap) {
            if fetching > 0 {
                Pill(text: Strings.Fetch.fetching(fetching)) {
                    ProgressView().controlSize(.mini)
                }
            }
            if model.isOffline {
                Pill(text: Strings.Fetch.offline) {
                    Image(systemName: Symbols.offline)
                }
            }
        }
    }
}

/// One pill (HeadsUp's StatusPill): 22 pt, an icon and semibold text on the raised fill.
private struct Pill<Icon: View>: View {
    let text: String
    @ViewBuilder var icon: Icon

    var body: some View {
        HStack(spacing: HUDStyle.Pill.iconGap) {
            icon.accessibilityHidden(true)
            Text(text).monospacedDigit()
        }
        .font(.system(size: HUDStyle.Footer.fontSize, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, HUDStyle.Pill.padding)
        .frame(height: HUDStyle.Pill.height)
        .background(HUDStyle.Colors.raise2, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}
