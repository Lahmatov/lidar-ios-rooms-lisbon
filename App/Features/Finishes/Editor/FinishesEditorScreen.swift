import SwiftUI
import ScanSpaceKit

/// The finishes of a room scan (Phase 8): pick a room and a surface, choose its finish.
/// Pushed on the room screen's navigation stack; the room screen owns the view model.
struct FinishesEditorScreen: View {
    let model: FinishesEditorViewModel
    let scanName: String
    let plan: FloorPlan
    /// The scan when `plan` is changed from it, else `nil`.
    var scannedPlan: FloorPlan? = nil
    let furniture: @MainActor () -> [FurnitureCostInput]
    let settingsStore: any SettingsStore

    @State private var showsEstimate = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .retroScreen()
            .navigationTitle("Finishes")
            .keyboardDoneButton()
            .task { await model.load() }
            .onAppear { model.refreshSettings() }
            .onDisappear { model.flush() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { model.flush() }
            }
            .navigationDestination(isPresented: $showsEstimate) {
                FinishEstimateScreen(
                    scanName: scanName,
                    plan: plan,
                    scannedPlan: scannedPlan,
                    document: model.document,
                    furniture: furniture(),
                    settingsStore: settingsStore
                )
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            RetroBusyView("Loading finishes…")
        case .ready:
            FinishesEditorContent(model: model, onOpenEstimate: { showsEstimate = true })
        case .blocked(let message):
            FinishesBlockedView(model: model, message: message)
        case .failed(let message):
            RetroEmptyState("Can't open the finishes", message: message, kind: .error) {
                Button("Try Again") { Task { await model.load() } }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        }
    }
}

/// A file that can't be read: nothing is changed unless the user confirms starting over.
private struct FinishesBlockedView: View {
    let model: FinishesEditorViewModel
    let message: String

    @State private var isConfirming = false

    var body: some View {
        RetroEmptyState(
            "Can't open the finishes",
            message: [message, model.saveError].compactMap { $0 }.joined(separator: " "),
            kind: .error
        ) {
            Button("Start Over…") { retroPerformInstantly { isConfirming = true } }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .disabled(model.isSaving)
        }
        .retroMessageBox(
            "Start over?",
            isPresented: $isConfirming,
            kind: .warning,
            message: "This room starts with no finishes. The old file is kept as a backup in the scan's folder.",
            actions: [
                RetroMessageBoxAction("Start Over", role: .destructive) {
                    Task { await model.startOver(confirmed: true) }
                },
                RetroMessageBoxAction("Cancel", role: .cancel),
            ]
        )
    }
}

private struct FinishesEditorContent: View {
    let model: FinishesEditorViewModel
    let onOpenEstimate: () -> Void

    var body: some View {
        if model.rooms.isEmpty {
            RetroEmptyState("No rooms", message: "This floor plan has no rooms to finish.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                    if let error = model.saveError {
                        FinishProblemLabel(text: "\(error) Your changes are kept and saved again with the next edit.")
                    }
                    FinishesRoomSection(model: model)
                    selectedEditor
                    FinishesActionsSection(model: model, onOpenEstimate: onOpenEstimate)
                }
                .padding(RetroMetrics.windowPadding)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    @ViewBuilder
    private var selectedEditor: some View {
        let surface = model.selectedSurface
        if let row = model.surfaceRows.first(where: { $0.surface == surface }) {
            FinishSpecEditorView(model: model, surface: surface, title: row.title)
                // Fresh field texts for another room, surface or kind.
                .id(FinishEditorIdentity(
                    roomID: model.selectedRoomID,
                    surface: surface,
                    kind: model.finish(for: surface)?.kind
                ))
        }
    }
}

private struct FinishEditorIdentity: Hashable {
    let roomID: UUID?
    let surface: RoomSurface
    let kind: FinishKind?
}

/// The room picker, the assumed height of a room without walls, the note about an
/// outline without walls and the surface list.
private struct FinishesRoomSection: View {
    let model: FinishesEditorViewModel

    var body: some View {
        RetroMenuPicker(
            "Room",
            selection: Binding(get: { model.selectedRoomID }, set: { model.selectRoom($0) }),
            options: model.rooms.map { RetroRadioOption($0.name, value: $0.roomID) }
        )
        if model.selectedRoom?.usesAssumedHeight == true {
            RetroHint("This room has no walls in the plan, so the wall height is assumed.")
            FinishNumberField(
                title: "Assumed wall height",
                stored: model.document.assumedWallHeight,
                unit: .metres,
                range: FinishesDocument.assumedWallHeightRange,
                isEstimate: true,
                onCommit: { model.setAssumedWallHeight($0) },
                onEndEditing: { model.endEditingStep() }
            )
        }
        if let note = model.missingWallsNote {
            RetroHint(note)
        }
        FinishSurfaceListView(rows: model.surfaceRows, selected: model.selectedSurface) { model.select($0) }
    }
}

/// Apply to all rooms, undo and redo, the resets and the estimate.
private struct FinishesActionsSection: View {
    let model: FinishesEditorViewModel
    let onOpenEstimate: () -> Void

    private enum Reset { case room, all }

    @State private var pendingReset: Reset?
    @State private var isConfirming = false

    var body: some View {
        let surface = model.selectedSurface
        VStack(spacing: RetroMetrics.spacing) {
            Button("Apply to All Rooms") {
                model.applyToAllRooms(surface)
                AccessibilityNotification.Announcement("Applied to all rooms.").post()
            }
            .buttonStyle(.retro(.normal, fillsWidth: true))
            .disabled(!model.canApplyToAllRooms(surface))
            .accessibilityHint("Gives every room this surface's finish.")
            HStack(spacing: RetroMetrics.spacing) {
                Button("Undo") { model.undo() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .disabled(!model.canUndo)
                Button("Redo") { model.redo() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .disabled(!model.canRedo)
            }
            Button("Reset Room…") { confirm(.room) }
                .buttonStyle(.retro(.normal, fillsWidth: true))
            Button("Reset All…") { confirm(.all) }
                .buttonStyle(.retro(.normal, fillsWidth: true))
            Button("Estimate…") { onOpenEstimate() }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        }
        .retroMessageBox(
            pendingReset == .all ? "Reset all rooms?" : "Reset this room?",
            isPresented: $isConfirming,
            kind: .warning,
            message: pendingReset == .all
                ? "Every finish in every room is removed. You can undo this while the room is open."
                : "Every finish of this room is removed. You can undo this while the room is open.",
            actions: [
                RetroMessageBoxAction("Reset", role: .destructive) { reset() },
                RetroMessageBoxAction("Cancel", role: .cancel),
            ]
        )
    }

    private func confirm(_ reset: Reset) {
        pendingReset = reset
        retroPerformInstantly { isConfirming = true }
    }

    private func reset() {
        switch pendingReset {
        case .room: model.resetRoom()
        case .all: model.resetAll()
        case nil: break
        }
    }
}

/// The room screen's way into the editor and the estimate.
struct RoomFinishesDestinations: ViewModifier {
    let model: FinishesEditorViewModel?
    let scanName: String
    let plan: FloorPlan?
    /// The scan when `plan` is changed from it, else `nil`.
    let scannedPlan: FloorPlan?
    @Binding var showsEditor: Bool
    @Binding var showsEstimate: Bool
    let furniture: @MainActor () -> [FurnitureCostInput]
    let settingsStore: any SettingsStore

    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: $showsEditor) {
                if let model, let plan {
                    FinishesEditorScreen(
                        model: model,
                        scanName: scanName,
                        plan: plan,
                        scannedPlan: scannedPlan,
                        furniture: furniture,
                        settingsStore: settingsStore
                    )
                }
            }
            .navigationDestination(isPresented: $showsEstimate) {
                if let model, let plan {
                    FinishEstimateScreen(
                        scanName: scanName,
                        plan: plan,
                        scannedPlan: scannedPlan,
                        document: model.document,
                        furniture: furniture(),
                        settingsStore: settingsStore
                    )
                }
            }
    }
}
