import SwiftUI
import ScanSpaceKit

struct RootTabView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("Objects", systemImage: "cube.transparent") {
                ScanListScreen(viewModel: model.objects, dependencies: model.dependencies)
            }
            Tab("Rooms", systemImage: "square.split.bottomrightquarter") {
                ScanListScreen(viewModel: model.rooms, dependencies: model.dependencies)
            }
            Tab("Catalog", systemImage: "sofa") {
                CatalogScreen(
                    furniture: model.dependencies.furniture,
                    settingsStore: model.dependencies.settingsStore
                )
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
