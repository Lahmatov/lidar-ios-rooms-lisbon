import SwiftUI
import ScanSpaceKit

/// Shown from the "New scan" button on devices that can't capture this kind of scan
/// (no LiDAR, or the Simulator). Supported devices go straight to the capture flows.
struct CaptureAvailabilityView: View {
    let kind: ScanKind

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            RetroWindow(UnsupportedCaptureMessage.title(for: kind), onClose: { dismiss() }) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        RetroMessageIcon(kind: .warning)
                        Text(UnsupportedCaptureMessage.body(for: kind))
                            .font(.retroBody)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    HStack {
                        Spacer(minLength: 0)
                        Button("Done") { dismiss() }
                            .buttonStyle(.retroDefault)
                    }
                }
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(RetroColor.face)
        .retroSheet()
    }
}

#Preview("Objects") {
    CaptureAvailabilityView(kind: .object)
}

#Preview("Rooms") {
    CaptureAvailabilityView(kind: .room)
}
