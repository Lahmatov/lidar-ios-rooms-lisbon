import SwiftUI
import ScanSpaceKit
#if !targetEnvironment(simulator)
import RealityKit
#endif

/// The camera picture with the furniture in it: the `ARView` of a session made by
/// `ARTryOnPlatform.makeSession`. Plain black for any other session (a fake, the
/// Simulator).
///
/// One accessibility element: the caller sets its label and value from outside. The
/// `ARView`'s own subviews are hidden from assistive technologies.
struct ARTryOnCameraView: View {
    private let session: any ARTryOnSessionControlling

    init(session: any ARTryOnSessionControlling) {
        self.session = session
    }

    var body: some View {
        cameraContent
            .accessibilityElement(children: .ignore)
    }

    @ViewBuilder private var cameraContent: some View {
        #if targetEnvironment(simulator)
        Color.black
        #else
        if let live = session as? LiveARTryOnSession {
            ARTryOnViewContainer(session: live)
        } else {
            Color.black
        }
        #endif
    }
}

#if !targetEnvironment(simulator)
/// Hosts the session's one `ARView`. The session drives it; SwiftUI only shows it.
private struct ARTryOnViewContainer: UIViewRepresentable {
    let session: LiveARTryOnSession

    func makeUIView(context: Context) -> ARView {
        session.arView
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        // Nothing to update from SwiftUI.
    }
}
#endif
