import Foundation

// The retro design system's values (Phase 7, docs/adr/0003): an original look inspired by
// late-90s desktop interfaces. Colours and geometry live here as plain data so contrast
// and bevel maths are unit-tested; the SwiftUI components are in `App/DesignSystem`.

/// An opaque sRGB colour, components in `0...1`.
public struct RetroRGB: Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    /// Components outside `0...1` (or not finite) are clamped.
    public init(red: Double, green: Double, blue: Double) {
        self.red = Self.clamped(red)
        self.green = Self.clamped(green)
        self.blue = Self.clamped(blue)
    }

    /// `0xRRGGBB`.
    public init(hex: UInt32) {
        let redByte = Double((hex >> 16) & 0xFF)
        let greenByte = Double((hex >> 8) & 0xFF)
        let blueByte = Double(hex & 0xFF)
        self.init(red: redByte / 255, green: greenByte / 255, blue: blueByte / 255)
    }

    /// `0xRRGGBB`.
    public var hex: UInt32 {
        let redByte = UInt32((red * 255).rounded())
        let greenByte = UInt32((green * 255).rounded())
        let blueByte = UInt32((blue * 255).rounded())
        return (redByte << 16) | (greenByte << 8) | blueByte
    }

    /// WCAG 2 relative luminance (0 black, 1 white).
    public var relativeLuminance: Double {
        let redPart = 0.2126 * Self.linear(red)
        let greenPart = 0.7152 * Self.linear(green)
        let bluePart = 0.0722 * Self.linear(blue)
        return redPart + greenPart + bluePart
    }

    /// WCAG 2 contrast ratio with `other`, from 1 (same) to 21 (black on white).
    public func contrastRatio(with other: RetroRGB) -> Double {
        let first = relativeLuminance
        let second = other.relativeLuminance
        let lighter = Swift.max(first, second)
        let darker = Swift.min(first, second)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// The colour `fraction` of the way from this colour to `other`, mixed per sRGB
    /// component (how a SwiftUI or Core Graphics gradient in sRGB blends its stops).
    /// `fraction` is clamped to `0...1`; a non-finite value counts as 0.
    public func mixed(with other: RetroRGB, fraction: Double) -> RetroRGB {
        let share: Double = fraction.isFinite ? Swift.min(Swift.max(fraction, 0), 1) : 0
        let rest: Double = 1 - share
        return RetroRGB(
            red: red * rest + other.red * share,
            green: green * rest + other.green * share,
            blue: blue * rest + other.blue * share
        )
    }

    private static func linear(_ component: Double) -> Double {
        component <= 0.03928 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
    }

    private static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return Swift.min(Swift.max(value, 0), 1)
    }
}

/// The palette. One set of colours for the light and the dark appearance (ADR 0003): the
/// app always draws its own light-grey chrome.
public enum RetroPalette {
    /// Control and window surface.
    public static let face = RetroRGB(hex: 0xC0C0C0)
    /// Outer lit edge of raised controls.
    public static let highlight = RetroRGB(hex: 0xFFFFFF)
    /// Inner lit edge.
    public static let light = RetroRGB(hex: 0xDFDFDF)
    /// Inner shaded edge; also disabled text.
    public static let shadow = RetroRGB(hex: 0x808080)
    /// Outer shaded edge and outlines.
    public static let darkShadow = RetroRGB(hex: 0x000000)
    /// Background of text fields, lists and drawing areas.
    public static let window = RetroRGB(hex: 0xFFFFFF)
    public static let text = RetroRGB(hex: 0x000000)
    public static let disabledText = RetroRGB(hex: 0x808080)
    /// Active title bar gradient, leading to trailing.
    public static let titleBarStart = RetroRGB(hex: 0x000080)
    /// Phase 7.1: darkened from `0x1084D0` (4.0:1 with the white title) to 4.7:1, so the
    /// bold white title and white bar buttons reach `minimumTextContrast` across the
    /// whole bar, not only at the navy end. Every component grows from the start colour
    /// to this one, so this end is the gradient's lightest point.
    public static let titleBarEnd = RetroRGB(hex: 0x1078C0)
    public static let titleText = RetroRGB(hex: 0xFFFFFF)
    /// Title bar of a window that is not in front. Its title keeps `titleText` (the
    /// classic light-grey inactive title would fall below the contrast minimum).
    public static let inactiveTitleBar = RetroRGB(hex: 0x808080)
    /// Behind windows where a screen has free space.
    public static let desktop = RetroRGB(hex: 0x008080)
    /// Text drawn directly on the desktop.
    public static let desktopText = RetroRGB(hex: 0xFFFFFF)
    /// Selected rows and the app's accent / tint.
    public static let selection = RetroRGB(hex: 0x000080)
    public static let selectionText = RetroRGB(hex: 0xFFFFFF)
    public static let tooltip = RetroRGB(hex: 0xFFFFE1)
    /// Filled blocks of the progress bar.
    public static let progress = RetroRGB(hex: 0x000080)
    /// Message-box icons (drawn in code).
    public static let iconInfo = RetroRGB(hex: 0x000080)
    public static let iconWarning = RetroRGB(hex: 0xFFD800)
    public static let iconError = RetroRGB(hex: 0xC00000)
    /// Error text on the face or window colour.
    public static let errorText = RetroRGB(hex: 0x800000)

    /// WCAG AA for body text.
    public static let minimumTextContrast = 4.5
    /// WCAG AA for large text (bold 14 pt and up), which the title bar's bold title is.
    public static let minimumLargeTextContrast = 3.0

    /// A foreground / background pair the design system uses for text.
    public struct TextPair: Equatable, Sendable {
        public var name: String
        public var foreground: RetroRGB
        public var background: RetroRGB

        public init(name: String, foreground: RetroRGB, background: RetroRGB) {
            self.name = name
            self.foreground = foreground
            self.background = background
        }

        public var contrastRatio: Double { foreground.contrastRatio(with: background) }
    }

    /// Body-text pairs; each must reach `minimumTextContrast`.
    public static let bodyTextPairs: [TextPair] = [
        TextPair(name: "text on face", foreground: text, background: face),
        TextPair(name: "text on window", foreground: text, background: window),
        TextPair(name: "text on light", foreground: text, background: light),
        TextPair(name: "text on tooltip", foreground: text, background: tooltip),
        TextPair(name: "selection text on selection", foreground: selectionText, background: selection),
        TextPair(name: "title text on title bar start", foreground: titleText, background: titleBarStart),
        TextPair(name: "title text on title bar end", foreground: titleText, background: titleBarEnd),
        TextPair(name: "desktop text on desktop", foreground: desktopText, background: desktop),
        TextPair(name: "accent on face", foreground: selection, background: face),
        TextPair(name: "accent on window", foreground: selection, background: window),
        TextPair(name: "error text on face", foreground: errorText, background: face),
        TextPair(name: "error text on window", foreground: errorText, background: window),
    ]

    /// Large bold text pairs; each must reach `minimumLargeTextContrast`. Only the
    /// inactive title bar is left here: the active bar's title is a body-text pair since
    /// Phase 7.1 (`titleBarEnd`).
    public static let largeTextPairs: [TextPair] = [
        TextPair(name: "title text on inactive title bar", foreground: titleText, background: inactiveTitleBar),
    ]

    /// The active title bar's colour at `fraction` (0 leading, 1 trailing) of its width.
    public static func titleBarColor(at fraction: Double) -> RetroRGB {
        titleBarStart.mixed(with: titleBarEnd, fraction: fraction)
    }

    /// The lowest contrast of `titleText` on the active title bar, sampled at
    /// `sampleCount` evenly spaced points from the leading to the trailing end (at least
    /// both ends). Must reach `minimumTextContrast`: titles wrap and bar buttons sit at
    /// the trailing end, so text can be anywhere on the bar.
    public static func minimumTitleBarContrast(sampleCount: Int = 17) -> Double {
        let count = Swift.max(sampleCount, 2)
        var lowest = Double.infinity
        for index in 0..<count {
            let fraction: Double = Double(index) / Double(count - 1)
            lowest = Swift.min(lowest, titleText.contrastRatio(with: titleBarColor(at: fraction)))
        }
        return lowest
    }
}
