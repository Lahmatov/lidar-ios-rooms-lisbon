import SwiftUI
import UIKit
import ScanSpaceKit

/// The placed furniture drawn on top of `FloorPlan2DView`, with the editing gestures:
/// tap selects, a drag that starts on an item moves it, two fingers rotate the selected
/// item (snapped). Built inside `FloorPlan2DView.planOverlay`, so `transform` is exactly
/// the mapping the plan underneath was drawn with.
///
/// Layers, bottom to top: the static items (`StaticPlacementsHost`, redrawn only when the
/// layout changes), the live layer (`LivePlacementLayer`, the moving item with guides,
/// distances and collisions), a transparent gesture surface and the VoiceOver elements.
/// This view itself never reads `LayoutInteractionState`, so a drag tick does not
/// re-evaluate it: gestures only write to `viewModel.interaction`.
///
/// Every placed item is also a VoiceOver element with adjustable (rotate) and custom
/// actions (move, duplicate, lock, delete), so nothing needs a gesture.
///
/// Phase 7: the symbols come from `PlanSymbolCache.shared` (bounded), so leaving the 2D
/// tab and coming back does not build them again.
struct LayoutPlanEditorView: View {
    let viewModel: LayoutEditorViewModel
    let transform: PlanLayout.ViewTransform

    /// `nil` until the current drag decided whether it started on an item.
    @State private var dragStartedOnItem: Bool?
    @State private var isRotating = false
    @GestureState private var isDragGestureActive = false
    @GestureState private var isRotateGestureActive = false

    private var symbolCache: PlanSymbolCache { PlanSymbolCache.shared }

    var body: some View {
        let shapes = LayoutPlanOverlay.shapes(
            for: viewModel.overlayPlacements,
            transform: transform,
            selectedID: viewModel.selectedPlacementID
        )
        ZStack(alignment: .topLeading) {
            StaticPlacementsHost(viewModel: viewModel, transform: transform, symbolCache: symbolCache)
                .allowsHitTesting(false)
            LivePlacementLayer(viewModel: viewModel, transform: transform, symbolCache: symbolCache)
                .allowsHitTesting(false)

            Color.clear
                .contentShape(Rectangle())
                .gesture(tapGesture)
                .simultaneousGesture(dragGesture)
                .simultaneousGesture(rotateGesture)
                .accessibilityHidden(true)

            ForEach(shapes) { shape in
                voiceOverElement(for: shape)
            }
        }
        .onChange(of: isDragGestureActive) { _, active in
            // Runs when the drag ends or is cancelled (the gesture state resets either way).
            guard !active else { return }
            if dragStartedOnItem == true { viewModel.endDrag() }
            dragStartedOnItem = nil
        }
        .onChange(of: isRotateGestureActive) { _, active in
            guard !active else { return }
            if isRotating { viewModel.endRotation() }
            isRotating = false
            // The rotation switched dragging off. A drag that is still running switches it
            // back on when it ends; one that never became active never would.
            if !isDragGestureActive { dragStartedOnItem = nil }
        }
    }

    // MARK: Gestures

    private var tapGesture: some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                viewModel.select(atViewPoint: value.location, transform: transform)
            }
    }

    /// Only a drag that starts on an item moves anything; on empty floor it does nothing.
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: Self.dragMinimumDistance, coordinateSpace: .local)
            .updating($isDragGestureActive) { _, state, _ in state = true }
            .onChanged { value in
                if dragStartedOnItem == nil {
                    dragStartedOnItem = viewModel.beginDrag(atViewPoint: value.startLocation, transform: transform)
                }
                guard dragStartedOnItem == true, !isRotating else { return }
                viewModel.drag(byViewTranslation: value.translation, transform: transform)
            }
    }

    /// Rotates the selected item. SwiftUI's angle grows clockwise on screen; the plan's
    /// rotation grows counter-clockwise seen from above, hence the minus.
    private var rotateGesture: some Gesture {
        RotateGesture(minimumAngleDelta: .degrees(Self.rotateMinimumDegrees))
            .updating($isRotateGestureActive) { _, state, _ in state = true }
            .onChanged { value in
                if !isRotating {
                    // A two-finger rotation must not also move the item.
                    if dragStartedOnItem == true { viewModel.cancelGesture() }
                    dragStartedOnItem = false
                    isRotating = viewModel.beginRotation()
                }
                guard isRotating else { return }
                // NOTE: Check on device that turning the fingers clockwise turns the item
                // clockwise on screen; flip the sign here if it does not.
                viewModel.rotation(byDegrees: -value.rotation.degrees)
            }
    }

    private static let dragMinimumDistance: CGFloat = 4
    private static let rotateMinimumDegrees: Double = 2

    // MARK: Accessibility

    /// An invisible element over the item's footprint for VoiceOver.
    private func voiceOverElement(for shape: PlacementShape) -> some View {
        let bounds = Self.boundingRect(of: shape.corners)
        let id = shape.id
        let step = LayoutEditorViewModel.nudgeStepMeters
        return Color.clear
            .frame(width: Swift.max(bounds.width, 1), height: Swift.max(bounds.height, 1))
            .position(x: bounds.midX, y: bounds.midY)
            // NOTE: Hit testing is off so touches reach the canvas gestures; VoiceOver still
            // finds the element. Verify on device that each item can be swiped to.
            .allowsHitTesting(false)
            .accessibilityElement()
            // The description already ends in ", locked" for a locked placement, so VoiceOver
            // users know before they try to move it.
            .accessibilityLabel(viewModel.accessibilityDescription(forPlacement: id))
            .accessibilityAddTraits(shape.isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint(Self.hint(isSelected: shape.isSelected))
            .accessibilityAction { viewModel.select(placementID: id) }
            .accessibilityAdjustableAction { direction in
                viewModel.select(placementID: id)
                guard viewModel.canTransformSelected else { return }
                switch direction {
                case .increment: viewModel.rotateSelected(byDegrees: -viewModel.rotationStepDegrees)
                case .decrement: viewModel.rotateSelected(byDegrees: viewModel.rotationStepDegrees)
                @unknown default: break
                }
                announcePose(of: id)
            }
            .accessibilityActions {
                if !shape.isLocked {
                    Button("Move up") { move(id, dx: 0, dz: -step) }
                    Button("Move down") { move(id, dx: 0, dz: step) }
                    Button("Move left") { move(id, dx: -step, dz: 0) }
                    Button("Move right") { move(id, dx: step, dz: 0) }
                    Button("Delete") { remove(id) }
                }
                Button("Duplicate") { duplicate(id) }
                Button(shape.isLocked ? "Unlock" : "Lock") { toggleLock(id) }
            }
    }

    /// Double-tap only selects, so the hint leaves that out once the item is selected.
    /// Move and delete are custom actions (VoiceOver's Actions rotor).
    private static func hint(isSelected: Bool) -> String {
        let actions = "Swipe up or down to rotate. Use the Actions rotor to move, duplicate, lock or delete it."
        return isSelected ? actions : "Double-tap to select. " + actions
    }

    private func duplicate(_ id: UUID) {
        viewModel.select(placementID: id)
        guard viewModel.selectedPlacementID == id else { return }
        LayoutEditAnnouncer.duplicateSelected(in: viewModel)
    }

    private func toggleLock(_ id: UUID) {
        viewModel.select(placementID: id)
        guard viewModel.selectedPlacementID == id else { return }
        LayoutEditAnnouncer.toggleLockSelected(in: viewModel)
    }

    private func move(_ id: UUID, dx: Double, dz: Double) {
        viewModel.select(placementID: id)
        viewModel.nudgeSelected(dx: dx, dz: dz)
        announcePose(of: id)
    }

    private func remove(_ id: UUID) {
        LayoutEditAnnouncer.remove(placementID: id, in: viewModel)
    }

    /// Tells VoiceOver where the item stands after a rotate or move action (size, angle and
    /// room), once per action. Silent when the edit was not possible.
    private func announcePose(of id: UUID) {
        guard viewModel.canEdit, viewModel.selectedPlacementID == id else { return }
        let description = viewModel.accessibilityDescription(forPlacement: id)
        guard !description.isEmpty else { return }
        AccessibilityNotification.Announcement(description).post()
    }

    private static func boundingRect(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            minX = Swift.min(minX, point.x)
            maxX = Swift.max(maxX, point.x)
            minY = Swift.min(minY, point.y)
            maxY = Swift.max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
