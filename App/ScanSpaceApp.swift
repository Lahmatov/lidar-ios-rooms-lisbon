import SwiftUI
import ScanSpaceKit

@main
struct ScanSpaceApp: App {
    @State private var model = AppModel(dependencies: .live())

    var body: some Scene {
        WindowGroup {
            RootTabView(model: model)
        }
    }
}
