import SwiftUI
import ScanSpaceKit

/// The Edit Plan layers above the 2D plan. Built inside `FloorPlan2DView.planOverlay`, so
/// `transform` is exactly the mapping the plan underneath was drawn with.
///
/// Bottom to top: the before/after marks (also outside the edit mode), the static layer
/// (once per finished edit), the live layer (the only one that follows the finger), a
/// transparent gesture surface and the VoiceOver elements. This view never reads the live
/// preview, so a drag tick does not re-evaluate it.
struct PlanEditOverlay: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession
    let transform: PlanLayout.ViewTransform

    var body: some View {
        let isActive = model.isEditing && !model.isShowingScan
        ZStack(alignment: .topLeading) {
            PlanChangeMarksHost(model: model, transform: transform)
                .allowsHitTesting(false)
            if isActive {
                PlanEditStaticHost(model: model, transform: transform)
                    .allowsHitTesting(false)
                PlanEditLiveLayer(model: model, transform: transform)
                    .allowsHitTesting(false)
                PlanEditGestureSurface(model: model, typing: typing, transform: transform)
                PlanEditVoiceOverElements(model: model, typing: typing, transform: transform)
            }
        }
    }
}

/// Taps and drags on the plan. Writes to the model only; reads nothing that changes while
/// a finger is down.
private struct PlanEditGestureSurface: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession
    let transform: PlanLayout.ViewTransform

    /// `nil` until the current drag decided whether it moves something.
    @State private var isDragAccepted: Bool?
    @GestureState private var isDragGestureActive = false

    /// The finger must move this far before a tap becomes a drag.
    private static let dragMinimumDistance: CGFloat = 4

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(tapGesture)
            .simultaneousGesture(dragGesture)
            .accessibilityHidden(true)
            .onChange(of: isDragGestureActive) { _, isActive in
                // The gesture state resets when the drag ends and when the system cancels
                // it (a call, an edge swipe). A drag that ended normally was committed in
                // `onEnded` before; what is left here was cancelled.
                // NOTE: Relies on `onEnded` running before this change is delivered. Check
                // on device that a finished drag is kept; if it is dropped, call
                // `endDrag()` here instead, as `LayoutPlanEditorView` does.
                guard !isActive else { return }
                if isDragAccepted == true { model.cancelDrag() }
                isDragAccepted = nil
            }
    }

    private var tolerance: Double {
        PlanEditShapes.tolerance(points: PlanEditorViewModel.touchTolerancePoints, transform: transform)
    }

    private var tapGesture: some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                // The first tap while typing only applies the value and hides the keyboard.
                guard !typing.isActive else {
                    typing.finish(in: model)
                    return
                }
                model.tap(atPlanPoint: transform.planPoint(value.location), tolerance: tolerance)
            }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: Self.dragMinimumDistance, coordinateSpace: .local)
            .updating($isDragGestureActive) { _, state, _ in state = true }
            .onChanged { value in
                if isDragAccepted == nil {
                    isDragAccepted = beginDrag(at: value.startLocation)
                }
                guard isDragAccepted == true else { return }
                model.drag(toPlanPoint: transform.planPoint(value.location))
            }
            .onEnded { _ in
                if isDragAccepted == true { model.endDrag() }
                isDragAccepted = nil
            }
    }

    private func beginDrag(at point: CGPoint) -> Bool {
        guard !typing.isActive else {
            typing.finish(in: model)
            return false
        }
        return model.beginDrag(atPlanPoint: transform.planPoint(point), tolerance: tolerance)
    }
}

/// One VoiceOver element per wall, door, window and opening, at its place on the plan.
/// Everything a finger can do has an action here: select, move in steps, lock, delete and
/// pick a wall's corners. The model's status message (announced by `PlanEditFeedback`)
/// says what an action did.
private struct PlanEditVoiceOverElements: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession
    let transform: PlanLayout.ViewTransform

    /// The elements of thin walls are this wide, so touch exploration finds them.
    private static let minimumSide: Double = 24

    var body: some View {
        let selection = model.selection
        ForEach(model.elements) { element in
            view(for: element, isSelected: Self.isSelected(element, by: selection))
        }
    }

    /// A wall also counts as selected while one of its corners is.
    private static func isSelected(_ element: PlanEditElement, by selection: PlanEditSelection?) -> Bool {
        guard let selection else { return false }
        if case .corner(let wallID, _) = selection { return element.selection == .wall(wallID) }
        return element.selection == selection
    }

    private func view(for element: PlanEditElement, isSelected: Bool) -> some View {
        let frame = PlanEditShapes.accessibilityFrame(
            from: element.start, to: element.end, minimumSide: Self.minimumSide, transform: transform
        )
        let target = element.selection
        return Color.clear
            .frame(width: frame.width, height: frame.height)
            // Touches go to the gesture surface; VoiceOver still finds the element.
            // NOTE: Same as `LayoutPlanEditorView`; check on device that every element can
            // be swiped to.
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(element.accessibilityLabel)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint(PlanEditAccessibility.hint(isSelected: isSelected))
            .accessibilityAction { perform { model.select(target) } }
            .accessibilityActions { actions(for: element) }
            // Last: `position` fills the whole plan, and the element must keep the wall's
            // own frame for touch exploration and the VoiceOver cursor.
            .position(x: frame.midX, y: frame.midY)
    }

    @ViewBuilder
    private func actions(for element: PlanEditElement) -> some View {
        let target = element.selection
        ForEach(PlanEditNudge.allCases) { nudge in
            Button(nudge.title) {
                perform(on: target) { model.nudgeSelection(dx: nudge.dx, dz: nudge.dz) }
            }
        }
        if case .wall(let wallID) = target {
            Button(PlanEditAccessibility.lockAction(isLocked: element.isLocked)) {
                perform(on: target) { model.setLock(!element.isLocked) }
            }
            Button(PlanEditAccessibility.cornerAction(.start)) {
                perform { model.select(.corner(wallID: wallID, end: .start)) }
            }
            Button(PlanEditAccessibility.cornerAction(.end)) {
                perform { model.select(.corner(wallID: wallID, end: .end)) }
            }
        }
        Button("Delete") {
            perform(on: target) { model.deleteSelection() }
        }
    }

    private func perform(_ command: () -> Void) {
        typing.run(in: model, command)
    }

    /// Selects the element first: the model's commands work on the selection.
    private func perform(on target: PlanEditSelection, _ command: () -> Void) {
        perform {
            model.select(target)
            guard model.selection == target else { return }
            command()
        }
    }
}

/// The four directions of the nudge buttons and actions, as steps on screen.
enum PlanEditNudge: String, CaseIterable, Identifiable, Sendable {
    case left
    case up
    case down
    case right

    var id: String { rawValue }

    var title: String {
        switch self {
        case .left: "Move left"
        case .up: "Move up"
        case .down: "Move down"
        case .right: "Move right"
        }
    }

    var systemImage: String {
        switch self {
        case .left: "arrow.left"
        case .up: "arrow.up"
        case .down: "arrow.down"
        case .right: "arrow.right"
        }
    }

    /// Steps along the plan's x axis (to the right on screen).
    var dx: Int {
        switch self {
        case .left: -1
        case .right: 1
        case .up, .down: 0
        }
    }

    /// Steps along the plan's z axis (down on screen).
    var dz: Int {
        switch self {
        case .up: -1
        case .down: 1
        case .left, .right: 0
        }
    }
}

/// What VoiceOver says about the elements on the plan.
enum PlanEditAccessibility {
    static func hint(isSelected: Bool) -> String {
        let actions = "Use the Actions rotor to move or delete it."
        return isSelected ? actions : "Double-tap to select. " + actions
    }

    static func lockAction(isLocked: Bool) -> String {
        isLocked ? "Unlock length" : "Lock length"
    }

    static func cornerAction(_ end: PlanWallEnd) -> String {
        switch end {
        case .start: "Select start corner"
        case .end: "Select end corner"
        }
    }
}
