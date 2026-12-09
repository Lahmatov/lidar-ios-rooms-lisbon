import SwiftUI

/// Button alternatives to the drag and pinch gestures of a 3D viewer: rotate, zoom, reset.
/// Drawn as a retro toolbar; falls back to a horizontal scroll when the buttons do not fit
/// (large text sizes, small screens).
struct ViewerControlBar: View {
    let onCommand: (ViewerCommand) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            toolbar
            ScrollView(.horizontal, showsIndicators: false) { toolbar }
        }
    }

    private var toolbar: some View {
        RetroToolbar {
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
        .buttonStyle(.retroToolbar)
        .frame(minWidth: RetroMetrics.minimumHitTarget, minHeight: RetroMetrics.minimumHitTarget)
    }
}

#Preview {
    ViewerControlBar { _ in }
        .background(RetroColor.face)
}
