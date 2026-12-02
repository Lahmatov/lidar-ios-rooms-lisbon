import SwiftUI

// TODO(Phase 4 stretch): AR preview of a layout with ARKit world tracking.
// Place the open layout's `PlacedFurnitureSolid`s in the real room: align the scan's
// coordinate system with the live session (e.g. by tapping two known wall corners), then
// show each item's model or box at its plan pose. ARKit must stay in App/ (never in
// ScanSpaceKit) and be guarded with `#if !targetEnvironment(simulator)`. Not implemented
// yet, so this file deliberately imports no ARKit.

/// A disabled "Preview in AR (coming later)" row, so the planned feature is visible but
/// cannot be started.
struct LayoutARPreviewPlaceholder: View {
    var body: some View {
        Label("Preview in AR (coming later)", systemImage: "arkit")
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Preview in AR")
            .accessibilityValue("Coming later")
            .accessibilityAddTraits(.isStaticText)
    }
}

#Preview {
    Form {
        LayoutARPreviewPlaceholder()
    }
}
