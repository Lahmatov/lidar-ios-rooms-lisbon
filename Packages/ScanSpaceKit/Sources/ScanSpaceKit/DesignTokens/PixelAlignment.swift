import Foundation

/// Keeps one-line borders crisp: positions and widths are rounded to whole device pixels
/// of a screen with `scale` pixels per point (SwiftUI's `displayScale`).
public enum PixelAlignment {
    /// `value` (points) rounded to the nearest device pixel. A non-positive or non-finite
    /// scale counts as 1.
    public static func snap(_ value: Double, scale: Double) -> Double {
        guard value.isFinite else { return 0 }
        let safeScale = Self.safeScale(scale)
        return (value * safeScale).rounded() / safeScale
    }

    /// `value` rounded up to a device pixel (sizes that must not clip their content).
    public static func snapUp(_ value: Double, scale: Double) -> Double {
        guard value.isFinite else { return 0 }
        let safeScale = Self.safeScale(scale)
        return (value * safeScale).rounded(.up) / safeScale
    }

    /// One device pixel in points.
    public static func hairline(scale: Double) -> Double {
        1 / safeScale(scale)
    }

    /// A line `points` wide as a whole number of device pixels, never thinner than one.
    public static func lineWidth(points: Double = 1, scale: Double) -> Double {
        let safeScale = Self.safeScale(scale)
        let pixels = points.isFinite ? (points * safeScale).rounded() : 1
        return Swift.max(1, pixels) / safeScale
    }

    private static func safeScale(_ scale: Double) -> Double {
        scale.isFinite && scale > 0 ? scale : 1
    }
}
