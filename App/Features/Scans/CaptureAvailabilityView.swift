import SwiftUI
import ScanSpaceKit

/// Shown from the "New scan" button. In Phase 1 capture itself is not implemented
/// yet, so on a supported device it says so; on an unsupported device it explains why.
struct CaptureAvailabilityView: View {
    let kind: ScanKind
    let isSupported: Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if isSupported {
                    ContentUnavailableView(
                        "Coming soon",
                        systemImage: "hammer",
                        description: Text(comingSoonText)
                    )
                } else {
                    ContentUnavailableView(
                        UnsupportedCaptureMessage.title(for: kind),
                        systemImage: "exclamationmark.triangle",
                        description: Text(UnsupportedCaptureMessage.body(for: kind))
                    )
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var comingSoonText: String {
        switch kind {
        case .object: "This device supports Object Capture. Scanning arrives in Phase 2."
        case .room: "This device supports RoomPlan. Room scanning arrives in Phase 3."
        }
    }
}

#Preview("Unsupported") {
    CaptureAvailabilityView(kind: .object, isSupported: false)
}
