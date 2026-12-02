import SwiftUI
import UIKit
import ScanSpaceKit

/// The placed furniture drawn on top of `FloorPlan2DView`, with the editing gestures:
/// tap selects, a drag that starts on an item moves it, two fingers rotate the selected
/// item (snapped). Built inside `FloorPlan2DView.planOverlay`, so `transform` is exactly
/// the mapping the plan underneath was drawn with.
///
/// Every placed item is also a VoiceOver element with adjustable (rotate) and custom
/// actions (move, delete), so nothing needs a gesture.
struct LayoutPlanEditorView: View {
    @Bindable var viewModel: LayoutEditorViewModel
    let transform: PlanLayout.ViewTransform

    /// `nil` until the current drag decided whether it started on an item.
    @State private var dragStartedOnItem: Bool?
    @State private var isRotating = false
    @GestureState private var isDragGestureActive = false
    @GestureState private var isRotateGestureActive = false

    var body: some View {
        let shapes = LayoutPlanOverlay.shapes(
            for: viewModel.overlayPlacements,
            transform: transform,
            selectedID: viewModel.selectedPlacementID
        )
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                LayoutPlanRenderer(shapes: shapes).draw(in: context)
            }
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

    private static let dragMinimumDistance: CGFloat = 6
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
            .accessibilityLabel(viewModel.accessibilityDescription(forPlacement: id))
            .accessibilityAddTraits(shape.isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint(Self.hint(isSelected: shape.isSelected))
            .accessibilityAction { viewModel.select(placementID: id) }
            .accessibilityAdjustableAction { direction in
                viewModel.select(placementID: id)
                switch direction {
                case .increment: viewModel.rotateSelected(byDegrees: -viewModel.rotationStepDegrees)
                case .decrement: viewModel.rotateSelected(byDegrees: viewModel.rotationStepDegrees)
                @unknown default: break
                }
                announcePose(of: id)
            }
            .accessibilityActions {
                Button("Move up") { move(id, dx: 0, dz: -step) }
                Button("Move down") { move(id, dx: 0, dz: step) }
                Button("Move left") { move(id, dx: -step, dz: 0) }
                Button("Move right") { move(id, dx: step, dz: 0) }
                Button("Delete") { remove(id) }
            }
    }

    /// Double-tap only selects, so the hint leaves that out once the item is selected.
    /// Move and delete are custom actions (VoiceOver's Actions rotor).
    private static func hint(isSelected: Bool) -> String {
        let actions = "Swipe up or down to rotate. Use the Actions rotor to move or delete it."
        return isSelected ? actions : "Double-tap to select. " + actions
    }

    private func move(_ id: UUID, dx: Double, dz: Double) {
        viewModel.select(placementID: id)
        viewModel.nudgeSelected(dx: dx, dz: dz)
        announcePose(of: id)
    }

    private func remove(_ id: UUID) {
        let name = viewModel.resolution.placements.first(where: { $0.id == id })?.item.name ?? "Item"
        viewModel.removePlacement(id: id)
        // Nothing is removed while a layout operation is running.
        guard viewModel.layout?.placement(id: id) == nil else { return }
        let message = "\(name) removed from the layout"
        AccessibilityNotification.Announcement(message).post()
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

// MARK: - Drawing

/// Fills each placed item in its colour, draws its front edge thicker, its name when it
/// fits and an outline around the selected one.
private struct LayoutPlanRenderer {
    let shapes: [PlacementShape]

    private enum Style {
        static let fillOpacity = 0.85
        static let outline = Color(uiColor: .label).opacity(0.6)
        static let selection = Color.accentColor
        static let outlineWidth: CGFloat = 1
        static let frontWidth: CGFloat = 3
        static let selectionWidth: CGFloat = 3
        static let selectionDash: [CGFloat] = [6, 3]
        static let labelInset: CGFloat = 4
        static let measureSize = CGSize(width: 10_000, height: 10_000)
        /// Above this relative luminance the label is dark, below it light.
        static let darkTextLuminance = 0.55
    }

    func draw(in context: GraphicsContext) {
        for shape in shapes {
            let outline = Self.polygon(shape.corners)
            context.fill(outline, with: .color(Self.color(shape.color).opacity(Style.fillOpacity)))
            context.stroke(outline, with: .color(Style.outline), lineWidth: Style.outlineWidth)
            context.stroke(
                Self.line(from: shape.frontStart, to: shape.frontEnd),
                with: .color(Style.outline),
                style: StrokeStyle(lineWidth: Style.frontWidth, lineCap: .round)
            )
            drawLabel(shape, in: context)
            if shape.isSelected {
                context.stroke(
                    outline,
                    with: .color(Style.selection),
                    style: StrokeStyle(lineWidth: Style.selectionWidth, lineJoin: .round, dash: Style.selectionDash)
                )
            }
        }
    }

    private func drawLabel(_ shape: PlacementShape, in context: GraphicsContext) {
        let color = shape.color
        let luminance = 0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
        let textColor: Color = luminance > Style.darkTextLuminance ? .black : .white
        let text = context.resolve(Text(shape.label).font(.caption2).foregroundStyle(textColor))
        let size = text.measure(in: Style.measureSize)
        guard Double(size.width + 2 * Style.labelInset) <= shape.labelLength,
              Double(size.height) <= shape.labelThickness
        else { return }
        var labelContext = context
        labelContext.translateBy(x: shape.center.x, y: shape.center.y)
        labelContext.rotate(by: .radians(shape.labelAngle))
        labelContext.draw(text, at: .zero, anchor: .center)
    }

    static func color(_ color: FurnitureColor) -> Color {
        Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: 1)
    }

    private static func polygon(_ points: [CGPoint]) -> Path {
        Path { path in
            guard points.count >= 2 else { return }
            path.addLines(points)
            path.closeSubpath()
        }
    }

    private static func line(from start: CGPoint, to end: CGPoint) -> Path {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
    }
}
