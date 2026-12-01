import SwiftUI
import ScanSpaceKit

struct RootTabView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("Objects", systemImage: "cube.transparent") {
                ScanListScreen(viewModel: model.objects, capabilities: model.dependencies.captureCapabilities)
            }
            Tab("Rooms", systemImage: "square.split.bottomrightquarter") {
                ScanListScreen(viewModel: model.rooms, capabilities: model.dependencies.captureCapabilities)
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsScreen(viewModel: model.settings)
            }
        }
    }
}

#Preview {
    RootTabView(model: AppModel(dependencies: .preview(scans: [.object: ["Mug", "Vase"]])))
}
