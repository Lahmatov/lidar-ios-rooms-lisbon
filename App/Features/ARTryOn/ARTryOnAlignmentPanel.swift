import Observation
import SwiftUI
import ScanSpaceKit

/// The bottom panel's own state. Kept above the panel, because the panel switches between
/// a plain and a scrolling copy of its content, and a copy forgets its `@State`.
@MainActor
@Observable
final class ARTryOnPanelState {
    /// Which corner a tap on the small plan changes.
    var cornerSlot: ARTryOnViewModel.CornerSlot = .first
    var isConfirmingApply = false
    /// What the last "Apply to layout" did.
    var applyResult: String?
}

/// "Whole layout": marking the corners, then the items, "Apply to layout" and the fine
/// adjustment of the whole plan. The step's text is above it, in the panel.
struct ARTryOnAlignmentPanel: View {
    let model: ARTryOnViewModel
    let panelState: ARTryOnPanelState
    /// There is a layout editor to hand moved items to.
    let canApply: Bool
    let unit: LengthUnit

    var body: some View {
        let model = self.model
        switch model.alignmentStep {
        case .notStarted:
            Button(ARTryOnTexts.alignButton) { model.beginAlignment() }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        case .markFirst, .markSecond:
            ARTryOnMarkingControls(model: model, panelState: panelState)
        case .failed:
            Button(ARTryOnTexts.markAgainButton) { model.markAgain() }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        case .aligned:
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                ARTryOnItemControls(model: model, unit: unit)
                if canApply {
                    ARTryOnApplyControls(model: model, panelState: panelState)
                }
                ARTryOnAdjustGroup(model: model)
                Button(ARTryOnTexts.markAgainButton) { model.markAgain() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        }
    }
}

/// The mark button first (it must be in reach without scrolling), then the small plan and
/// the choices that change what is marked.
private struct ARTryOnMarkingControls: View {
    let model: ARTryOnViewModel
    let panelState: ARTryOnPanelState

    var body: some View {
        let model = self.model
        let usesWall = model.usesWallDirection
        let shownSlot: ARTryOnViewModel.CornerSlot = usesWall ? .first : panelState.cornerSlot
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            if let title = ARTryOnTexts.markButton(model.alignmentStep, usesWallDirection: usesWall) {
                Button(title) { model.markAtScreenCenter() }
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            }
            ARTryOnMiniPlan(
                rooms: shownRooms,
                corners: model.corners,
                firstID: model.firstCorner?.id,
                secondID: usesWall ? nil : model.secondCorner?.id,
                wall: model.highlightedWall,
                hint: ARTryOnTexts.cornerHint(shownSlot),
                onSelect: { model.selectCorner($0, slot: shownSlot) }
            )
            if !usesWall {
                slotButtons
            }
            Toggle(
                ARTryOnTexts.wallDirectionTitle,
                isOn: Binding(get: { model.usesWallDirection }, set: { model.useWallDirection($0) })
            )
            .toggleStyle(.retroCheckbox)
            .accessibilityHint(ARTryOnTexts.wallDirectionHint)
            if model.alignmentRooms.count > 1 {
                roomPicker
            }
        }
    }

    private var shownRooms: [FloorPlan.Room] {
        guard let id = model.alignmentRoomID else { return model.alignmentRooms }
        return model.alignmentRooms.filter { $0.id == id }
    }

    private var slotButtons: some View {
        let panelState = self.panelState
        return CaptureButtonRow {
            ForEach(ARTryOnViewModel.CornerSlot.allCases) { slot in
                let isChosen = panelState.cornerSlot == slot
                Button(ARTryOnTexts.changeCornerButton(slot)) { panelState.cornerSlot = slot }
                    .buttonStyle(.retro(.normal, isOn: isChosen, fillsWidth: true))
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private var roomPicker: some View {
        let model = self.model
        let all = RetroRadioOption<UUID?>(ARTryOnTexts.allRooms, value: nil)
        return RetroMenuPicker(
            ARTryOnTexts.roomPickerTitle,
            selection: Binding(get: { model.alignmentRoomID }, set: { model.selectAlignmentRoom($0) }),
            options: [all] + model.alignmentRooms.map { RetroRadioOption<UUID?>($0.name, value: $0.id) }
        )
    }
}

/// Shifts, turns and raises the whole plan in small steps.
private struct ARTryOnAdjustGroup: View {
    let model: ARTryOnViewModel

    private static let subject = "the plan"

    var body: some View {
        let model = self.model
        let raiseStep = ARTryOnViewModel.alignmentRaiseStepMeters
        RetroGroupBox(ARTryOnTexts.adjustTitle) {
            VStack(spacing: RetroMetrics.spacingSmall) {
                ARTryOnMovePad(
                    subject: Self.subject,
                    step: ARTryOnViewModel.alignmentNudgeStepMeters,
                    turnStep: ARTryOnViewModel.alignmentTurnStepDegrees,
                    onMove: { model.nudgeAlignment(right: $0, forward: $1) },
                    onTurn: { model.turnAlignment(byDegrees: $0) }
                )
                CaptureButtonRow {
                    Button("Raise") { model.raiseAlignment(by: raiseStep) }
                        .buttonStyle(.retro(.normal, fillsWidth: true))
                        .accessibilityLabel("Raise \(Self.subject)")
                        .accessibilityHint("Lifts the whole plan by a centimetre.")
                    Button("Lower") { model.raiseAlignment(by: -raiseStep) }
                        .buttonStyle(.retro(.normal, fillsWidth: true))
                        .accessibilityLabel("Lower \(Self.subject)")
                        .accessibilityHint("Lowers the whole plan by a centimetre.")
                }
            }
        }
    }
}

/// The "Apply to layout" button and what it did the last time.
private struct ARTryOnApplyControls: View {
    let model: ARTryOnViewModel
    let panelState: ARTryOnPanelState

    var body: some View {
        let panelState = self.panelState
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Button(ARTryOnTexts.applyButton) { panelState.isConfirmingApply = true }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .disabled(!model.canApplyToLayout)
            if let result = panelState.applyResult {
                RetroStatusCell(result)
            }
        }
    }
}

/// Asks before the layout changes, then hands the moved items to the layout editor as one
/// edit that the plan's Undo takes back.
struct ARTryOnApplyDialog: ViewModifier {
    let model: ARTryOnViewModel
    let editor: LayoutEditorViewModel?
    @Bindable var panelState: ARTryOnPanelState

    func body(content: Content) -> some View {
        content
            .retroMessageBox(
                ARTryOnTexts.applyTitle,
                isPresented: $panelState.isConfirmingApply,
                kind: .question,
                message: ARTryOnTexts.applyQuestion(count: model.movedItemCount),
                actions: [
                    RetroMessageBoxAction(ARTryOnTexts.applyConfirm, role: .defaultAction) { apply() },
                    RetroMessageBoxAction(ARTryOnTexts.applyCancel, role: .cancel),
                ]
            )
            .onChange(of: model.hasMovedItems) { _, hasMoved in
                // The result is about the last time, not about what was moved since.
                if hasMoved { panelState.applyResult = nil }
            }
    }

    private func apply() {
        guard let editor else { return }
        let count = editor.applyMovedPlacements(model.movedPlacementPoses())
        if count > 0 { model.didApplyToLayout() }
        let text = ARTryOnTexts.applyResult(count: count)
        panelState.applyResult = text
        AccessibilityNotification.Announcement(text).post()
    }
}
