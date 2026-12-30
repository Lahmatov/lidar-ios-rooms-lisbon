import SwiftUI
import ScanSpaceKit

/// Two or three exclusive choices side by side (stacked for large text). The chosen one
/// is pressed in and has a check mark, so it does not depend on colour.
struct PlanEditChoiceBar<Value: Hashable>: View {
    let title: String
    let options: [RetroRadioOption<Value>]
    let selection: Value
    let onSelect: (Value) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RetroMetrics.spacingSmall))
            : AnyLayout(HStackLayout(spacing: RetroMetrics.spacingSmall))
        layout {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    onSelect(option.value)
                } label: {
                    HStack(spacing: RetroMetrics.spacingSmall) {
                        if isSelected { Image(systemName: "checkmark") }
                        Text(option.title)
                    }
                }
                .buttonStyle(.retro(.normal, isOn: isSelected, fillsWidth: true))
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// "Changed from scan" with the before/after switch, the legend of the marks and what
/// counts as building work. Shown whenever the plan differs from the scan, in and out of
/// the Edit Plan mode. In 3D, which always shows the edited plan, without the switch.
struct PlanBeforeAfterGroup: View {
    let model: PlanEditorViewModel
    var showsSwitch = true

    var body: some View {
        if model.isChangedFromScan {
            RetroGroupBox(PlanEditText.changedFromScan) {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    if showsSwitch {
                        PlanEditChoiceBar(
                            title: PlanEditScreenText.comparisonTitle,
                            options: [
                                RetroRadioOption(PlanEditText.scannedPlanLabel, value: true),
                                RetroRadioOption(PlanEditText.editedPlanLabel, value: false),
                            ],
                            selection: model.showsScannedPlan,
                            onSelect: { model.showsScannedPlan = $0 }
                        )
                    }
                    PlanChangeLegendView(rows: PlanChangeLegend.rows(
                        demolishedCount: model.changes.demolishedWalls.count,
                        newCount: model.changes.newWalls.count
                    ))
                    RoomListFootnote(text: PlanEditText.correctionNote)
                }
            }
        }
    }
}

/// What the legend says, without a view.
enum PlanChangeLegend {
    struct Row: Identifiable, Equatable, Sendable {
        let mark: PlanChangeMarksLayer.Mark
        /// e.g. "Demolished: 1 wall, marked on the scanned plan".
        let text: String

        var id: String { mark.word }
    }

    /// One row per kind of wall works there is; empty without any.
    static func rows(demolishedCount: Int, newCount: Int) -> [Row] {
        var rows: [Row] = []
        if demolishedCount > 0 {
            rows.append(Row(
                mark: .demolished,
                text: "\(PlanEditText.demolishedLabel): \(walls(demolishedCount)), marked on the scanned plan"
            ))
        }
        if newCount > 0 {
            rows.append(Row(
                mark: .new, text: "\(PlanEditText.newLabel): \(walls(newCount)), marked on the edited plan"
            ))
        }
        return rows
    }

    private static func walls(_ count: Int) -> String {
        count == 1 ? "1 wall" : "\(count) walls"
    }
}

private struct PlanChangeLegendView: View {
    let rows: [PlanChangeLegend.Row]

    var body: some View {
        if rows.isEmpty {
            RoomListFootnote(text: PlanEditScreenText.noWallWorks)
        } else {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                ForEach(rows) { row in
                    HStack(spacing: RetroMetrics.spacing) {
                        PlanChangeSample(mark: row.mark)
                        RoomListFootnote(text: row.text)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A short piece of a marked wall, drawn exactly like on the plan.
private struct PlanChangeSample: View {
    let mark: PlanChangeMarksLayer.Mark

    private static let size = CGSize(width: 48, height: 20)
    private static let inset: CGFloat = 3
    private static let bandHeight: CGFloat = 10

    var body: some View {
        let mark = self.mark
        Canvas { context, size in
            let top = (size.height - Self.bandHeight) / 2
            let bottom = top + Self.bandHeight
            let left = Self.inset
            let right = size.width - Self.inset
            let band = [
                CGPoint(x: left, y: top), CGPoint(x: right, y: top),
                CGPoint(x: right, y: bottom), CGPoint(x: left, y: bottom),
            ]
            PlanChangeMarksLayer.draw(
                mark, band: band, center: CGPoint(x: size.width / 2, y: size.height / 2), in: context
            )
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }
}

// MARK: - Notices

/// What the user should know about the edited plan's file, with the way out when there is
/// one.
struct PlanEditNoticeView: View {
    let notice: PlanEditNotice
    let onSetAside: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Label(notice.message, systemImage: "exclamationmark.triangle.fill")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if notice.canSetAside {
                Button("Set Aside…", action: onSetAside)
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .accessibilityLabel("Set aside")
                    .accessibilityHint("Asks first. The file is kept in the room's folder.")
            }
        }
    }
}

/// Why Edit Plan is off, next to its button. Nothing while the plan can be edited.
struct PlanEditBlockedNote: View {
    let model: PlanEditorViewModel

    var body: some View {
        if !model.canEdit, let notice = model.notice {
            PlanEditNoticeView(notice: notice) { model.requestSetAside() }
        }
    }
}

/// A failed save: the edits are still there, and the user can try again.
struct PlanEditSaveErrorNote: View {
    let model: PlanEditorViewModel

    var body: some View {
        if let error = model.saveError {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.errorText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Problem: \(error)")
                Button("Save Again") { model.flush() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        }
    }
}

/// How many placed items no longer fit after the plan was changed. Reads the validation
/// report, so nothing else has to.
struct PlanEditImpactNote: View {
    let model: PlanEditorViewModel
    let editor: LayoutEditorViewModel

    var body: some View {
        let text = model.isChangedFromScan
            ? PlanEditFurnitureImpact.make(from: editor.validationReport).text
            : nil
        // A stack, not a `Group`: an empty group would drop the observer below.
        VStack(alignment: .leading, spacing: 0) {
            if let text {
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: text) { _, impact in
            if let impact { AccessibilityNotification.Announcement(impact).post() }
        }
    }
}

/// The room list's rows about the edited plan, outside the Edit Plan mode: "Changed from
/// scan" with the before/after switch, notices and a failed save.
struct RoomPlanChangesRows: View {
    let viewModel: RoomDetailViewModel
    let model: PlanEditorViewModel?

    var body: some View {
        if let model {
            let is2D = viewModel.viewMode == .plan2D
            // In 2D the reason why editing is off stands next to the Edit Plan button.
            let notice = model.canEdit || !is2D ? model.notice : nil
            if let notice {
                PlanEditNoticeView(notice: notice) { model.requestSetAside() }
                    .roomDetailListRow()
            }
            if model.saveError != nil {
                PlanEditSaveErrorNote(model: model)
                    .roomDetailListRow()
            }
            if viewModel.isPlanChangedFromScan {
                PlanBeforeAfterGroup(model: model, showsSwitch: is2D)
                    .roomDetailListRow()
            }
        }
    }
}

// MARK: - Announcements and questions

/// Announces what an edit did and why one was refused, and asks the model's questions
/// (delete an outer wall, reset, set aside). In a view of its own, so a message never
/// re-evaluates the room screen.
struct PlanEditFeedback: View {
    let model: PlanEditorViewModel

    /// Two edits in a row can have the same words ("Wall 2 moved."); the plan tells them
    /// apart.
    private struct Status: Equatable {
        let message: String?
        let state: PlanEditState
    }

    var body: some View {
        let model = self.model
        let confirmation = model.pendingConfirmation
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: Status(message: model.statusMessage, state: model.state)) { _, status in
                if let message = status.message { AccessibilityNotification.Announcement(message).post() }
            }
            .onChange(of: model.errorMessage) { _, message in
                if let message { AccessibilityNotification.Announcement(message).post() }
            }
            .onChange(of: model.isChangedFromScan) { _, isChanged in
                // After a reset there is nothing to compare; the switch is gone, so it must
                // not stay on "Scanned" (the model takes no touches then).
                if !isChanged { model.showsScannedPlan = false }
            }
            .retroMessageBox(
                confirmation?.title ?? "",
                isPresented: Binding(
                    get: { model.pendingConfirmation != nil },
                    set: { if !$0, model.pendingConfirmation != nil { model.cancelPending() } }
                ),
                kind: .warning,
                message: confirmation?.message,
                actions: actions(for: confirmation)
            )
    }

    private func actions(for confirmation: PlanEditConfirmation?) -> [RetroMessageBoxAction] {
        guard let confirmation else { return [] }
        let model = self.model
        return [
            RetroMessageBoxAction(confirmation.confirmTitle, role: .destructive) { model.confirmPending() },
            RetroMessageBoxAction("Cancel", role: .cancel) { model.cancelPending() },
        ]
    }
}
