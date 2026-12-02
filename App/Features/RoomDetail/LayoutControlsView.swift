import SwiftUI
import ScanSpaceKit

/// Buttons for the selected item: the snap picker, rotate left/right, nudge in four
/// directions and delete. The non-gesture alternative to dragging and rotating on the
/// plan; every control is at least 44 pt and has a VoiceOver label.
struct LayoutControlsView: View {
    @Bindable var viewModel: LayoutEditorViewModel

    @ScaledMetric(relativeTo: .body) private var buttonSize: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Rotation snap", selection: $viewModel.snap) {
                ForEach(RotationSnap.allCases) { snap in
                    Text(snap.title)
                        .accessibilityLabel(Self.spokenTitle(of: snap))
                        .tag(snap)
                }
            }
            .pickerStyle(.segmented)

            selectionTitle

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    rotateButtons
                    Spacer(minLength: 8)
                    nudgeButtons
                    Spacer(minLength: 8)
                    deleteButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        rotateButtons
                        Spacer()
                        deleteButton
                    }
                    HStack(spacing: 8) {
                        nudgeButtons
                    }
                }
            }
            .disabled(!hasSelection)
        }
        .padding(.vertical, 4)
    }

    private var hasSelection: Bool { viewModel.selectedPlacement != nil && viewModel.canEdit }

    @ViewBuilder
    private var selectionTitle: some View {
        if let resolved = viewModel.selectedResolved {
            Text(resolved.item.name)
                .font(.headline)
                .accessibilityLabel("Selected: \(viewModel.accessibilityDescription(forPlacement: resolved.id))")
        } else {
            Text("Tap a piece of furniture on the plan to move or turn it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var rotateButtons: some View {
        Group {
            controlButton("Rotate left", systemImage: "rotate.left") {
                viewModel.rotateSelected(byDegrees: viewModel.rotationStepDegrees)
            }
            controlButton("Rotate right", systemImage: "rotate.right") {
                viewModel.rotateSelected(byDegrees: -viewModel.rotationStepDegrees)
            }
        }
    }

    private var nudgeButtons: some View {
        let step = LayoutEditorViewModel.nudgeStepMeters
        return Group {
            controlButton("Move left", systemImage: "arrow.left") { viewModel.nudgeSelected(dx: -step, dz: 0) }
            controlButton("Move up", systemImage: "arrow.up") { viewModel.nudgeSelected(dx: 0, dz: -step) }
            controlButton("Move down", systemImage: "arrow.down") { viewModel.nudgeSelected(dx: 0, dz: step) }
            controlButton("Move right", systemImage: "arrow.right") { viewModel.nudgeSelected(dx: step, dz: 0) }
        }
    }

    private var deleteButton: some View {
        controlButton("Remove from layout", systemImage: "trash", role: .destructive) {
            viewModel.deleteSelected()
        }
    }

    private func controlButton(
        _ title: String,
        systemImage: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Image(systemName: systemImage)
                .frame(minWidth: buttonSize, minHeight: buttonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        // An explicit button style keeps each button's tap separate inside a Form row.
        .accessibilityLabel(title)
        .help(title)
    }

    private static func spokenTitle(of snap: RotationSnap) -> String {
        switch snap {
        case .off: "Free rotation"
        case .fine: "Snap to 15 degrees"
        case .rightAngle: "Snap to 90 degrees"
        }
    }
}
