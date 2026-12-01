import SwiftUI
import ScanSpaceKit

@main
struct ScanSpaceApp: App {
    @State private var dependencies = AppDependencies.live()

    var body: some Scene {
        WindowGroup {
            RootTabView(dependencies: dependencies)
        }
    }
}
