import SwiftUI
import ScanSpaceKit

/// Shown from the "New scan" button when capture can't start from the list screen.
/// Object capture on a supported device uses `NewObjectScanFlow` instead, so this sheet
/// only explains the unsupported case for objects and says room scanning is still to come.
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

    /// Only reached for rooms: a supported object scan is handled by `NewObjectScanFlow`.
    private var comingSoonText: String {
        "Your iPhone supports room scanning, which is coming in a future update."
    }
}

#Preview("Unsupported") {
    CaptureAvailabilityView(kind: .object, isSupported: false)
}

#Preview("Room, supported") {
    CaptureAvailabilityView(kind: .room, isSupported: true)
}
