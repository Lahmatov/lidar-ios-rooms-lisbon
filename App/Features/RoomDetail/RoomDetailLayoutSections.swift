import SwiftUI
import ScanSpaceKit

// The rows of the room detail screen's list, one small view each (Phase 7). A view reads
// only the editor or room properties it shows, so a committed edit re-evaluates just the
// rows whose data changed, a status text or a new validation report none of them, and a
// drag tick none at all. Rows are value models with stable ids; nothing is sorted,
// filtered or formatted here beyond picking prepared values.

extension View {
    /// A row of the room detail list: face colour, no separator, window padding.
    func roomDetailListRow() -> some View {
        self.listRowInsets(EdgeInsets(
            top: RetroMetrics.insetPadding, leading: RetroMetrics.windowPadding, bottom: RetroMetrics.insetPadding, trailing: RetroMetrics.windowPadding
        ))
        .listRowSeparator(.hidden)
        .listRowBackground(RetroColor.face)
    }
}

/// A bold caption above list-box rows (the caption of a group whose rows are list rows).
struct RoomListCaption: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.retroCaption)
            .foregroundStyle(RetroColor.text)
            .accessibilityAddTraits(.isHeader)
            .roomDetailListRow()
    }
}

/// A small footnote under a group.
struct RoomListFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A title and a value on one line, stacked when they do not fit (large text).
struct RoomValueLine: View {
    let title: String
    let value: String
    var isEmphasized = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: RetroMetrics.spacing) {
                titleText
                Spacer(minLength: RetroMetrics.spacing)
                valueText
            }
            VStack(alignment: .leading, spacing: 2) {
                titleText
                valueText
            }
        }
        .frame(minHeight: 32)
    }

    private var titleText: some View {
        Text(title)
            .font(isEmphasized ? .retroCaption : .retroBody)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var valueText: some View {
        Text(value)
            .font(isEmphasized ? .retroCaption : .retroBody)
            .foregroundStyle(RetroColor.text)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Layout

/// The room's layouts, the manager and assistant buttons and the draft banner.
struct RoomLayoutGroup: View {
    let editor: LayoutEditorViewModel
    let isAssistantAvailable: Bool
    let onManageLayouts: () -> Void
    let onOpenAssistant: () -> Void

    var body: some View {
        RetroGroupBox("Layout") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                layoutChoice
                Button(action: onManageLayouts) {
                    Label("Manage Layouts…", systemImage: "square.stack.3d.up")
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .disabled(!editor.canManageLayouts)
                .accessibilityLabel("Manage Layouts")
                .accessibilityHint("Create, rename, duplicate or delete a layout.")
                Button(action: onOpenAssistant) {
                    Label("AI Assistant", systemImage: "sparkles")
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .disabled(!isAssistantAvailable || !editor.canEdit)
                .accessibilityHint("Optional. Opens a chat where Claude proposes a furniture layout and checks it. Needs your own API key from Settings.")
                if editor.hasUnsavedDraft {
                    LayoutDraftBanner(editor: editor)
                }
                if editor.isSaving {
                    RoomListFootnote(text: "Saving…")
                }
            }
        }
        .roomDetailListRow()
    }

    @ViewBuilder
    private var layoutChoice: some View {
        let names = editor.layoutNames
        if names.isEmpty {
            Text("No layout yet. Adding furniture starts “\(editor.suggestedNewLayoutName)”.")
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            RetroRadioGroup(
                "Layout",
                selection: Binding(
                    get: { editor.layout?.name ?? "" },
                    set: { name in Task { await editor.selectLayout(named: name) } }
                ),
                options: names.map { RetroRadioOption($0, value: $0) }
            )
            .disabled(!editor.canManageLayouts)
        }
    }
}

/// The rotate, nudge, delete and snapping controls; only when something is placed.
struct RoomArrangeGroup: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        if !editor.overlayPlacements.isEmpty {
            RetroGroupBox("Arrange") {
                LayoutControlsView(viewModel: editor)
            }
            .roomDetailListRow()
        }
    }
}

struct RoomAddFurnitureGroup: View {
    let editor: LayoutEditorViewModel
    let onAddFurniture: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Button(action: onAddFurniture) {
                Label("Add Furniture", systemImage: "plus.circle")
            }
            .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            .disabled(!editor.canEdit)
            .accessibilityHint("Opens the catalog. The item is placed in the middle of the first room.")
            if editor.layout == nil {
                RoomListFootnote(text: "The first piece starts the layout “\(editor.suggestedNewLayoutName)”.")
            }
        }
        .roomDetailListRow()
    }
}

// MARK: - Placed furniture

/// The "Placed furniture" list with selection, removal and the missing-item rows. Each
/// item is its own list row (swipe to remove); the rows are equatable values, so a new
/// selection redraws only the two rows whose selection changed.
struct RoomPlacedItemsRows: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        let rows = PlacedFurnitureRowModel.rows(
            from: editor.placedItemRows,
            lockedIDs: PlacedFurnitureRowModel.lockedIDs(in: editor.layout),
            selectedID: editor.selectedPlacementID
        )
        if !rows.isEmpty {
            RoomListCaption(title: "Placed furniture")
            // NOTE: Equatable without `.equatable()`: SwiftUI compares an Equatable row with
            // `==`, and the row's list traits (background, swipe actions) stay on the row
            // itself rather than on a wrapper. Verify swipe-to-remove on device.
            ForEach(rows) { row in
                PlacedFurnitureRow(row: row, canEdit: editor.canEdit, editor: editor)
            }
            RoomMissingItemsFooter(editor: editor)
        }
    }
}

/// "Remove all missing items" and the note about missing items.
private struct RoomMissingItemsFooter: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        let missingCount = editor.resolution.missing.count
        if missingCount > 0 {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                if missingCount > 1 {
                    Button("Remove All Missing Items") {
                        editor.removeMissingPlacements()
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .disabled(!editor.canEdit)
                }
                RoomListFootnote(
                    text: "Missing items were deleted from the catalog. They stay in the layout until you remove them."
                )
            }
            .roomDetailListRow()
        }
    }
}

/// One placed item: white, or white on navy when selected (with a check mark, so the
/// selection is not shown by colour alone).
struct PlacedFurnitureRow: View, Equatable {
    let row: PlacedFurnitureRowModel
    let canEdit: Bool
    /// Only called from actions; `body` reads none of its properties.
    let editor: LayoutEditorViewModel

    nonisolated static func == (lhs: PlacedFurnitureRow, rhs: PlacedFurnitureRow) -> Bool {
        lhs.row == rhs.row && lhs.canEdit == rhs.canEdit && lhs.editor === rhs.editor
    }

    var body: some View {
        if row.isMissing {
            missingRow
        } else {
            placedRow
        }
    }

    private var placedRow: some View {
        let id = row.id
        let editor = self.editor
        return Button {
            editor.select(placementID: id)
        } label: {
            HStack(spacing: RetroMetrics.spacing) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(.retroBody)
                    Text(row.detail)
                        .font(.retroSmall)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: RetroMetrics.spacingSmall)
                if row.isLocked {
                    Image(systemName: "lock.fill")
                }
                if row.isSelected {
                    Image(systemName: "checkmark")
                }
            }
            .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .retroListRow(isSelected: row.isSelected)
        .accessibilityElement(children: .ignore)
        // The row's label already ends in ", locked" for a locked placement.
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(row.isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Selects it on the plan.")
        .accessibilityAction(named: "Remove from layout") { editor.removePlacement(id: id) }
        .swipeActions {
            Button("Remove", role: .destructive) { editor.removePlacement(id: id) }
        }
    }

    private var missingRow: some View {
        let id = row.id
        let editor = self.editor
        return HStack(spacing: RetroMetrics.spacing) {
            Image(systemName: "exclamationmark.triangle")
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(.retroBody)
                Text(row.detail)
                    .font(.retroSmall)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: RetroMetrics.spacingSmall)
            Button("Remove") { editor.removePlacement(id: id) }
                .buttonStyle(.retro)
                .disabled(!canEdit)
        }
        .frame(minHeight: RetroMetrics.minimumHitTarget)
        .retroListRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAction(named: "Remove from layout") { editor.removePlacement(id: id) }
    }
}

// MARK: - Prices

struct RoomPriceGroup: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        if !editor.priceSummary.isEmpty {
            RetroGroupBox("IKEA total") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                    ForEach(editor.priceRows) { row in
                        RoomValueLine(title: row.itemCountText, value: row.amountText, isEmphasized: true)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("IKEA total, \(row.itemCountText)")
                            .accessibilityValue(row.amountText)
                    }
                    if let unpriced = editor.unpricedText {
                        Text(unpriced)
                            .font(.retroBody)
                            .foregroundStyle(RetroColor.text)
                    }
                    RoomListFootnote(
                        text: "Prices as saved in the catalog. Different currencies are listed separately, never converted."
                    )
                }
            }
            .roomDetailListRow()
        }
    }
}

// MARK: - Scanned furniture

/// The switch that hides RoomPlan's furniture in the 2D and 3D views.
struct RoomHideFurnitureRow: View {
    @Bindable var viewModel: RoomDetailViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Hide scanned furniture", isOn: $viewModel.hidesScannedFurniture)
                .toggleStyle(.retroCheckbox)
                .disabled(!viewModel.hasObjects)
            if !viewModel.hasObjects {
                RoomListFootnote(text: "This scan found no furniture to hide.")
            }
        }
        .roomDetailListRow()
    }
}

/// Furniture RoomPlan found in the scan, one list row each, with a button to add it to
/// "My furniture".
struct RoomDetectedFurnitureRows: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        let rows = editor.detectedObjects
        if !rows.isEmpty {
            RoomListCaption(title: "Detected furniture")
            let adding = editor.addingObjectIDs
            ForEach(rows) { row in
                DetectedFurnitureRow(row: row, isAdding: adding.contains(row.id), editor: editor)
            }
            RoomListFootnote(text: "Furniture RoomPlan found in this scan, with its measured size.")
                .roomDetailListRow()
        }
    }
}

private struct DetectedFurnitureRow: View, Equatable {
    let row: LayoutEditorViewModel.DetectedObjectRow
    let isAdding: Bool
    /// Only called from actions.
    let editor: LayoutEditorViewModel

    nonisolated static func == (lhs: DetectedFurnitureRow, rhs: DetectedFurnitureRow) -> Bool {
        lhs.row == rhs.row && lhs.isAdding == rhs.isAdding && lhs.editor === rhs.editor
    }

    var body: some View {
        HStack(spacing: RetroMetrics.spacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(.retroBody)
                Text(RoomDetailText.detectedSubtitle(sizeText: row.sizeText, roomName: row.roomName))
                    .font(.retroSmall)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityLabel)
            Spacer(minLength: RetroMetrics.spacingSmall)
            trailing
        }
        .frame(minHeight: RetroMetrics.minimumHitTarget)
        .retroListRow()
    }

    @ViewBuilder
    private var trailing: some View {
        if row.isInCatalog {
            Image(systemName: "checkmark.circle")
                .accessibilityHidden(true)
        } else if isAdding {
            ProgressView()
                .progressViewStyle(.retro)
                .frame(width: 64)
                .accessibilityLabel("Adding")
        } else {
            let id = row.id
            let editor = self.editor
            Button("Add to My Furniture") {
                Task { await editor.addDetectedObjectToCatalog(objectID: id) }
            }
            .buttonStyle(.retro)
            .disabled(!row.canBeAdded)
            .accessibilityHint(row.canBeAdded ? "Adds it to the catalog under My furniture." : "Its measured size is too large or too small.")
        }
    }
}

// MARK: - Rooms

/// The room list and total area.
struct RoomAreasGroup: View {
    let viewModel: RoomDetailViewModel

    var body: some View {
        let rooms = viewModel.roomSummaries
        if !rooms.isEmpty {
            RetroGroupBox("Rooms") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rooms) { room in
                        RoomValueLine(title: room.name, value: room.areaText)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(room.name)
                            .accessibilityValue(room.areaText)
                    }
                    if rooms.count > 1, let total = viewModel.totalAreaText {
                        RoomValueLine(title: "Total", value: total, isEmphasized: true)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Total area")
                            .accessibilityValue(total)
                    }
                    RoomListFootnote(text: PrivacyNotes.measurementsAreApproximate)
                }
            }
            .roomDetailListRow()
        }
    }
}

/// Opens RoomPlan's own model when the scan has one.
struct RoomScannedModelRow: View {
    let viewModel: RoomDetailViewModel
    let onOpen: () -> Void

    var body: some View {
        if viewModel.scannedModelURL != nil {
            Button(action: onOpen) {
                Label("View Scanned Model", systemImage: "cube")
            }
            .buttonStyle(.retro(.normal, fillsWidth: true))
            .roomDetailListRow()
        }
    }
}

// MARK: - Finishes

/// The entries to the finish editor and the material estimate (Phase 8).
struct RoomFinishesGroup: View {
    let model: FinishesEditorViewModel?
    let onOpenFinishes: () -> Void
    let onOpenEstimate: () -> Void

    var body: some View {
        if let model {
            RetroGroupBox("Finishes") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    Button(action: onOpenFinishes) {
                        Label("Finishes…", systemImage: "paintbrush")
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .accessibilityLabel("Finishes")
                    .accessibilityHint("Choose paint, wallpaper, tiles, flooring and skirting.")
                    Button(action: onOpenEstimate) {
                        Label("Estimate…", systemImage: "list.bullet.rectangle")
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .disabled(!model.canEdit)
                    .accessibilityLabel("Estimate")
                    .accessibilityHint("Shows the materials the chosen finishes need.")
                    if let error = model.saveError {
                        RoomListFootnote(text: error)
                    }
                }
            }
            .roomDetailListRow()
        }
    }
}

// MARK: - Status bar

/// The status bar under the screen: the first problem of the last validation (2D only;
/// tapping it selects the item it names) and the editor's last status message. Absent
/// when there is nothing to say. The only view that reads the report and the status, so
/// neither re-evaluates the plan or the list.
struct RoomStatusBar: View {
    let editor: LayoutEditorViewModel
    let showsProblems: Bool

    var body: some View {
        let problems = showsProblems ? RoomProblemsSummary(report: editor.validationReport) : nil
        let status = editor.statusMessage
        if problems != nil || status != nil {
            RetroStatusBar {
                if let problems {
                    problemsCell(problems)
                }
                if let status {
                    RetroStatusCell(status)
                }
            }
        }
    }

    private func problemsCell(_ problems: RoomProblemsSummary) -> some View {
        let editor = self.editor
        return Button {
            if let id = problems.placementID { editor.select(placementID: id) }
        } label: {
            Label(problems.text, systemImage: "exclamationmark.triangle.fill")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, RetroMetrics.insetPadding)
                .padding(.vertical, RetroMetrics.spacingSmall)
                .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
                .retroBevel(.thinSunken, fill: RetroColor.face)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(problems.text)
        .accessibilityHint(problems.hint)
    }
}
