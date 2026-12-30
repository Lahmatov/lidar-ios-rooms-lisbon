import SwiftUI
import UIKit
import ScanSpaceKit

// The navy title bar of pushed screens and sheets with a `NavigationStack` (Phase 7.1,
// docs/adr/0003, decision 10).
//
// The system navigation bar is kept and restyled; it is not hidden. So the interactive
// swipe-back gesture, the bar's safe-area handling under the Dynamic Island, toolbar
// placements and VoiceOver (title is a header, the back button says "Back") stay exactly
// as the system provides them. Three pieces work together:
//
// 1. `RetroNavigationBarAppearance.install()` (once, at launch): the UIKit appearance of
//    every navigation bar: navy gradient, white bold title, white bar-button text, no
//    hairline, and a code-drawn raised grey back button with a black arrow as the back
//    indicator (drawn in its own colours, so no tint can make it unreadable).
// 2. `retroScreen()` (every screen): the same gradient through SwiftUI's
//    `toolbarBackground`, a dark toolbar colour scheme (white title, light status bar)
//    and the back button without the previous screen's title.
// 3. `retroNavigationContainer()` (every `NavigationStack`) and `RetroBarButton` /
//    `RetroBarLabel` (every toolbar item): bar content that is legible on navy.
//
// NOTE: this cannot be checked without a device. If the custom back indicator is not
// picked up on some iOS version, the system chevron shows instead, in white (the
// container's tint), which is still legible on navy.

extension UIColor {
    /// A palette token as an opaque sRGB colour.
    convenience init(retro rgb: RetroRGB) {
        self.init(red: CGFloat(rgb.red), green: CGFloat(rgb.green), blue: CGFloat(rgb.blue), alpha: 1)
    }
}

/// The UIKit appearance behind every navigation bar of the app.
@MainActor
enum RetroNavigationBarAppearance {
    /// Width of the pre-rendered gradient strip in points; it is stretched to the bar.
    private static let gradientStripWidth: CGFloat = 256

    /// Applies the appearance to all navigation bars. Call once, before the first view.
    static func install() {
        let appearance = makeAppearance()
        let bar = UINavigationBar.appearance()
        bar.standardAppearance = appearance
        bar.compactAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactScrollEdgeAppearance = appearance
        bar.tintColor = UIColor(retro: RetroPalette.titleText)
    }

    /// Opaque navy gradient, white title, white button text, retro back button.
    static func makeAppearance() -> UINavigationBarAppearance {
        let titleColor = UIColor(retro: RetroPalette.titleText)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundEffect = nil
        appearance.backgroundColor = UIColor(retro: RetroPalette.titleBarStart)
        appearance.backgroundImage = gradientImage()
        appearance.backgroundImageContentMode = .scaleToFill
        appearance.shadowColor = .clear
        appearance.titleTextAttributes = [.foregroundColor: titleColor]
        appearance.largeTitleTextAttributes = [.foregroundColor: titleColor]

        let plain = UIBarButtonItemAppearance(style: .plain)
        applyTextColors(to: plain, color: titleColor)
        appearance.buttonAppearance = plain
        let done = UIBarButtonItemAppearance(style: .done)
        applyTextColors(to: done, color: titleColor)
        appearance.doneButtonAppearance = done

        // The back button is the drawn button alone: the previous screen's title is not
        // shown next to it (`retroScreen()` also asks SwiftUI to leave it out).
        let back = UIBarButtonItemAppearance(style: .plain)
        back.normal.titleTextAttributes = [.foregroundColor: UIColor.clear]
        back.highlighted.titleTextAttributes = [.foregroundColor: UIColor.clear]
        appearance.backButtonAppearance = back

        let indicator = backIndicatorImage()
        appearance.setBackIndicatorImage(indicator, transitionMaskImage: indicator)
        return appearance
    }

    private static func applyTextColors(to item: UIBarButtonItemAppearance, color: UIColor) {
        item.normal.titleTextAttributes = [.foregroundColor: color]
        item.highlighted.titleTextAttributes = [.foregroundColor: color.withAlphaComponent(0.6)]
        item.disabled.titleTextAttributes = [.foregroundColor: color.withAlphaComponent(0.5)]
    }

    /// The title-bar gradient (navy to `RetroPalette.titleBarEnd`, leading to trailing)
    /// as a one-point-high strip.
    static func gradientImage() -> UIImage {
        let size = CGSize(width: gradientStripWidth, height: 1)
        let start = UIColor(retro: RetroPalette.titleBarStart)
        let end = UIColor(retro: RetroPalette.titleBarEnd)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let colors = [start.cgColor, end.cgColor] as CFArray
            let locations: [CGFloat] = [0, 1]
            let space = CGColorSpaceCreateDeviceRGB()
            start.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) else { return }
            context.cgContext.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: size.width, y: 0),
                options: []
            )
        }
    }

    /// The back button: a raised grey square with a black arrow pointing back, drawn in
    /// its own colours (`alwaysOriginal`) and mirrored in right-to-left layouts. Original
    /// artwork made of filled rectangles and one triangle.
    static func backIndicatorImage(side: CGFloat = RetroMetrics.barButtonSide) -> UIImage {
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat.preferred()
        let scale = Double(format.scale)
        let line = PixelAlignment.lineWidth(points: Double(RetroMetrics.lineWidth), scale: scale)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            UIColor(retro: RetroPalette.face).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let edges = RetroBevelGeometry.edges(
                width: Double(side), height: Double(side), lineWidth: line, style: .raised
            )
            for edge in edges {
                UIColor(retro: edge.tone.color).setFill()
                context.fill(edge.rect.cgRect)
            }
            let middle = side / 2
            let halfHeight = side * 0.25
            let tipX = side * 0.30
            let baseX = side * 0.64
            let arrow = UIBezierPath()
            arrow.move(to: CGPoint(x: tipX, y: middle))
            arrow.addLine(to: CGPoint(x: baseX, y: middle - halfHeight))
            arrow.addLine(to: CGPoint(x: baseX, y: middle + halfHeight))
            arrow.close()
            UIColor(retro: RetroPalette.text).setFill()
            arrow.fill()
        }
        return image
            .imageFlippedForRightToLeftLayoutDirection()
            .withRenderingMode(.alwaysOriginal)
    }
}

extension View {
    /// Put this on every `NavigationStack` (tabs and sheets). The bar's own controls (the
    /// system back chevron if the drawn back button is ever not used, system bar buttons)
    /// become white on navy. Screens inside set the navy tint for their content again
    /// through `retroScreen()`, and sheets through `retroSheet()`.
    func retroNavigationContainer() -> some View {
        self.tint(RetroColor.titleText)
    }
}

/// A button of a navigation-bar toolbar: a small raised grey button with black content,
/// like the buttons of `RetroTitleBar`. The colours are explicit, so the bar's white tint
/// never reaches it; the hit target is 44 pt.
///
/// ```swift
/// .toolbar {
///     ToolbarItem(placement: .topBarTrailing) {
///         RetroBarButton("Done") { dismiss() }
///     }
/// }
/// ```
struct RetroBarButton: View {
    private let title: String
    private let systemImage: String?
    private let action: () -> Void

    /// A text button. Keep the title short (one word): the bar does not grow.
    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = nil
        self.action = action
    }

    /// A glyph button; `label` is what VoiceOver and the large content viewer say.
    init(systemImage: String, label: String, action: @escaping () -> Void) {
        self.title = label
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            RetroBarContent(title: title, systemImage: systemImage)
        }
        .buttonStyle(.retro(.titleBar))
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer()
    }
}

/// The resting look of `RetroBarButton` without a button around it: the label of a
/// toolbar `Menu` (`Menu { … } label: { RetroBarLabel(systemImage: "ellipsis", label: "More") }`).
struct RetroBarLabel: View {
    private let title: String
    private let systemImage: String?

    init(_ title: String) {
        self.title = title
        self.systemImage = nil
    }

    init(systemImage: String, label: String) {
        self.title = label
        self.systemImage = systemImage
    }

    var body: some View {
        RetroBarContent(title: title, systemImage: systemImage)
            .foregroundStyle(RetroColor.text)
            .padding(RetroMetrics.barButtonPadding)
            .frame(minWidth: RetroMetrics.titleBarButtonSide, minHeight: RetroMetrics.titleBarButtonSide)
            .retroBevel(.raised, fill: RetroColor.face)
            .frame(minWidth: RetroMetrics.minimumHitTarget, minHeight: RetroMetrics.minimumHitTarget)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer()
    }
}

/// Text or glyph of a bar button. The size is capped: a navigation bar has a fixed
/// height, larger text sizes get the large content viewer instead (like system bars).
private struct RetroBarContent: View {
    let title: String
    let systemImage: String?

    var body: some View {
        Group {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.heavy))
            } else {
                Text(title)
                    .font(.retroCaption)
                    .lineLimit(1)
                    .padding(.horizontal, RetroMetrics.spacingSmall)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

#Preview("Navigation bar") {
    NavigationStack {
        Text("A pushed screen")
            .font(.retroBody)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Living Room")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    RetroBarButton("Done") {}
                }
            }
            .retroScreen()
    }
    .retroNavigationContainer()
}
