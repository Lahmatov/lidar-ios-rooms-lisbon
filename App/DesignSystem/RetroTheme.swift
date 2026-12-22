import SwiftUI
import ScanSpaceKit

// The retro design system (Phase 7, docs/adr/0003): an original look inspired by late-90s
// desktop interfaces. SwiftUI only: no assets, no fonts, no third-party logos or icons.
//
// Rules every component and screen follows:
// - Square corners, opaque fills, no blur, no materials, no shadows, no springs.
// - Borders are filled one-line strips (`RetroBevelGeometry`), aligned to device pixels.
// - System font only, in Dynamic Type text styles; bold for titles and captions.
// - Hit targets are at least 44 pt even where the drawn control is smaller.
// - The same light-grey palette in the light and the dark appearance.
// - Colour is never the only cue: selection, state and severity also have a shape,
//   a glyph or a text.

extension Color {
    /// A palette token as an opaque sRGB colour.
    init(retro rgb: RetroRGB) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
    }
}

/// The palette as SwiftUI colours. The values and their contrast tests are in `RetroPalette`.
enum RetroColor {
    static let face = Color(retro: RetroPalette.face)
    static let highlight = Color(retro: RetroPalette.highlight)
    static let light = Color(retro: RetroPalette.light)
    static let shadow = Color(retro: RetroPalette.shadow)
    static let darkShadow = Color(retro: RetroPalette.darkShadow)
    /// Background of fields, lists and drawing areas.
    static let window = Color(retro: RetroPalette.window)
    static let text = Color(retro: RetroPalette.text)
    static let disabledText = Color(retro: RetroPalette.disabledText)
    static let titleBarStart = Color(retro: RetroPalette.titleBarStart)
    static let titleBarEnd = Color(retro: RetroPalette.titleBarEnd)
    static let titleText = Color(retro: RetroPalette.titleText)
    static let inactiveTitleBar = Color(retro: RetroPalette.inactiveTitleBar)
    static let desktop = Color(retro: RetroPalette.desktop)
    static let desktopText = Color(retro: RetroPalette.desktopText)
    static let selection = Color(retro: RetroPalette.selection)
    static let selectionText = Color(retro: RetroPalette.selectionText)
    static let tooltip = Color(retro: RetroPalette.tooltip)
    static let progress = Color(retro: RetroPalette.progress)
    static let errorText = Color(retro: RetroPalette.errorText)
    /// The app's accent (also the `AccentColor` asset).
    static let accent = selection

    static func tone(_ role: RetroTone) -> Color {
        switch role {
        case .highlight: highlight
        case .light: light
        case .face: face
        case .shadow: shadow
        case .darkShadow: darkShadow
        }
    }

    /// The title bar's fill, leading to trailing; one flat colour when inactive.
    static func titleBarGradient(isActive: Bool) -> LinearGradient {
        let colors = isActive ? [titleBarStart, titleBarEnd] : [inactiveTitleBar, inactiveTitleBar]
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }
}

/// Sizes shared by the components, in points.
enum RetroMetrics {
    /// One bevel line. Snapped to device pixels with `PixelAlignment.lineWidth`.
    static let lineWidth: CGFloat = 1
    /// Smallest tappable area (the drawn control may be smaller).
    static let minimumHitTarget: CGFloat = 44
    /// Space between a window's frame and its content.
    static let windowPadding: CGFloat = 8
    /// Space between sibling controls.
    static let spacing: CGFloat = 8
    /// How far a pressed button's label moves down and right.
    static let pressOffset: CGFloat = 1
    static let buttonHorizontalPadding: CGFloat = 12
    static let buttonVerticalPadding: CGFloat = 6
    /// Drawn side of a title-bar button.
    static let titleBarButtonSide: CGFloat = 22

    // Phase 7.1: the tokens screens use instead of literal numbers.

    /// Tight space: an icon and its text, a label and its value, lines of one paragraph.
    static let spacingSmall: CGFloat = 4
    /// Space between the parts of a dialog (icon and message, message and buttons).
    static let spacingLarge: CGFloat = 12
    /// Space between the group boxes or sections of a screen.
    static let sectionSpacing: CGFloat = 16
    /// Space between a screen's edge and its scrolling content, and around a window that
    /// floats on the desktop.
    static let screenMargin: CGFloat = 16
    /// Space between a group box's border and its content.
    static let groupPadding: CGFloat = 10
    /// Space inside a sunken text panel.
    static let insetPadding: CGFloat = 6
    /// Widest a message box or an empty-state window grows.
    static let dialogMaxWidth: CGFloat = 420
    /// Side of a small pixel icon (taskbar buttons, list rows).
    static let iconSide: CGFloat = 16
    /// Side of a large pixel icon (message boxes, empty states).
    static let largeIconSide: CGFloat = 32
    /// Drawn side of the navigation bar's back button.
    static let barButtonSide: CGFloat = 24
    /// Space between a navigation-bar button's border and its content.
    static let barButtonPadding: CGFloat = 3
    /// Opacity of the black layer behind a message box (a plain colour, no blur).
    static let dimOpacity: Double = 0.5
    /// Space between the controls of a toolbar or a taskbar row.
    static let spacingTight: CGFloat = 2
}

/// The type scale: system font, Dynamic Type text styles.
extension Font {
    /// Window titles.
    static var retroTitle: Font { Font.headline.weight(.bold) }
    /// Group-box captions, column headers, the active taskbar button.
    static var retroCaption: Font { Font.subheadline.weight(.bold) }
    static var retroBody: Font { Font.body }
    /// Status bars, hints, secondary lines.
    static var retroSmall: Font { Font.footnote }
    /// Numbers that should line up, keys, model ids.
    static var retroMono: Font { Font.body.monospaced() }
}
