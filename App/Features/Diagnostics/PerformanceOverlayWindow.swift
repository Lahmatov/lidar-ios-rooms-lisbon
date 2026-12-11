import SwiftUI
import ScanSpaceKit

/// A small "Performance" window drawn over every screen while the setting is on
/// (docs/adr/0003, decision 1): frame rate now and lowest, the last hitch, the hitch count
/// and the three slowest recent operations. It reads `PerformanceMonitor.shared` once a
/// second (`TimelineView(.periodic)`), never per frame, and only the window itself takes
/// touches. VoiceOver gets the title bar's close button and one summary element.
struct PerformanceOverlayWindow: View {
    let onClose: () -> Void

    /// Seconds between two readings of the monitor.
    static let refreshInterval: TimeInterval = 1
    /// Width at the default text size; it grows with Dynamic Type (up to the screen).
    static let baseMaximumWidth: CGFloat = 250

    @ScaledMetric(relativeTo: .footnote) private var maximumWidth = PerformanceOverlayWindow.baseMaximumWidth

    var body: some View {
        RetroWindow("Performance", contentPadding: RetroMetrics.insetPadding, onClose: onClose) {
            TimelineView(.periodic(from: .now, by: Self.refreshInterval)) { _ in
                PerformanceOverlayContent(summary: PerformanceOverlaySummary(snapshot: PerformanceMonitor.shared.snapshot()))
            }
        }
        // No Dynamic Type cap: the window gets wider and taller with the text, and its
        // lines wrap instead of being cut off.
        .frame(maxWidth: maximumWidth)
    }
}

private struct PerformanceOverlayContent: View {
    let summary: PerformanceOverlaySummary

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingTight) {
            Text(summary.frameRateText).font(.retroCaption.monospacedDigit())
            Text(summary.hitchCountText)
            Text(summary.lastHitchText)
            if summary.operations.isEmpty {
                Text("No operations yet")
            } else {
                ForEach(summary.operations) { operation in
                    HStack(alignment: .firstTextBaseline, spacing: RetroMetrics.spacingSmall) {
                        Text(operation.name)
                        Spacer(minLength: RetroMetrics.spacingSmall)
                        Text(operation.milliseconds + " ms").fixedSize()
                    }
                }
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .font(.retroSmall.monospacedDigit())
        .foregroundStyle(RetroColor.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Performance")
        .accessibilityValue(summary.accessibilityValue)
    }
}

#Preview("Performance overlay") {
    PerformanceOverlayWindow(onClose: {})
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .background(RetroColor.desktop)
}
