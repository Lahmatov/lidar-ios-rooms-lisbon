import SwiftUI
import ScanSpaceKit

// TODO(Phase 4 stretch): AR preview of a layout with ARKit world tracking.
// Place the open layout's `PlacedFurnitureSolid`s in the real room: align the scan's
// coordinate system with the live session (e.g. by tapping two known wall corners), then
// show each item's model or box at its plan pose. ARKit must stay in App/ (never in
// ScanSpaceKit) and be guarded with `#if !targetEnvironment(simulator)`. Not implemented
// yet, so this file deliberately imports no ARKit.

/// A disabled "Preview in AR (coming later)" row, so the planned feature is visible but
/// cannot be started. Drawn as an etched, empty frame (not a button), in full-contrast text.
struct LayoutARPreviewPlaceholder: View {
    var body: some View {
        Label("Preview in AR (coming later)", systemImage: "arkit")
            .font(.retroBody)
            .foregroundStyle(RetroColor.text)
            .padding(.horizontal, RetroMetrics.windowPadding)
            .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
            .retroBevel(.etched, fill: nil)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Preview in AR")
            .accessibilityValue("Coming later")
            .accessibilityAddTraits(.isStaticText)
    }
}

#Preview {
    LayoutARPreviewPlaceholder()
        .padding()
        .background(RetroColor.face)
}
