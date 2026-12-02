import SwiftUI
import ScanSpaceKit

// The Form sections of the room detail screen's layout editor, one small view each. A
// section reads only the editor properties it shows, so a committed edit re-evaluates just
// the sections whose data changed (and a drag tick none of them).

/// Picker of the room's layouts, the manager and assistant buttons and the draft banner.
struct RoomLayoutPickerSection: View {
    let editor: LayoutEditorViewModel
    let isAssistantAvailable: Bool
    let onManageLayouts: () -> Void
    let onOpenAssistant: () -> Void

    var body: some View {
        Section {
            if editor.layoutNames.isEmpty {
                Text("No layout yet. Adding furniture starts “\(editor.suggestedNewLayoutName)”.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Layout", selection: Binding(
                    get: { editor.layout?.name ?? "" },
                    set: { name in Task { await editor.selectLayout(named: name) } }
                )) {
                    ForEach(editor.layoutNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .disabled(!editor.canManageLayouts)
            }
            Button(action: onManageLayouts) {
                Label("New, rename, duplicate or delete…", systemImage: "square.stack.3d.up")
            }
            .disabled(!editor.canManageLayouts)
            .accessibilityLabel("Manage layouts")
            Button(action: onOpenAssistant) {
                Label("AI assistant", systemImage: "sparkles")
                    .frame(minHeight: 44)
            }
            .disabled(!isAssistantAvailable || !editor.canEdit)
            .accessibilityHint("Opens a chat where Claude proposes a furniture layout and checks it.")
            if editor.hasUnsavedDraft {
                LayoutDraftBanner(editor: editor)
            }
        } header: {
            Text("Layout")
        } footer: {
            if editor.isSaving {
                Text("Saving…")
            }
        }
    }
}

/// The rotate, nudge, delete and snapping controls; only when something is placed.
struct RoomArrangeSection: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        if !editor.resolution.placements.isEmpty {
            Section("Arrange") {
                LayoutControlsView(viewModel: editor)
            }
        }
    }
}

struct RoomAddFurnitureSection: View {
    let editor: LayoutEditorViewModel
    let onAddFurniture: () -> Void

    var body: some View {
        Section {
            Button(action: onAddFurniture) {
                Label("Add furniture", systemImage: "plus.circle")
                    .frame(minHeight: 44)
            }
            .disabled(!editor.canEdit)
            .accessibilityHint("Opens the catalog. The item is placed in the middle of the first room.")
        } footer: {
            if editor.layout == nil {
                Text("The first piece starts the layout “\(editor.suggestedNewLayoutName)”.")
            }
        }
    }
}

/// The "Placed furniture" list with selection, removal and the missing-item rows.
struct RoomPlacedItemsSection: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        let rows = editor.placedItemRows
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    if row.isMissing {
                        missingRow(row)
                    } else {
                        placedRow(row)
                    }
                }
                if editor.resolution.missing.count > 1 {
                    Button("Remove all missing items", role: .destructive) {
                        editor.removeMissingPlacements()
                    }
                    .disabled(!editor.canEdit)
                }
            } header: {
                Text("Placed furniture")
            } footer: {
                if !editor.resolution.missing.isEmpty {
                    Text("Missing items were deleted from the catalog. They stay in the layout until you remove them.")
                }
            }
        }
    }

    private func placedRow(_ row: LayoutEditorViewModel.PlacedItemRow) -> some View {
        let isSelected = editor.selectedPlacementID == row.id
        let isLocked = editor.layout?.placement(id: row.id)?.isLocked ?? false
        return Button {
            editor.select(placementID: row.id)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .foregroundStyle(.primary)
                    Text(row.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isLocked {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.secondary)
                }
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        // The row's label already ends in ", locked" for a locked placement.
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Selects it on the plan.")
        .accessibilityAction(named: "Remove from layout") { editor.removePlacement(id: row.id) }
        .swipeActions {
            Button("Remove", role: .destructive) { editor.removePlacement(id: row.id) }
        }
    }

    private func missingRow(_ row: LayoutEditorViewModel.PlacedItemRow) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                    Text(row.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Spacer()
            Button("Remove", role: .destructive) { editor.removePlacement(id: row.id) }
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
                .disabled(!editor.canEdit)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAction(named: "Remove from layout") { editor.removePlacement(id: row.id) }
    }
}

struct RoomPriceSection: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        if !editor.priceSummary.isEmpty {
            Section {
                ForEach(editor.priceRows) { row in
                    LabeledContent(row.itemCountText, value: row.amountText)
                        .fontWeight(.semibold)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("IKEA total, \(row.itemCountText)")
                        .accessibilityValue(row.amountText)
                }
                if let unpriced = editor.unpricedText {
                    Text(unpriced)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("IKEA total")
            } footer: {
                Text("Prices as saved in the catalog. Different currencies are listed separately, never converted.")
            }
        }
    }
}

/// Furniture RoomPlan found in the scan, with a button to add it to "My furniture".
struct RoomDetectedFurnitureSection: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        let rows = editor.detectedObjects
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    detectedRow(row)
                }
            } header: {
                Text("Detected furniture")
            } footer: {
                if let status = editor.statusMessage {
                    Text(status)
                } else {
                    Text("Furniture RoomPlan found in this scan, with its measured size.")
                }
            }
        }
    }

    private func detectedRow(_ row: LayoutEditorViewModel.DetectedObjectRow) -> some View {
        let subtitle = [row.sizeText, row.roomName].compactMap { $0 }.joined(separator: " · ")
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityLabel)
            Spacer()
            if row.isInCatalog {
                Label("In My furniture", systemImage: "checkmark.circle")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } else if editor.addingObjectIDs.contains(row.id) {
                ProgressView()
                    .accessibilityLabel("Adding")
            } else {
                Button("Add to my furniture") {
                    Task { await editor.addDetectedObjectToCatalog(objectID: row.id) }
                }
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
                .disabled(!row.canBeAdded)
                .accessibilityHint(row.canBeAdded ? "Adds it to the catalog under My furniture." : "Its measured size is too large or too small.")
            }
        }
    }
}

/// The room list and total area.
struct RoomAreasSection: View {
    let viewModel: RoomDetailViewModel

    var body: some View {
        if !viewModel.roomSummaries.isEmpty {
            Section("Rooms") {
                ForEach(viewModel.roomSummaries) { room in
                    LabeledContent(room.name, value: room.areaText)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(room.name)
                        .accessibilityValue(room.areaText)
                }
                if viewModel.roomSummaries.count > 1, let total = viewModel.totalAreaText {
                    LabeledContent("Total", value: total)
                        .fontWeight(.semibold)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Total area")
                        .accessibilityValue(total)
                }
            }
        }
    }
}

/// One line under the plan about the first problem of the last validation: how many there
/// are and what the first one is. Tapping it selects the item it names.
struct RoomLayoutProblemsLine: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        if let report = editor.validationReport, let first = report.violations.first {
            let text = Self.text(count: report.count, first: first.userDescription)
            Button {
                if let id = first.placementIDs.first { editor.select(placementID: id) }
            } label: {
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .accessibilityLabel(text)
            .accessibilityHint(first.placementIDs.isEmpty ? "" : "Selects the item on the plan.")
        }
    }

    static func text(count: Int, first: String) -> String {
        count == 1 ? first : "\(count) problems. \(first)"
    }
}
