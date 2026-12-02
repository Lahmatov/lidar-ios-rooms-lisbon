import SwiftUI
import ScanSpaceKit

/// Controls for the selected item: the rotation snap picker, the snapping switches,
/// rotate left/right, nudge in four directions and delete. The non-gesture alternative to
/// dragging and rotating on the plan; every control is at least 44 pt and has a VoiceOver
/// label. Rotate, nudge and delete are off for a locked item. Undo, redo, duplicate and
/// lock are in `LayoutPlanToolbar`, above the plan.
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

            Toggle("Snap to walls", isOn: $viewModel.snapSettings.snapsToWalls)
            Toggle("Snap to furniture", isOn: $viewModel.snapSettings.snapsToItems)
            Toggle("Show distances", isOn: $viewModel.snapSettings.showsDimensions)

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
            .disabled(!viewModel.canTransformSelected)

            if viewModel.isSelectedLocked {
                Label("This item is locked. Unlock it to move, turn or remove it.", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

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
            // Removes the selected item and tells VoiceOver, like the plan's Delete action.
            LayoutEditAnnouncer.removeSelected(in: viewModel)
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
    }

    private static func spokenTitle(of snap: RotationSnap) -> String {
        switch snap {
        case .off: "Free rotation"
        case .fine: "Snap to 15 degrees"
        case .rightAngle: "Snap to 90 degrees"
        }
    }
}

/// Undo, redo, duplicate and lock/unlock, in one row above the plan. Reads only what the
/// buttons need (it does not read the live gesture state), so a drag does not redraw it.
/// Duplicate and lock/unlock confirm their result to VoiceOver (`LayoutEditAnnouncer`).
struct LayoutPlanToolbar: View {
    let viewModel: LayoutEditorViewModel

    @ScaledMetric(relativeTo: .body) private var buttonSize: CGFloat = 44

    var body: some View {
        let hasSelection = viewModel.selectedPlacement != nil
        let isLocked = viewModel.isSelectedLocked
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons(hasSelection: hasSelection, isLocked: isLocked) }
            VStack(alignment: .leading, spacing: 8) { buttons(hasSelection: hasSelection, isLocked: isLocked) }
        }
        .padding(.horizontal)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buttons(hasSelection: Bool, isLocked: Bool) -> some View {
        toolbarButton("Undo", systemImage: "arrow.uturn.backward", isEnabled: viewModel.canUndo && viewModel.canEdit) {
            viewModel.undo()
        }
        toolbarButton("Redo", systemImage: "arrow.uturn.forward", isEnabled: viewModel.canRedo && viewModel.canEdit) {
            viewModel.redo()
        }
        toolbarButton("Duplicate", systemImage: "plus.square.on.square", isEnabled: hasSelection && viewModel.canEdit) {
            LayoutEditAnnouncer.duplicateSelected(in: viewModel)
        }
        toolbarButton(
            isLocked ? "Unlock" : "Lock",
            systemImage: isLocked ? "lock.open" : "lock.fill",
            isEnabled: hasSelection && viewModel.canEdit
        ) {
            LayoutEditAnnouncer.toggleLockSelected(in: viewModel)
        }
    }

    private func toolbarButton(
        _ title: String,
        systemImage: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(minWidth: buttonSize, minHeight: buttonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .disabled(!isEnabled)
        .accessibilityLabel(title)
    }
}
