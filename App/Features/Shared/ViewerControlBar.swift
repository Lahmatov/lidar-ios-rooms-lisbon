import SwiftUI

/// Button alternatives to the drag and pinch gestures of a 3D viewer: rotate, zoom, reset.
/// Falls back to a horizontal scroll when the buttons do not fit (large text sizes, small screens).
struct ViewerControlBar: View {
    let onCommand: (ViewerCommand) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            controlButtons
            ScrollView(.horizontal, showsIndicators: false) { controlButtons }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var controlButtons: some View {
        HStack(spacing: 8) {
            controlButton("Rotate left", "arrow.left", .rotateLeft)
            controlButton("Rotate right", "arrow.right", .rotateRight)
            controlButton("Rotate up", "arrow.up", .rotateUp)
            controlButton("Rotate down", "arrow.down", .rotateDown)
            controlButton("Zoom in", "plus.magnifyingglass", .zoomIn)
            controlButton("Zoom out", "minus.magnifyingglass", .zoomOut)
            controlButton("Reset view", "arrow.counterclockwise", .reset)
        }
    }

    private func controlButton(_ title: LocalizedStringKey, _ symbol: String, _ command: ViewerCommand) -> some View {
        Button {
            onCommand(command)
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .frame(minWidth: Self.minimumTarget, minHeight: Self.minimumTarget)
    }

    /// Apple's minimum touch target.
    private static let minimumTarget: CGFloat = 44
}

#Preview {
    ViewerControlBar { _ in }
}
