import SwiftUI
import ScanSpaceKit

/// What the list's buttons open; set by the screen, which owns the sheets.
struct RoomDetailActions {
    let manageLayouts: () -> Void
    let openAssistant: () -> Void
    let addFurniture: () -> Void
    let viewScannedModel: () -> Void
    let openFinishes: () -> Void
    let openEstimate: () -> Void
    let openARTryOn: () -> Void
}

// MARK: - Loaded

/// The tab strip, the viewer page, the list and the status bar of a loaded plan. While the
/// plan is edited, the property panel and the plan editor's status bar take the place of
/// the list and its bar.
struct RoomLoadedContent: View {
    let plan: FloorPlan
    let viewModel: RoomDetailViewModel
    let editor: LayoutEditorViewModel?
    let planEditor: PlanEditorViewModel?
    let finishes: FinishesEditorViewModel?
    let isAssistantAvailable: Bool
    let catalogDirectory: URL?
    let catalogRevision: Int
    let actions: RoomDetailActions

    @State private var typing = PlanEditTypingSession()

    var body: some View {
        let mode = viewModel.viewMode
        let isEditingPlan = planEditor?.isEditing ?? false
        VStack(spacing: 0) {
            // The keyboard needs the room while a number is typed.
            if !typing.isActive {
                RoomViewTabs(viewModel: viewModel)
                    .padding(.horizontal, RetroMetrics.windowPadding)
                    .padding(.top, RetroMetrics.windowPadding)
            }
            RoomViewerPage(
                mode: mode,
                plan: plan,
                viewModel: viewModel,
                editor: editor,
                planEditor: planEditor,
                typing: typing,
                finishes: finishes,
                catalogDirectory: catalogDirectory,
                catalogRevision: catalogRevision
            )
            .padding(.horizontal, RetroMetrics.windowPadding)
            if let planEditor, isEditingPlan {
                PlanEditPanel(model: planEditor, editor: editor, typing: typing)
            } else {
                RoomDetailList(
                    viewModel: viewModel,
                    editor: editor,
                    planEditor: planEditor,
                    finishes: finishes,
                    isAssistantAvailable: isAssistantAvailable,
                    actions: actions
                )
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let planEditor, isEditingPlan {
                PlanEditStatusBar(model: planEditor)
            } else if let editor {
                RoomStatusBar(editor: editor, showsProblems: mode == .plan2D)
            }
        }
        .onChange(of: mode) { _, newMode in
            guard newMode != .plan2D, let planEditor, planEditor.isEditing else { return }
            typing.finish(in: planEditor)
            planEditor.endEditing()
        }
    }
}

/// Everything under the viewer, as list rows with stable ids. Each row reads only what
/// it shows.
private struct RoomDetailList: View {
    let viewModel: RoomDetailViewModel
    let editor: LayoutEditorViewModel?
    let planEditor: PlanEditorViewModel?
    let finishes: FinishesEditorViewModel?
    let isAssistantAvailable: Bool
    let actions: RoomDetailActions

    var body: some View {
        List {
            RoomPlanChangesRows(viewModel: viewModel, model: planEditor)
            if let editor {
                RoomLayoutGroup(
                    editor: editor,
                    isAssistantAvailable: isAssistantAvailable,
                    onManageLayouts: actions.manageLayouts,
                    onOpenAssistant: actions.openAssistant
                )
                RoomArrangeGroup(editor: editor)
                RoomAddFurnitureGroup(editor: editor, onAddFurniture: actions.addFurniture)
                RoomPlacedItemsRows(editor: editor)
                RoomPriceGroup(editor: editor)
            }
            RoomHideFurnitureRow(viewModel: viewModel)
            if let editor {
                RoomDetectedFurnitureRows(editor: editor)
            }
            RoomAreasGroup(viewModel: viewModel)
            RoomFinishesGroup(model: finishes, onOpenFinishes: actions.openFinishes, onOpenEstimate: actions.openEstimate)
            RoomScannedModelRow(viewModel: viewModel, onOpen: actions.viewScannedModel)
            ARTryOnEntryRow(isReady: editor?.hasLoaded ?? false, onOpen: actions.openARTryOn)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(RetroColor.face)
        .environment(\.defaultMinListRowHeight, RetroMetrics.minimumHitTarget)
    }
}

// MARK: - Viewer

/// The 2D / 3D tabs. Reads only the view mode.
private struct RoomViewTabs: View {
    @Bindable var viewModel: RoomDetailViewModel

    var body: some View {
        RetroTabStrip(
            "View",
            selection: $viewModel.viewMode,
            tabs: RoomDetailViewModel.ViewMode.allCases.map { RetroTabItem($0.title, value: $0) }
        )
    }
}

/// The page under the tabs: the 2D plan with its toolbar, or the 3D view with its
/// control bar. Only the selected one exists.
private struct RoomViewerPage: View {
    let mode: RoomDetailViewModel.ViewMode
    let plan: FloorPlan
    let viewModel: RoomDetailViewModel
    let editor: LayoutEditorViewModel?
    let planEditor: PlanEditorViewModel?
    let typing: PlanEditTypingSession
    let finishes: FinishesEditorViewModel?
    let catalogDirectory: URL?
    let catalogRevision: Int

    var body: some View {
        let scanName = viewModel.scan.name
        let roomsDescription = RoomDetailText.roomsDescription(viewModel.roomSummaries)
        let showsObjects = viewModel.showsObjects
        Group {
            switch mode {
            case .plan2D:
                RoomPlan2DPane(
                    plan: plan,
                    unit: viewModel.lengthUnit,
                    showsObjects: showsObjects,
                    scanName: scanName,
                    roomsDescription: roomsDescription,
                    editor: editor,
                    planEditor: planEditor,
                    typing: typing
                )
            case .model3D:
                // `.scene3DOpen` is recorded by `FloorPlanSceneView`, from creating the
                // view to the end of its first update.
                RoomScene3DPane(
                    plan: plan,
                    showsObjects: showsObjects,
                    scanName: scanName,
                    roomsDescription: roomsDescription,
                    catalogDirectory: catalogDirectory,
                    catalogRevision: catalogRevision,
                    editor: editor,
                    finishes: finishes
                )
            }
        }
        .padding(RetroMetrics.windowPadding + retroBorderWidth(.raised))
        .frame(maxWidth: .infinity)
        .retroBevel(.raised, fill: RetroColor.face)
    }
}

/// The plan drawing (white, in a sunken frame) with the furniture toolbar and the Edit
/// Plan button above it, or with the tools of the Edit Plan mode.
///
/// Reads whether the plan is being edited and which plan is shown, never the live preview
/// of a drag.
private struct RoomPlan2DPane: View {
    let plan: FloorPlan
    let unit: LengthUnit
    let showsObjects: Bool
    let scanName: String
    let roomsDescription: String
    let editor: LayoutEditorViewModel?
    let planEditor: PlanEditorViewModel?
    let typing: PlanEditTypingSession

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// How strong the furniture stays while it only shows what stands where.
    private static let passiveFurnitureOpacity: Double = 0.45

    var body: some View {
        let isEditing = planEditor?.isEditing ?? false
        let isShowingScan = planEditor?.isShowingScan ?? false
        // The furniture belongs to the edited plan and is never moved by the plan editor.
        let isFurniturePassive = isEditing || isShowingScan
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            if let planEditor, isEditing {
                if !typing.isActive {
                    PlanEditToolbar(model: planEditor, typing: typing)
                }
            } else {
                RoomPlanCommands(editor: editor, planEditor: planEditor, isFurniturePassive: isFurniturePassive)
            }
            // The drawing is one VoiceOver element (its per-wall children are hidden, the
            // Rooms list below reads every room with its area); the placed furniture on top
            // is one element per item with rotate, move and delete actions. While the plan
            // is edited its walls, doors and windows are the elements instead.
            FloorPlan2DView(
                plan: shownPlan,
                unit: unit,
                showsObjects: showsObjects,
                planAccessibilityLabel: PlanEditScreenText.planLabel(
                    scanName: scanName, isEditing: isEditing, showsScan: isShowingScan
                ),
                planAccessibilityValue: roomsDescription
            )
            .planOverlay { transform in
                ZStack(alignment: .topLeading) {
                    if let editor {
                        LayoutPlanEditorView(viewModel: editor, transform: transform)
                            .opacity(isFurniturePassive ? Self.passiveFurnitureOpacity : 1)
                            .allowsHitTesting(!isFurniturePassive)
                            .accessibilityHidden(isFurniturePassive)
                    }
                    if let planEditor {
                        PlanEditOverlay(model: planEditor, typing: typing, transform: transform)
                    }
                }
            }
            .retroSunkenFrame(fill: RetroColor.window)
            .viewerFrame(share: RoomViewerHeight.share(
                isEditing: isEditing, isTyping: typing.isActive, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
            ))
            .accessibilityElement(children: .contain)
            if let planEditor, isEditing, !typing.isActive {
                PlanEditHintLine(model: planEditor)
            }
        }
    }

    /// The edited plan, or the scan while the before/after switch is on "Scanned".
    private var shownPlan: FloorPlan {
        guard let planEditor, planEditor.isEditing || planEditor.isShowingScan else { return plan }
        return planEditor.displayedPlan
    }
}

/// The commands above the plan outside the Edit Plan mode: Edit Plan (and why it is off),
/// and the furniture toolbar while something is placed.
private struct RoomPlanCommands: View {
    let editor: LayoutEditorViewModel?
    let planEditor: PlanEditorViewModel?
    let isFurniturePassive: Bool

    var body: some View {
        if let planEditor {
            PlanEditStartButton(model: planEditor) { editor?.select(placementID: nil) }
            PlanEditBlockedNote(model: planEditor)
        }
        if let editor, !isFurniturePassive {
            LayoutPlanToolbarSlot(editor: editor)
        }
    }
}

/// The plan toolbar, only while something is placed. Reads only that.
private struct LayoutPlanToolbarSlot: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        if !editor.overlayPlacements.isEmpty {
            LayoutPlanToolbar(viewModel: editor)
        }
    }
}

/// The 3D view (desktop teal, in a sunken frame) with its control bar. Built when the 3D
/// tab is selected and dropped when it is left (the scene view then releases its scene).
private struct RoomScene3DPane: View {
    let plan: FloorPlan
    let showsObjects: Bool
    let scanName: String
    let roomsDescription: String
    let catalogDirectory: URL?
    let catalogRevision: Int
    let editor: LayoutEditorViewModel?
    let finishes: FinishesEditorViewModel?

    @State private var viewerRequest: ViewerCommandRequest?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let editor = self.editor
        VStack(spacing: RetroMetrics.spacing) {
            FloorPlan3DView(
                plan: plan,
                showsObjects: showsObjects,
                commandRequest: viewerRequest,
                placedFurniture: editor?.solids ?? [],
                catalogDirectory: catalogDirectory,
                catalogRevision: catalogRevision,
                interaction: editor?.interaction,
                selectedPlacementID: editor?.selectedPlacementID,
                onSelectPlacement: { id in editor?.select(placementID: id) },
                // The scene is one VoiceOver element; the camera and wall buttons drawn on
                // top of it stay separate elements.
                sceneAccessibility: FloorPlanSceneAccessibility(
                    label: "3D view of \(scanName)",
                    value: roomsDescription,
                    hint: "Swipe up or down to rotate the view. Use the buttons below to rotate or zoom.",
                    onAdjust: { direction in
                        switch direction {
                        case .increment: send(.rotateRight)
                        case .decrement: send(.rotateLeft)
                        @unknown default: break
                        }
                    }
                ),
                finishes: finishes?.sceneFinishes ?? .none
            )
            .retroSunkenFrame(fill: RetroColor.desktop)
            .viewerFrame(share: RoomViewerHeight.share(
                isEditing: false, isTyping: false, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
            ))
            .accessibilityElement(children: .contain)
            ViewerControlBar { send($0) }
        }
    }

    private func send(_ command: ViewerCommand) {
        viewerRequest = ViewerCommandRequest(id: (viewerRequest?.id ?? 0) + 1, command: command)
    }
}

/// How much of the screen's height the plan and the 3D view get.
enum RoomViewerHeight {
    /// Smaller for large text; smaller again while the plan is edited (the tools and the
    /// property panel need room) and while a number is typed (the keyboard is up).
    static func share(isEditing: Bool, isTyping: Bool, isAccessibilitySize: Bool) -> CGFloat {
        guard isEditing else { return isAccessibilitySize ? 0.35 : 0.5 }
        if isTyping { return isAccessibilitySize ? 0.18 : 0.22 }
        return isAccessibilitySize ? 0.3 : 0.42
    }
}

private extension View {
    /// Same sizing as the object viewer: a share of the container height.
    func viewerFrame(share: CGFloat) -> some View {
        containerRelativeFrame(.vertical) { length, _ in length * share }
    }
}
