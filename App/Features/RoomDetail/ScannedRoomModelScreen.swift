import SwiftUI
import ScanSpaceKit

/// RoomPlan's own `room.usdz`, shown with the shared 3D viewer.
struct ScannedRoomModelScreen: View {
    let url: URL
    let name: String

    @State private var viewerRequest: ViewerCommandRequest?
    @State private var viewerError: String?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ModelViewer(
                    source: .usdz(url),
                    commandRequest: viewerRequest,
                    onLoadFailed: { viewerError = $0 }
                )
                if let viewerError {
                    RetroEmptyState("Can't show the model", message: viewerError, kind: .error)
                        .background(RetroColor.desktop)
                }
            }
            .retroSunkenFrame(fill: RetroColor.desktop)
            .padding(RetroMetrics.windowPadding)
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Scanned 3D model of \(name)")
            .accessibilityValue(viewerError ?? "")
            .accessibilityHint("Swipe up or down to rotate the model. Use the buttons below to rotate or zoom.")
            .accessibilityAddTraits(.isImage)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: send(.rotateRight)
                case .decrement: send(.rotateLeft)
                @unknown default: break
                }
            }

            ViewerControlBar { send($0) }
        }
        .retroScreen()
        .navigationTitle("Scanned model")
    }

    private func send(_ command: ViewerCommand) {
        viewerRequest = ViewerCommandRequest(id: (viewerRequest?.id ?? 0) + 1, command: command)
    }
}
