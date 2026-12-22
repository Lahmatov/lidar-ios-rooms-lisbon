import Foundation

/// An axis-aligned rectangle in points (the package does not import CoreGraphics).
public struct RetroRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }
}

/// A palette colour by role, so geometry stays independent of the actual colours.
public enum RetroTone: String, CaseIterable, Sendable {
    case highlight
    case light
    case face
    case shadow
    case darkShadow

    public var color: RetroRGB {
        switch self {
        case .highlight: RetroPalette.highlight
        case .light: RetroPalette.light
        case .face: RetroPalette.face
        case .shadow: RetroPalette.shadow
        case .darkShadow: RetroPalette.darkShadow
        }
    }
}

/// The 3D borders of the design system. Each is built from one-line rings; a ring has a
/// top-left tone and a bottom-right tone.
public enum RetroBevelStyle: String, CaseIterable, Sendable {
    /// Push button at rest: lit top-left (highlight outside, light inside), shaded
    /// bottom-right (dark shadow outside, shadow inside).
    case raised
    /// Window frame: like `raised` with the two lit lines swapped.
    case window
    /// Text field, list, drawing area: shaded top-left, lit bottom-right.
    case sunken
    /// Pressed push button.
    case pressed
    /// One line, lit top-left: toolbars, the taskbar, a toolbar button while pressed.
    case thinRaised
    /// One line, shaded top-left: status-bar cells, a toggled toolbar button.
    case thinSunken
    /// Group box: a shadow line with a highlight line one line down and right.
    case etched
    /// Default button: `raised` inside a dark outline.
    case defaultRaised
    /// No border.
    case flat

    /// Border thickness in lines.
    public var lineCount: Int {
        switch self {
        case .raised, .window, .sunken, .pressed, .etched: 2
        case .thinRaised, .thinSunken: 1
        case .defaultRaised: 3
        case .flat: 0
        }
    }
}

/// One filled strip of a bevel.
public struct RetroBevelEdge: Equatable, Sendable {
    public var rect: RetroRect
    public var tone: RetroTone

    public init(rect: RetroRect, tone: RetroTone) {
        self.rect = rect
        self.tone = tone
    }
}

/// Bevels as filled strips (no strokes, no blur), in drawing order. All coordinates are
/// multiples of `lineWidth`, so with a pixel-aligned line width every strip lands on
/// device pixels when the view's size does.
public enum RetroBevelGeometry {
    /// Thickness of the border of `style`: content must be inset by at least this much.
    public static func borderWidth(for style: RetroBevelStyle, lineWidth: Double) -> Double {
        Double(style.lineCount) * Swift.max(0, lineWidth)
    }

    /// The area inside the border.
    public static func contentRect(width: Double, height: Double, lineWidth: Double, style: RetroBevelStyle) -> RetroRect {
        let border = borderWidth(for: style, lineWidth: lineWidth)
        let innerWidth = Swift.max(0, width - 2 * border)
        let innerHeight = Swift.max(0, height - 2 * border)
        return RetroRect(x: border, y: border, width: innerWidth, height: innerHeight)
    }

    /// The strips of `style` for a `width` x `height` box. Empty when the box is smaller
    /// than the border on either axis, or a size or the line width is not positive and finite.
    public static func edges(width: Double, height: Double, lineWidth: Double, style: RetroBevelStyle) -> [RetroBevelEdge] {
        guard width.isFinite, height.isFinite, lineWidth.isFinite, lineWidth > 0 else { return [] }
        let border = borderWidth(for: style, lineWidth: lineWidth)
        guard style != .flat, width >= 2 * border, height >= 2 * border else { return [] }
        let box = RetroRect(x: 0, y: 0, width: width, height: height)

        switch style {
        case .raised:
            return rings(in: box, lineWidth: lineWidth, tones: [(.highlight, .darkShadow), (.light, .shadow)])
        case .window:
            return rings(in: box, lineWidth: lineWidth, tones: [(.light, .darkShadow), (.highlight, .shadow)])
        case .sunken:
            return rings(in: box, lineWidth: lineWidth, tones: [(.shadow, .highlight), (.darkShadow, .light)])
        case .pressed:
            return rings(in: box, lineWidth: lineWidth, tones: [(.darkShadow, .highlight), (.shadow, .light)])
        case .thinRaised:
            return rings(in: box, lineWidth: lineWidth, tones: [(.highlight, .shadow)])
        case .thinSunken:
            return rings(in: box, lineWidth: lineWidth, tones: [(.shadow, .highlight)])
        case .defaultRaised:
            return rings(
                in: box, lineWidth: lineWidth,
                tones: [(.darkShadow, .darkShadow), (.highlight, .darkShadow), (.light, .shadow)]
            )
        case .etched:
            // The highlight ring is drawn first, shifted one line down and right; the
            // shadow ring goes on top of it.
            let shifted = RetroRect(x: lineWidth, y: lineWidth, width: width - lineWidth, height: height - lineWidth)
            let base = RetroRect(x: 0, y: 0, width: width - lineWidth, height: height - lineWidth)
            return ring(in: shifted, lineWidth: lineWidth, topLeft: .highlight, bottomRight: .highlight)
                + ring(in: base, lineWidth: lineWidth, topLeft: .shadow, bottomRight: .shadow)
        case .flat:
            return []
        }
    }

    /// Nested rings from the outside in; each pair is (top-left tone, bottom-right tone).
    private static func rings(
        in box: RetroRect, lineWidth: Double, tones: [(RetroTone, RetroTone)]
    ) -> [RetroBevelEdge] {
        var edges: [RetroBevelEdge] = []
        for (index, pair) in tones.enumerated() {
            let inset = Double(index) * lineWidth
            let inner = RetroRect(
                x: box.x + inset, y: box.y + inset, width: box.width - 2 * inset, height: box.height - 2 * inset
            )
            edges += ring(in: inner, lineWidth: lineWidth, topLeft: pair.0, bottomRight: pair.1)
        }
        return edges
    }

    /// One ring of four strips that do not overlap: the bottom and right strips own the
    /// bottom-left and top-right corners, as in the classic look.
    private static func ring(
        in box: RetroRect, lineWidth: Double, topLeft: RetroTone, bottomRight: RetroTone
    ) -> [RetroBevelEdge] {
        guard box.width >= 2 * lineWidth, box.height >= 2 * lineWidth else { return [] }
        let innerHeight = box.height - 2 * lineWidth
        let top = RetroRect(x: box.x, y: box.y, width: box.width - lineWidth, height: lineWidth)
        let left = RetroRect(x: box.x, y: box.y + lineWidth, width: lineWidth, height: innerHeight)
        let bottom = RetroRect(x: box.x, y: box.maxY - lineWidth, width: box.width, height: lineWidth)
        let right = RetroRect(x: box.maxX - lineWidth, y: box.y, width: lineWidth, height: box.height - lineWidth)
        return [
            RetroBevelEdge(rect: top, tone: topLeft),
            RetroBevelEdge(rect: left, tone: topLeft),
            RetroBevelEdge(rect: bottom, tone: bottomRight),
            RetroBevelEdge(rect: right, tone: bottomRight),
        ]
    }
}
