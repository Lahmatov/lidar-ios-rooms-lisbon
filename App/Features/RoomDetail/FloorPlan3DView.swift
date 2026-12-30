import SwiftUI
import ScanSpaceKit

/// Orbitable 3D view of a `FloorPlan`, built from the plan itself (floors, walls, doors,
/// windows, scanned objects), so it also works for the sample apartment in the Simulator.
/// Scanned objects show their category's procedural model (a box when there is none).
/// The scene is layered by plan element id (`FloorPlanSceneGraph`); placed catalog items
/// (`placedFurniture`) show their attached model when it loads, else their procedural
/// model, else a box in the item's colour. Moving them never rebuilds the shell or moves
/// the camera.
///
/// Gestures: drag to orbit, pinch to zoom, two fingers to pan, tap an item to select it.
/// `commandRequest` is the non-gesture alternative, shared with `ModelViewer` (see
/// `ViewerCommand`). Camera presets (top, perspective, walk-through) and the wall mode
/// (cut-away, see-through, solid) are the view's own overlay controls.
///
/// Phase 7: the scene sits in an equatable host that compares only the data it shows
/// (`FloorPlan3DSceneInputs`), never the callbacks, so a parent that re-evaluates with
/// the same data (a new closure, a status text elsewhere) does not reach the SceneKit
/// view's update. The graphics quality comes from the environment inside
/// `FloorPlanSceneView`; screens never pass it.
struct FloorPlan3DView: View {
    let plan: FloorPlan
    /// `false` hides the scanned furniture and shows only the empty shell.
    var showsObjects = true
    /// The latest button / VoiceOver request; applied once per `id`.
    var commandRequest: ViewerCommandRequest?
    /// The open layout's items (`LayoutSolidBuilder`).
    var placedFurniture: [PlacedFurnitureSolid] = []
    /// `CatalogStoring.catalogDirectory`, to resolve `PlacedFurnitureSolid.modelPath`.
    var catalogDirectory: URL?
    /// Change it after the catalog was re-read: a replaced model file keeps its path, so
    /// the scene cannot see the change in `placedFurniture`.
    var catalogRevision = 0
    /// The editor's live gesture state: the item being dragged or rotated in the 2D plan
    /// is shown at `interaction.livePose` without rebuilding anything else.
    var interaction: LayoutInteractionState?
    /// The selected placement, outlined in the scene.
    var selectedPlacementID: UUID?
    /// A tap in the scene: the id of the placed item under it, or `nil` for empty space.
    var onSelectPlacement: (@MainActor (UUID?) -> Void)?
    /// How VoiceOver presents the scene. Set it here instead of putting
    /// `accessibilityElement(children: .ignore)` on the whole view, which would hide the
    /// camera and wall buttons.
    var sceneAccessibility: FloorPlanSceneAccessibility?
    /// The chosen finishes (Phase 8). Changing them swaps materials only: the scene is
    /// never rebuilt and the camera does not move.
    var finishes = Scene3DFinishes.none

    var body: some View {
        if plan.isEmpty {
            RetroEmptyState("Nothing to show")
        } else {
            FloorPlan3DSceneHost(
                inputs: FloorPlan3DSceneInputs(
                    plan: plan,
                    showsObjects: showsObjects,
                    commandRequest: commandRequest,
                    placedFurniture: placedFurniture,
                    catalogDirectory: catalogDirectory,
                    catalogRevision: catalogRevision,
                    selectedPlacementID: selectedPlacementID,
                    interactionID: interaction.map { ObjectIdentifier($0) },
                    accessibilityText: sceneAccessibility.map {
                        FloorPlanSceneAccessibilityText(label: $0.label, value: $0.value, hint: $0.hint)
                    },
                    finishes: finishes
                ),
                interaction: interaction,
                onSelectPlacement: onSelectPlacement,
                onAdjust: sceneAccessibility?.onAdjust
            )
            .equatable()
        }
    }
}

/// The data the scene shows, compared before the scene view is updated.
struct FloorPlan3DSceneInputs: Equatable, Sendable {
    var plan: FloorPlan
    var showsObjects: Bool
    var commandRequest: ViewerCommandRequest?
    var placedFurniture: [PlacedFurnitureSolid]
    var catalogDirectory: URL?
    var catalogRevision: Int
    var selectedPlacementID: UUID?
    /// Which interaction object the live pose comes from (the pose itself is read in the
    /// host's `body`, so a drag tick updates the scene through Observation).
    var interactionID: ObjectIdentifier?
    var accessibilityText: FloorPlanSceneAccessibilityText?
    var finishes = Scene3DFinishes.none
}

/// The texts of `FloorPlanSceneAccessibility`, without its callback.
struct FloorPlanSceneAccessibilityText: Equatable, Sendable {
    var label: String
    var value: String
    var hint: String
}

/// The scene with its camera and wall controls. Equatable over `inputs` only: the
/// callbacks capture long-lived objects (the editor, a state setter) and do the same
/// thing in every new copy.
private struct FloorPlan3DSceneHost: View, Equatable {
    let inputs: FloorPlan3DSceneInputs
    let interaction: LayoutInteractionState?
    let onSelectPlacement: (@MainActor (UUID?) -> Void)?
    let onAdjust: (@MainActor (AccessibilityAdjustmentDirection) -> Void)?

    @State private var cameraRequest = Scene3DCameraRequest(id: 0, preset: .perspective)
    @State private var wallMode = Scene3DWallDisplayMode.cutAway

    nonisolated static func == (lhs: FloorPlan3DSceneHost, rhs: FloorPlan3DSceneHost) -> Bool {
        lhs.inputs == rhs.inputs
    }

    var body: some View {
        // Read here, so Observation re-runs only this body (and the representable's
        // update, which moves one node) on every drag tick.
        let livePose = interaction?.livePose
        FloorPlanSceneView(
            plan: inputs.plan,
            showsObjects: inputs.showsObjects,
            commandRequest: inputs.commandRequest,
            placedFurniture: inputs.placedFurniture,
            catalogDirectory: inputs.catalogDirectory,
            catalogRevision: inputs.catalogRevision,
            livePose: livePose,
            selectedPlacementID: inputs.selectedPlacementID,
            onSelectPlacement: onSelectPlacement,
            cameraRequest: cameraRequest,
            wallMode: wallMode,
            finishes: inputs.finishes
        )
        .modifier(FloorPlanSceneAccessibilityModifier(text: inputs.accessibilityText, onAdjust: onAdjust))
        .overlay(alignment: .topTrailing) {
            FloorPlanSceneControls(
                preset: cameraRequest.preset,
                wallMode: wallMode,
                onSelectPreset: { preset in
                    cameraRequest = Scene3DCameraRequest(id: cameraRequest.id + 1, preset: preset)
                },
                onSelectWallMode: { mode in wallMode = mode }
            )
        }
        .onChange(of: inputs.commandRequest) { _, request in
            // `.reset` returns to the perspective preset inside the scene view; only
            // the highlighted button changes here (same id: no second camera move).
            if request?.command == .reset {
                cameraRequest = Scene3DCameraRequest(id: cameraRequest.id, preset: .perspective)
            }
        }
    }
}

/// VoiceOver's description of the 3D scene itself: one element with a label, a value and
/// swipe up / down to turn the view. The camera preset and wall buttons drawn on top of
/// the scene stay separate elements.
struct FloorPlanSceneAccessibility {
    var label: String
    var value: String
    var hint: String = ""
    /// VoiceOver's swipe up (`.increment`) or down (`.decrement`) on the scene.
    var onAdjust: @MainActor (AccessibilityAdjustmentDirection) -> Void
}

private struct FloorPlanSceneAccessibilityModifier: ViewModifier {
    let text: FloorPlanSceneAccessibilityText?
    let onAdjust: (@MainActor (AccessibilityAdjustmentDirection) -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let text {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text.label)
                .accessibilityValue(text.value)
                .accessibilityHint(text.hint)
                .accessibilityAddTraits(.isImage)
                .accessibilityAdjustableAction { direction in
                    onAdjust?(direction)
                }
        } else {
            content
        }
    }
}

#Preview {
    let corners = [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3)]
    let roomID = UUID()
    let wallIDs = (0..<4).map { _ in UUID() }
    let walls = (0..<4).map { index in
        FloorPlan.Wall(
            id: wallIDs[index], roomID: roomID, start: corners[index], end: corners[(index + 1) % 4],
            thickness: 0.1, height: 2.5
        )
    }
    let plan = FloorPlan(
        rooms: [FloorPlan.Room(id: roomID, name: "Room", polygon: corners)],
        walls: walls,
        doors: [FloorPlan.Door(
            wallID: wallIDs[2], start: PlanPoint(x: 1.4, z: 3), end: PlanPoint(x: 0.5, z: 3), height: 2
        )],
        windows: [FloorPlan.Window(
            wallID: wallIDs[0], start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2.5, z: 0), height: 1.2, sillHeight: 0.9
        )],
        objects: [FloorPlan.ExistingObject(
            category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.4), width: 2, depth: 0.9, height: 0.8
        )]
    )
    return FloorPlan3DView(plan: plan)
}
