import SwiftUI
import UIKit
import ScanSpaceKit

/// Shows a capture flow only once the app may use the camera. Without permission it
/// explains how to turn the camera on, and the capture never starts (no empty scan).
struct CameraAccessGate<Content: View>: View {
    private let onClose: @MainActor () -> Void
    private let content: Content

    @State private var viewModel = CameraAccessViewModel(authorizer: DeviceCameraAuthorizer())
    @Environment(\.openURL) private var openURL

    init(onClose: @escaping @MainActor () -> Void, @ViewBuilder content: () -> Content) {
        self.onClose = onClose
        self.content = content()
    }

    var body: some View {
        Group {
            switch viewModel.state {
            case .checking:
                Color.black.ignoresSafeArea()
            case .granted:
                content
            case .denied:
                deniedContent
            }
        }
        .task { await viewModel.check() }
    }

    private var deniedContent: some View {
        RetroEmptyState(
            CameraAccessViewModel.deniedTitle,
            message: CameraAccessViewModel.deniedMessage,
            kind: .warning
        ) {
            VStack(spacing: RetroMetrics.spacing) {
                Button("Open Settings") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    openURL(url)
                }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                Button("Close") { onClose() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        }
        .background { RetroColor.desktop.ignoresSafeArea() }
    }
}
