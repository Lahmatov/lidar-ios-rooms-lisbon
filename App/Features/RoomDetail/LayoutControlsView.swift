import SwiftUI
import ScanSpaceKit

/// Controls for the selected item: the rotation snap buttons, the snapping check boxes,
/// rotate left/right, nudge in four directions and delete. The non-gesture alternative to
/// dragging and rotating on the plan; every control is at least 44 pt and has a VoiceOver
/// label. Rotate, nudge and delete are off for a locked item. Undo, redo, duplicate and
/// lock are in `LayoutPlanToolbar`, above the plan.
///
/// Phase 7: retro toolbars of `.retroToolbar` buttons and check boxes. It never reads the
/// live gesture state, so a drag does not redraw it.
struct LayoutControlsView: View {
    @Bindable var viewModel: LayoutEditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            RotationSnapToolbar(viewModel: viewModel)

            Toggle("Snap to walls", isOn: $viewModel.snapSettings.snapsToWalls)
                .toggleStyle(.retroCheckbox)
            Toggle("Snap to furniture", isOn: $viewModel.snapSettings.snapsToItems)
                .toggleStyle(.retroCheckbox)
            Toggle("Show distances", isOn: $viewModel.snapSettings.showsDimensions)
                .toggleStyle(.retroCheckbox)

            selectionTitle

            ViewThatFits(in: .horizontal) {
                RetroToolbar {
                    rotateButtons
                    Spacer(minLength: RetroMetrics.spacing)
                    nudgeButtons
                    Spacer(minLength: RetroMetrics.spacing)
                    deleteButton
                }
                VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                    RetroToolbar {
                        rotateButtons
                        Spacer(minLength: RetroMetrics.spacing)
                        deleteButton
                    }
                    RetroToolbar {
                        nudgeButtons
                    }
                }
            }
            .disabled(!viewModel.canTransformSelected)

            if viewModel.isSelectedLocked {
                Label("This item is locked. Unlock it to move, turn or remove it.", systemImage: "lock.fill")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, RetroMetrics.spacingSmall)
    }

    @ViewBuilder
    private var selectionTitle: some View {
        if let resolved = viewModel.selectedResolved {
            Text(resolved.item.name)
                .font(.retroCaption)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Selected: \(viewModel.accessibilityDescription(forPlacement: resolved.id))")
        } else {
            Text("Tap a piece of furniture on the plan to move or turn it.")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var rotateButtons: some View {
        Group {
            LayoutToolButton("Rotate left", systemImage: "rotate.left") {
                viewModel.rotateSelected(byDegrees: viewModel.rotationStepDegrees)
            }
            LayoutToolButton("Rotate right", systemImage: "rotate.right") {
                viewModel.rotateSelected(byDegrees: -viewModel.rotationStepDegrees)
            }
        }
    }

    private var nudgeButtons: some View {
        let step = LayoutEditorViewModel.nudgeStepMeters
        return Group {
            LayoutToolButton("Move left", systemImage: "arrow.left") { viewModel.nudgeSelected(dx: -step, dz: 0) }
            LayoutToolButton("Move up", systemImage: "arrow.up") { viewModel.nudgeSelected(dx: 0, dz: -step) }
            LayoutToolButton("Move down", systemImage: "arrow.down") { viewModel.nudgeSelected(dx: 0, dz: step) }
            LayoutToolButton("Move right", systemImage: "arrow.right") { viewModel.nudgeSelected(dx: step, dz: 0) }
        }
    }

    private var deleteButton: some View {
        LayoutToolButton("Remove from layout", systemImage: "trash") {
            // Removes the selected item and tells VoiceOver, like the plan's Delete action.
            LayoutEditAnnouncer.removeSelected(in: viewModel)
        }
    }
}

/// The rotation snap as three toggled tool buttons (Free, 15°, 90°). Each keeps its spoken
/// title ("Free rotation", …) and the selected one is marked as selected for VoiceOver.
private struct RotationSnapToolbar: View {
    let viewModel: LayoutEditorViewModel

    var body: some View {
        let selected = viewModel.snap
        RetroToolbar {
            ForEach(RotationSnap.allCases) { snap in
                Button {
                    viewModel.snap = snap
                } label: {
                    Text(snap.title)
                }
                .buttonStyle(.retro(.toolbar, isOn: snap == selected))
                .accessibilityLabel(LayoutControlsText.spokenTitle(of: snap))
                .accessibilityAddTraits(snap == selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rotation snap")
    }
}

/// An icon-only tool button with its VoiceOver label; `isOn` draws a toggled tool pressed in.
struct LayoutToolButton: View {
    private let title: String
    private let systemImage: String
    private let isOn: Bool
    private let action: () -> Void

    init(_ title: String, systemImage: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
        }
        .buttonStyle(.retro(.toolbar, isOn: isOn))
        .accessibilityLabel(title)
    }
}

/// Undo, redo, duplicate and lock/unlock, in one toolbar above the plan. Reads only what
/// the buttons need (it does not read the live gesture state), so a drag does not redraw
/// it. Duplicate and lock/unlock confirm their result to VoiceOver (`LayoutEditAnnouncer`).
/// Lock is a toggled tool: pressed in while the selected item is locked.
struct LayoutPlanToolbar: View {
    let viewModel: LayoutEditorViewModel

    var body: some View {
        let state = ToolState(
            canUndo: viewModel.canUndo && viewModel.canEdit,
            canRedo: viewModel.canRedo && viewModel.canEdit,
            canChangeSelection: viewModel.selectedPlacement != nil && viewModel.canEdit,
            isLocked: viewModel.isSelectedLocked
        )
        ViewThatFits(in: .horizontal) {
            toolbar(state)
            ScrollView(.horizontal, showsIndicators: false) { toolbar(state) }
        }
    }

    private struct ToolState {
        let canUndo: Bool
        let canRedo: Bool
        let canChangeSelection: Bool
        let isLocked: Bool
    }

    private func toolbar(_ state: ToolState) -> some View {
        RetroToolbar {
            LayoutToolButton("Undo", systemImage: "arrow.uturn.backward") { viewModel.undo() }
                .disabled(!state.canUndo)
            LayoutToolButton("Redo", systemImage: "arrow.uturn.forward") { viewModel.redo() }
                .disabled(!state.canRedo)
            LayoutToolButton("Duplicate", systemImage: "plus.square.on.square") {
                LayoutEditAnnouncer.duplicateSelected(in: viewModel)
            }
            .disabled(!state.canChangeSelection)
            LayoutToolButton(
                state.isLocked ? "Unlock" : "Lock",
                systemImage: state.isLocked ? "lock.fill" : "lock.open",
                isOn: state.isLocked
            ) {
                LayoutEditAnnouncer.toggleLockSelected(in: viewModel)
            }
            .disabled(!state.canChangeSelection)
        }
    }
}
