import SwiftUI
import ScanSpaceKit

@main
struct ScanSpaceApp: App {
    @State private var model: AppModel

    init() {
        // First, so the hitch watchdog and the launch fallback clock start as early as
        // possible (Phase 7, docs/adr/0003).
        PerformanceProbe.shared.start()
        _model = State(initialValue: AppModel(dependencies: .live()))
    }

    var body: some Scene {
        WindowGroup {
            // `RootTabView` is the one place that sets `\.graphicsQuality`, marks the
            // first frame and forwards the scene phase to the probe.
            RootTabView(model: model)
        }
    }
}
