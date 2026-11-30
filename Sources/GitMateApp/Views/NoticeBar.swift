import GitMateCore
import SwiftUI

/// A bar above the repo's content for something the user should know (from HeadsUp): an icon,
/// a semibold line, optionally a second line, and its buttons. It is 36 pt with one line and
/// grows with more. VoiceOver announces its text when it appears.
struct NoticeBar<Actions: View>: View {
    let tone: Tone
    let text: String
    var detail: String?
    @ViewBuilder var actions: Actions

    enum Tone {
        /// ↓ in secondary: new commits to pull.
        case info
        /// ⚠ in `warn`: diverged, or settings to approve.
        case warning
        /// ⓧ and the text in red, never a red fill: something failed.
        case error
    }

    var body: some View {
        HStack(spacing: HUDStyle.Notice.gap) {
            Image(systemName: symbol)
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .font(.system(size: HUDStyle.Notice.fontSize, weight: .semibold))
                    .foregroundStyle(
                        tone == .error ? AnyShapeStyle(HUDStyle.Colors.alertText) : AnyShapeStyle(.primary)
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let detail {
                    Text(detail)
                        .font(.system(size: HUDStyle.Notice.detailSize))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: HUDStyle.CardButton.spacing) { actions }
        }
        .padding(.horizontal, HUDStyle.Notice.padding)
        .padding(.vertical, HUDStyle.Notice.detailPadding)
        .frame(minHeight: HUDStyle.Notice.height)
        .background(HUDStyle.Colors.raise, in: RoundedRectangle(cornerRadius: HUDStyle.Notice.cornerRadius))
        .accessibilityElement(children: .contain)
        .announcing(detail.map { "\(text) \($0)" } ?? text)
    }

    private var symbol: String {
        switch tone {
        case .info: Symbols.behind
        case .warning: Symbols.warning
        case .error: Symbols.error
        }
    }

    private var iconColor: Color {
        switch tone {
        case .info: .secondary
        case .warning: HUDStyle.Colors.warn
        case .error: HUDStyle.Colors.alertText
        }
    }
}

/// A failed action or status read: git's first line in a red notice, and Show Details, which
/// opens git's whole output below it in HeadsUp's log drawer style.
struct ProblemNotice<Actions: View>: View {
    let text: String
    let details: String
    @ViewBuilder var actions: Actions

    private let showsDetails = State(initialValue: false)

    var body: some View {
        VStack(alignment: .leading, spacing: HUDStyle.Content.gap) {
            NoticeBar(tone: .error, text: text) {
                actions
                if !details.isEmpty {
                    Button(showsDetails.wrappedValue ? Strings.Actions.hideDetails : Strings.Actions.showDetails) {
                        showsDetails.wrappedValue.toggle()
                    }
                    .buttonStyle(.hud(.secondary))
                }
            }
            if showsDetails.wrappedValue {
                ScrollView {
                    Text(details)
                        .font(.system(size: HUDStyle.Drawer.fontSize, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(HUDStyle.Drawer.padding)
                }
                .frame(maxHeight: HUDStyle.Drawer.maxHeight)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    HUDStyle.Colors.codeBackground, in: RoundedRectangle(cornerRadius: HUDStyle.Drawer.cornerRadius))
            }
        }
        // A new problem starts with its details closed.
        .onChange(of: [text, details]) { showsDetails.wrappedValue = false }
    }
}

extension ProblemNotice where Actions == EmptyView {
    /// A problem notice with Show Details as its only button.
    init(text: String, details: String) {
        self.init(text: text, details: details) { EmptyView() }
    }
}
