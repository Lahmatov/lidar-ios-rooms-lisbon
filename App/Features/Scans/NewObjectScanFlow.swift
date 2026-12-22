import SwiftUI
import ScanSpaceKit

/// Full-screen coordinator for a new object scan: capture first, then reconstruction.
///
/// The flow is presented as a `fullScreenCover` from the Objects tab. `onFinished` is called exactly once:
/// - `nil` when the user cancels during capture (nothing was saved, or the scan was discarded),
/// - the scan when reconstruction finishes or is cancelled (the scan keeps its images either way,
///   so "Create 3D model" can be retried later from the detail screen).
struct NewObjectScanFlow: View {
    private enum Step: Equatable {
        case capture
        case reconstruct(ScanMeta)
    }

    let store: any ScanStoring
    let onFinished: @MainActor (ScanMeta?) -> Void

    @State private var step: Step = .capture

    init(store: any ScanStoring, onFinished: @escaping @MainActor (ScanMeta?) -> Void) {
        self.store = store
        self.onFinished = onFinished
    }

    var body: some View {
        // A plain `switch` on `step` is deliberate: switching to `.reconstruct` removes
        // `ObjectCaptureScreen` from the hierarchy, which releases its `ObjectCaptureSession`.
        // Apple's guidance is to release the capture session before a `PhotogrammetrySession`
        // starts, otherwise both can compete for the camera and GPU.
        switch step {
        case .capture:
            ObjectCaptureScreen(
                store: store,
                onCompleted: { scan in step = .reconstruct(scan) },
                onCancelled: { onFinished(nil) }
            )
        case .reconstruct(let scan):
            ReconstructionScreen(
                scan: scan,
                store: store,
                onCompleted: { finished in onFinished(finished) },
                onCancelled: { onFinished(scan) }
            )
        }
    }
}
