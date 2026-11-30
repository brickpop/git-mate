import AppKit
import SwiftUI

/// The colors and sizes of GitMate's views, in HeadsUp's visual language (copied from HeadsUp's
/// HUDStyle and trimmed to what GitMate uses). The window chrome stays native: no HUD tint,
/// outer edge or rim.
///
/// Colors are system colors, so they follow light and dark, the accent color and Increase
/// Contrast without extra code.
enum HUDStyle {
    enum Colors {
        /// `--line-strong`: hairlines and borders.
        static var line: Color { Color(nsColor: .separatorColor) }
        /// `--raise`: card buttons at rest, the message field and the hovered commits box.
        static var raise: Color { Color(nsColor: .tertiarySystemFill) }
        /// `--raise2`: a button under the pointer, and the footer pills.
        static var raise2: Color { Color(nsColor: .secondarySystemFill) }
        /// A step stronger than `--raise2`: a button while pressed.
        static var pressed: Color { Color(nsColor: .systemFill) }
        /// `--chip`: the square icon chips and the status letters.
        static var chip: Color { Color(nsColor: .tertiarySystemFill) }
        /// `--code-bg`: the details drawer. Black at 4 % in light, 25 % in dark.
        static var codeBackground: Color {
            Color(
                nsColor: NSColor(name: nil) { appearance in
                    let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    return NSColor.black.withAlphaComponent(dark ? 0.25 : 0.04)
                })
        }
        /// Red where 3:1 is enough: status glyphs that stand alone. Red text uses `alertText`.
        static var alert: Color { .red }
        /// Red as text, and a glyph beside it. Darker than `alert` in light mode and lighter in
        /// dark, so it passes AA.
        static var alertText: Color {
            Color(
                nsColor: NSColor(name: nil) { appearance in
                    let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    return dark
                        ? NSColor(srgbRed: 0xFF / 255, green: 0x69 / 255, blue: 0x61 / 255, alpha: 1)
                        : NSColor(srgbRed: 0xC0 / 255, green: 0, blue: 0x18 / 255, alpha: 1)
                })
        }
        /// `--warn`, the one warm colour as text, an icon or an outline: something to act on.
        /// Darker in light mode, to pass AA on light backgrounds.
        static var warn: Color {
            Color(
                nsColor: NSColor(name: nil) { appearance in
                    let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    return dark
                        ? NSColor(srgbRed: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255, alpha: 1)
                        : NSColor(srgbRed: 0xA8 / 255, green: 0x43 / 255, blue: 0, alpha: 1)
                })
        }
    }

    /// The width of a hairline: one device pixel, or a full point with Increase Contrast.
    static func lineWidth(contrast: ColorSchemeContrast, displayScale: CGFloat) -> CGFloat {
        contrast == .increased ? 1 : 1 / displayScale
    }

    /// Body text 13 pt, secondary 12 pt, as HeadsUp.
    static let bodySize: CGFloat = 13
    static let secondarySize: CGFloat = 12
    /// A greyed-out control.
    static let disabledOpacity: Double = 0.5

    enum Window {
        static let width: CGFloat = 960
        static let height: CGFloat = 640
        static let minWidth: CGFloat = 720
        static let minHeight: CGFloat = 460
    }

    enum Sidebar {
        static let minWidth: CGFloat = 200
        static let idealWidth: CGFloat = 240
        static let maxWidth: CGFloat = 320
        static let chipSize: CGFloat = 22
        static let chipCornerRadius: CGFloat = 6
        static let chipIconSize: CGFloat = 12
        static let rowGap: CGFloat = 8
        static let meta: CGFloat = 11
        /// HeadsUp's drop ring, around the list while folders are dragged over it.
        static let dropRing: CGFloat = 2
        static let dropRingRadius: CGFloat = 8
    }

    enum Content {
        static let padding: CGFloat = 16
        static let gap: CGFloat = 12
    }

    enum Files {
        static let rowHeight: CGFloat = 24
        static let chipSize: CGFloat = 18
        static let chipCornerRadius: CGFloat = 4
        static let chipFontSize: CGFloat = 10
        static let gap: CGFloat = 8
    }

    /// The commit message field, full width above the form footer.
    enum Message {
        static let height: CGFloat = 72
        static let cornerRadius: CGFloat = 8
        /// Between the border and the text.
        static let inset: CGFloat = 6
    }

    enum Footer {
        static let height: CGFloat = 36
        static let padding: CGFloat = 14
        static let fontSize: CGFloat = 12
        /// The space between hints.
        static let hintGap: CGFloat = 16
        /// The space between a hint's keycaps and its label.
        static let keyGap: CGFloat = 4
        /// How long a toast stays in place of the hints.
        static let toastSeconds = 2.6
    }

    /// The footer's status pills (HeadsUp's).
    enum Pill {
        static let height: CGFloat = 22
        static let padding: CGFloat = 8
        static let gap: CGFloat = 8
        static let iconGap: CGFloat = 4
    }

    /// git's whole output (the Details popover) and the config lines to approve: mono, selectable.
    enum Drawer {
        static let minHeight: CGFloat = 60
        static let maxHeight: CGFloat = 180
        static let popoverWidth: CGFloat = 420
        static let cornerRadius: CGFloat = 8
        static let padding: CGFloat = 10
        static let fontSize: CGFloat = 11.5
    }

    /// The info bar: the path and fetch time on the left; the branch selector and the sync control
    /// in one column on the right, 160–260 pt wide.
    enum Info {
        static let gap: CGFloat = 12
        /// Between the two lines of each side.
        static let lineGap: CGFloat = 4
        static let columnMinWidth: CGFloat = 160
        static let columnMaxWidth: CGFloat = 260
        /// The outline controls (HeadsUp's): 24 pt tall, 10 pt inside padding.
        static let controlHeight: CGFloat = 24
        static let controlPadding: CGFloat = 10
        static let cornerRadius: CGFloat = 6
        /// Between ↑2 and ↓0 in the sync control.
        static let digitGap: CGFloat = 12
        static let iconGap: CGFloat = 6
        static let arrowSize: CGFloat = 8
        /// Around a "·" between words or links.
        static let dotGap: CGFloat = 4
    }

    /// The Recent commits box: 36 pt closed, radius 10, 12 pt padding.
    enum Panel {
        static let height: CGFloat = 36
        static let cornerRadius: CGFloat = 10
        static let padding: CGFloat = 12
        static let gap: CGFloat = 6
        static let chevronSize: CGFloat = 10
        /// The ↑ column of the open list.
        static let arrowWidth: CGFloat = 10
        static let rowPadding: CGFloat = 4
        static let rowLineGap: CGFloat = 2
    }

    /// Simple mode: the centered block.
    enum Simple {
        static let gap: CGFloat = 12
        static let iconGap: CGFloat = 6
        static let descriptionMaxWidth: CGFloat = 420
        static let mainMinWidth: CGFloat = 220
    }

    /// Form mode's status line above the files.
    enum Status {
        static let gap: CGFloat = 6
    }

    enum Welcome {
        static let iconSize: CGFloat = 48
        static let titleSize: CGFloat = 22
        static let padding: CGFloat = 24
        static let spacing: CGFloat = 16
        static let textMaxWidth: CGFloat = 440
    }

    /// The card-style buttons: 28 pt tall, radius 8, with a resting fill.
    enum CardButton {
        static let height: CGFloat = 28
        static let cornerRadius: CGFloat = 8
        static let padding: CGFloat = 12
        /// Between neighbouring buttons.
        static let spacing: CGFloat = 8
        /// Between the icon, the title and the keycap.
        static let gap: CGFloat = 6
        static let fontSize: CGFloat = 13
        static let iconSize: CGFloat = 12
        /// The black laid over the accent of a primary button under the pointer, and pressed.
        static let primaryHover = 0.1
        static let primaryPressed = 0.2
    }

    enum Keycap {
        static let height: CGFloat = 18
        static let cornerRadius: CGFloat = 4
        static let fontSize: CGFloat = 11
        static let padding: CGFloat = 5
    }

    enum Motion {
        /// 200 ms ease-out: hover fills. No springs or bounces anywhere.
        static var standard: Animation { .timingCurve(0, 0, 0.58, 1, duration: 0.2) }
    }
}
