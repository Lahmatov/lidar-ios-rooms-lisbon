import SwiftUI
import ScanSpaceKit

struct RootTabView: View {
    let dependencies: AppDependencies

    @State private var objectsViewModel: ScanListViewModel
    @State private var roomsViewModel: ScanListViewModel
    @State private var settingsViewModel: SettingsViewModel

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        _objectsViewModel = State(initialValue: ScanListViewModel(kind: .object, store: dependencies.scanStore))
        _roomsViewModel = State(initialValue: ScanListViewModel(kind: .room, store: dependencies.scanStore))
        _settingsViewModel = State(initialValue: SettingsViewModel(
            secrets: dependencies.secretStore,
            settingsStore: dependencies.settingsStore
        ))
    }

    var body: some View {
        TabView {
            Tab("Objects", systemImage: "cube.transparent") {
                ScanListScreen(viewModel: objectsViewModel, capabilities: dependencies.captureCapabilities)
            }
            Tab("Rooms", systemImage: "square.split.bottomrightquarter") {
                ScanListScreen(viewModel: roomsViewModel, capabilities: dependencies.captureCapabilities)
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsScreen(viewModel: settingsViewModel)
            }
        }
    }
}

#Preview {
    RootTabView(dependencies: .preview(scans: [.object: ["Mug", "Vase"]]))
}
