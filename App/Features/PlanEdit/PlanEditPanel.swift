import SwiftUI
import ScanSpaceKit

/// What stands under the plan in the Edit Plan mode, in place of the room's list: the
/// selected element with its numbers and buttons, the furniture that no longer fits, the
/// note about load-bearing walls and the before/after switch. Everything a finger can do
/// on the plan can be done here, too. Never reads the live preview.
struct PlanEditPanel: View {
    let model: PlanEditorViewModel
    let editor: LayoutEditorViewModel?
    let typing: PlanEditTypingSession

    @FocusState private var focusedField: PlanEditField?

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                    PlanEditSaveErrorNote(model: model)
                    if !model.isShowingScan {
                        PlanEditPropertyGroup(model: model, typing: typing, focus: $focusedField)
                    }
                    if let editor {
                        PlanEditImpactNote(model: model, editor: editor)
                    }
                    RetroHint(PlanEditText.safetyNote)
                    PlanBeforeAfterGroup(model: model)
                }
                .padding(RetroMetrics.windowPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(RetroColor.face)
            .onChange(of: focusedField) { left, entered in
                if let left { typing.commit(left, in: model) }
                typing.focus(entered)
                // The plan shrinks when the keyboard comes up; keep the field in sight.
                if let entered { scroller.scrollTo(entered, anchor: .center) }
            }
        }
        .keyboardDoneButton()
        .onChange(of: model.selection) { _, selection in typing.selectionDidChange(to: selection) }
        .onDisappear { typing.reset() }
    }
}

/// The selected element: its name, numbers and buttons.
private struct PlanEditPropertyGroup: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession
    let focus: FocusState<PlanEditField?>.Binding

    var body: some View {
        if let properties = model.properties {
            RetroGroupBox(properties.title) {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    ForEach(properties.rows) { row in
                        PlanEditValueField(
                            row: row, selection: model.selection, typing: typing, focus: focus,
                            onSubmit: { typing.commit(row.field, in: model) }
                        )
                        .id(row.field)
                    }
                    if properties.canLock {
                        PlanEditWallOptions(model: model, typing: typing, properties: properties)
                    }
                    if properties.canFlipSwing {
                        PlanEditSwingButtons(model: model, typing: typing)
                    }
                    PlanEditNudgeBar(model: model, typing: typing)
                    if properties.canAddFeatures {
                        PlanEditAddToWall(model: model, typing: typing)
                    }
                    PlanEditCornerButtons(model: model, typing: typing)
                    if properties.canDelete {
                        Button {
                            typing.run(in: model) { model.deleteSelection() }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .buttonStyle(.retro(.normal, fillsWidth: true))
                        .accessibilityLabel("Delete \(properties.title)")
                    }
                }
            }
        } else {
            Text(PlanEditScreenText.nothingSelected)
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The lock, which end a typed length moves, and whether height and thickness go to the
/// whole room.
private struct PlanEditWallOptions: View {
    @Bindable var model: PlanEditorViewModel
    let typing: PlanEditTypingSession
    let properties: PlanEditProperties

    var body: some View {
        let model = self.model
        let typing = self.typing
        let isLocked = properties.isLocked
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            Toggle(
                PlanEditScreenText.lockLength,
                isOn: Binding(
                    get: { isLocked },
                    set: { lock in typing.run(in: model) { model.setLock(lock) } }
                )
            )
            .toggleStyle(.retroCheckbox)
            .accessibilityHint(PlanEditScreenText.lockHint)
            if let movingEnd = properties.movingEnd {
                Text(PlanEditScreenText.movingEndTitle)
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                PlanEditChoiceBar(
                    title: PlanEditScreenText.movingEndTitle,
                    options: PlanWallEnd.allCases.map { RetroRadioOption(PlanEditScreenText.title(of: $0), value: $0) },
                    selection: movingEnd,
                    // Not through `typing.run`: a length being typed must move the end
                    // that is chosen here, so it is applied afterwards.
                    onSelect: { model.setMovingEnd($0) }
                )
            }
            Toggle(PlanEditScreenText.appliesToRoom, isOn: $model.appliesWallSizeToRoom)
                .toggleStyle(.retroCheckbox)
        }
    }
}

private struct PlanEditSwingButtons: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession

    var body: some View {
        CaptureButtonRow {
            ForEach(DoorSwingFlip.allCases, id: \.self) { flip in
                Button(PlanEditScreenText.title(of: flip)) {
                    typing.run(in: model) { model.flipDoorSwing(flip) }
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .accessibilityHint(PlanEditScreenText.hint(of: flip))
            }
        }
    }
}

/// Moves the selection in steps: the way without dragging.
private struct PlanEditNudgeBar: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession

    @Environment(\.locale) private var locale

    var body: some View {
        let step = model.lengthUnit.format(meters: PlanEditorViewModel.nudgeStepMeters, locale: locale)
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Text("\(PlanEditScreenText.nudgeTitle) by \(step)")
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .accessibilityHidden(true)
            RetroToolbar {
                ForEach(PlanEditNudge.allCases) { nudge in
                    LayoutToolButton(nudge.title, systemImage: nudge.systemImage) {
                        typing.run(in: model) { model.nudgeSelection(dx: nudge.dx, dz: nudge.dz) }
                    }
                    .accessibilityHint(PlanEditScreenText.nudgeHint(step: step))
                }
            }
        }
    }
}

/// Adds to the selected wall without tapping the plan.
private struct PlanEditAddToWall: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Text(PlanEditScreenText.addToWallTitle)
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .accessibilityHidden(true)
            CaptureButtonRow {
                ForEach(FloorPlan.WallFeature.Kind.allCases, id: \.self) { kind in
                    Button(PlanEditScreenText.title(of: kind)) {
                        typing.run(in: model) { model.addFeatureToSelectedWall(kind) }
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .accessibilityLabel(PlanEditScreenText.addSpoken(kind))
                }
            }
            Button(PlanEditScreenText.addPartition) {
                typing.run(in: model) { model.addPartitionFromSelectedWall() }
            }
            .buttonStyle(.retro(.normal, fillsWidth: true))
            .accessibilityHint(PlanEditScreenText.addPartitionHint)
        }
    }
}

/// Goes from a wall to its corners and back, so a corner can be moved with the buttons.
private struct PlanEditCornerButtons: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession

    var body: some View {
        switch model.selection {
        case .wall(let wallID):
            CaptureButtonRow {
                ForEach(PlanWallEnd.allCases, id: \.self) { end in
                    Button(PlanEditScreenText.cornerTitle(end)) {
                        select(.corner(wallID: wallID, end: end))
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .accessibilityHint("Selects the corner, so you can move it.")
                }
            }
        case .corner(let wallID, _):
            Button("Back to the Wall") { select(.wall(wallID)) }
                .buttonStyle(.retro(.normal, fillsWidth: true))
        case .feature, nil:
            EmptyView()
        }
    }

    private func select(_ selection: PlanEditSelection) {
        typing.run(in: model) { model.select(selection) }
    }
}
