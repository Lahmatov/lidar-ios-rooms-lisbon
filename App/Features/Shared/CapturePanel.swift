import SwiftUI
import ScanSpaceKit

/// Building blocks of the camera overlays (object and room capture). The camera feed behind
/// them can be any brightness, so everything is an opaque retro panel with black text on
/// the face colour (or the tooltip yellow of `RetroHint`): no material, no transparency.

/// A raised grey panel with black text.
struct CapturePanel<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .foregroundStyle(RetroColor.text)
            .frame(maxWidth: .infinity)
            .retroRaisedPanel()
    }
}

/// A small raised badge that hugs its content (photo count, room number).
struct CaptureBadge<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .foregroundStyle(RetroColor.text)
            .retroRaisedPanel(padding: RetroMetrics.insetPadding)
    }
}

/// Buttons side by side, stacked at accessibility text sizes so the labels fit.
struct CaptureButtonRow<Content: View>: View {
    private let content: Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: RetroMetrics.spacing))
            : AnyLayout(HStackLayout(spacing: RetroMetrics.spacing))
        layout { content }
    }
}

/// The bottom panel of a camera overlay: scrolls instead of growing past the screen at
/// accessibility text sizes.
struct CaptureBottomPanel<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            panel
            ScrollView {
                panel
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var panel: some View {
        CapturePanel {
            VStack(spacing: RetroMetrics.spacing) {
                content
            }
        }
    }
}

/// Black screen with a centred busy box: "Starting camera…", "Saving images…".
struct CaptureBusyScreen: View {
    let caption: String

    var body: some View {
        RetroBusyView(caption)
            .padding(RetroMetrics.screenMargin)
    }
}

/// Dialog and sheet buttons: trailing-aligned in one row, stacked and full width at
/// accessibility text sizes so the labels wrap instead of truncating.
struct TrailingButtonRow<Content: View>: View {
    private let content: Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .trailing, spacing: RetroMetrics.spacing) { content }
        } else {
            HStack(spacing: RetroMetrics.spacing) {
                Spacer(minLength: 0)
                content
            }
        }
    }
}
