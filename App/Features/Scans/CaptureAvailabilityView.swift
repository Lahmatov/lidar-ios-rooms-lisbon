import SwiftUI
import ScanSpaceKit

/// Shown from the "New scan" button on devices that can't capture this kind of scan
/// (no LiDAR, or the Simulator). Supported devices go straight to the capture flows.
struct CaptureAvailabilityView: View {
    let kind: ScanKind

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                UnsupportedCaptureMessage.title(for: kind),
                systemImage: "exclamationmark.triangle",
                description: Text(UnsupportedCaptureMessage.body(for: kind))
            )
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#Preview("Objects") {
    CaptureAvailabilityView(kind: .object)
}

#Preview("Rooms") {
    CaptureAvailabilityView(kind: .room)
}
