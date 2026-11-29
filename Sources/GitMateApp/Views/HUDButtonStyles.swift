import SwiftUI

/// HeadsUp's card-style buttons (copied and trimmed): 28 pt tall, radius 8, with a resting fill.
/// Menus and alerts keep native buttons.
struct HUDButtonStyle: ButtonStyle {
    enum Kind: Equatable {
        /// The accent fill and a white title: at most one per view.
        case primary
        /// `--raise` and a hairline.
        case secondary
    }

    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        CardButtonBody(configuration: configuration, kind: kind)
    }
}

extension ButtonStyle where Self == HUDButtonStyle {
    /// A card-style button of `kind`.
    static func hud(_ kind: HUDButtonStyle.Kind) -> HUDButtonStyle { HUDButtonStyle(kind: kind) }
}

/// A card-style button's body. It is a view, not part of the style, so it can keep whether the
/// pointer is over it.
private struct CardButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: HUDButtonStyle.Kind

    private let isHovered = State(initialValue: false)
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .labelStyle(CardButtonLabelStyle())
            .font(.system(size: HUDStyle.CardButton.fontSize, weight: isPrimary ? .semibold : .medium))
            .lineLimit(1)
            .padding(.horizontal, HUDStyle.CardButton.padding)
            .foregroundStyle(isPrimary ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            .frame(height: HUDStyle.CardButton.height)
            .background { background }
            .overlay {
                if !isPrimary {
                    shape.strokeBorder(
                        HUDStyle.Colors.line,
                        lineWidth: HUDStyle.lineWidth(contrast: contrast, displayScale: displayScale))
                }
            }
            .opacity(isEnabled ? 1 : HUDStyle.disabledOpacity)
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .onHover { isHovered.wrappedValue = $0 }
            // The hover fill fades in; the pressed fill shows at once.
            .animation(
                reduceMotion || configuration.isPressed ? nil : HUDStyle.Motion.standard,
                value: isHovered.wrappedValue)
    }

    @ViewBuilder private var background: some View {
        if isPrimary {
            shape.fill(Color.accentColor)
                .overlay(shape.fill(Color.black.opacity(primaryShade)))
        } else {
            shape.fill(fill)
        }
    }

    private var isPrimary: Bool { kind == .primary }
    private var isPressed: Bool { isEnabled && configuration.isPressed }
    private var isHoveredAndEnabled: Bool { isEnabled && isHovered.wrappedValue }

    private var primaryShade: Double {
        if isPressed { return HUDStyle.CardButton.primaryPressed }
        return isHoveredAndEnabled ? HUDStyle.CardButton.primaryHover : 0
    }

    /// Pressed, then hovered, then at rest.
    private var fill: Color {
        if isPressed { return HUDStyle.Colors.pressed }
        return isHoveredAndEnabled ? HUDStyle.Colors.raise2 : HUDStyle.Colors.raise
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: HUDStyle.CardButton.cornerRadius)
    }
}

/// A card-style button's icon and title: the icon at 12 pt medium, 6 pt before the title.
private struct CardButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: HUDStyle.CardButton.gap) {
            configuration.icon
                .font(.system(size: HUDStyle.CardButton.iconSize, weight: .medium))
            configuration.title
        }
    }
}
