#if canImport(RoomPlan) && !targetEnvironment(simulator)
import RoomPlan
import SwiftUI
import UIKit

/// Shows the controller's single `RoomCaptureView`. The same view instance is returned
/// for every room, so all rooms are scanned in one AR session.
struct RoomCaptureViewContainer: UIViewRepresentable {
    let controller: LiveRoomCaptureController

    func makeUIView(context: Context) -> RoomCaptureView {
        controller.captureView
    }

    func updateUIView(_ uiView: RoomCaptureView, context: Context) {
        // The controller drives the session; nothing to update from SwiftUI.
    }
}
#endif
