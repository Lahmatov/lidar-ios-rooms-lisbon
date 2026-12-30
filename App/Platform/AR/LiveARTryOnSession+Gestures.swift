#if !targetEnvironment(simulator)
import Foundation
import RealityKit
import ScanSpaceKit
import UIKit

/// Touches on the camera view: tap, one-finger drag and two-finger turn of the selected
/// item. There is no pinch recogniser and nothing here scales. While a finger is down the
/// item moves without telling the view model; the end of the gesture is one `.itemMoved`.
extension LiveARTryOnSession {
    /// The drag or turn in progress.
    struct LiveGesture {
        enum Kind { case drag, turn }

        let kind: Kind
        let itemID: UUID
        let startPose: FurniturePose3D
        /// From where the finger met the item's plane to the item's position, so the item
        /// does not jump under the finger.
        let grabOffset: SIMD3<Double>
    }

    func setInteraction(_ interaction: ARTryOnInteraction) {
        self.interaction = interaction
        applyInteraction()
    }

    // MARK: Recognisers

    func installGestures(on view: ARView) {
        let tap = UITapGestureRecognizer(target: gestureTarget, action: #selector(ARTryOnGestureTarget.tapped(_:)))
        let pan = UIPanGestureRecognizer(target: gestureTarget, action: #selector(ARTryOnGestureTarget.panned(_:)))
        pan.maximumNumberOfTouches = 1
        let rotation = UIRotationGestureRecognizer(
            target: gestureTarget, action: #selector(ARTryOnGestureTarget.rotated(_:))
        )
        gestureRecognizers = [tap, pan, rotation]
        for recognizer in gestureRecognizers { view.addGestureRecognizer(recognizer) }
        applyInteraction()
    }

    func removeGestures(from view: ARView) {
        for recognizer in gestureRecognizers { view.removeGestureRecognizer(recognizer) }
        gestureRecognizers = []
        liveGesture = nil
    }

    /// Disabling a recogniser in the middle of a gesture cancels it, which reports the
    /// item where it stands (`finishGesture`).
    private func applyInteraction() {
        for recognizer in gestureRecognizers {
            let isTap = recognizer is UITapGestureRecognizer
            recognizer.isEnabled = isTap ? interaction != .none : interaction == .moveItems
        }
    }

    // MARK: Tap

    func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let view = runningView else { return }
        let point = recognizer.location(in: view)
        if interaction == .moveItems, let entity = view.entity(at: point), let id = itemID(of: entity) {
            send(.itemTapped(id))
            return
        }
        if let hit = floorHit(at: point) { send(.floorTapped(hit)) }
    }

    /// The item an entity belongs to: itself or the nearest parent that is a wrapper.
    private func itemID(of entity: Entity) -> UUID? {
        var current: Entity? = entity
        while let candidate = current {
            if let id = UUID(uuidString: candidate.name), entries[id]?.wrapper === candidate { return id }
            current = candidate.parent
        }
        return nil
    }

    // MARK: Drag

    func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let view = recognizer.view as? ARView else { return }
        let location = recognizer.location(in: view)
        switch recognizer.state {
        case .began:
            // The recogniser starts a few points late: grab where the finger went down.
            let moved = recognizer.translation(in: view)
            beginDrag(at: CGPoint(x: location.x - moved.x, y: location.y - moved.y), in: view)
            updateDrag(to: location, in: view)
        case .changed:
            updateDrag(to: location, in: view)
        case .ended, .cancelled, .failed:
            finishGesture(.drag)
        default:
            break
        }
    }

    /// Starts only on the selected item (also when another item is in front of it).
    private func beginDrag(at point: CGPoint, in view: ARView) {
        guard liveGesture == nil, runState == .running, let item = selectedMovableItem,
              view.entities(at: point).contains(where: { itemID(of: $0) == item.id }),
              let grabbed = planePoint(under: point, height: item.pose.position.y, in: view)
        else { return }
        liveGesture = LiveGesture(
            kind: .drag, itemID: item.id, startPose: item.pose, grabOffset: item.pose.position - grabbed
        )
    }

    private func updateDrag(to point: CGPoint, in view: ARView) {
        guard let gesture = liveGesture, gesture.kind == .drag,
              let target = planePoint(under: point, height: gesture.startPose.position.y, in: view)
        else { return }
        var pose = gesture.startPose
        pose.position.x = target.x + gesture.grabOffset.x
        pose.position.z = target.z + gesture.grabOffset.z
        movePose(ofItem: gesture.itemID, to: pose)
    }

    /// Where the touch meets the horizontal plane the item stands on. Computed from the
    /// touch ray instead of a raycast against detected planes, so an item does not climb
    /// on tables and moves on where ARKit has not seen the floor yet.
    private func planePoint(under point: CGPoint, height: Double, in view: ARView) -> SIMD3<Double>? {
        guard let ray = view.ray(through: point) else { return nil }
        return ARTryOnGestureMath.point(origin: ray.origin, direction: ray.direction, atHeight: height)
    }

    // MARK: Turn

    /// Two fingers anywhere turn the selected item: they rarely both fit on it.
    func handleRotation(_ recognizer: UIRotationGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard liveGesture == nil, runState == .running, let item = selectedMovableItem else { return }
            liveGesture = LiveGesture(
                kind: .turn, itemID: item.id, startPose: item.pose, grabOffset: SIMD3<Double>(0, 0, 0)
            )
            updateTurn(by: recognizer.rotation)
        case .changed:
            updateTurn(by: recognizer.rotation)
        case .ended, .cancelled, .failed:
            finishGesture(.turn)
        default:
            break
        }
    }

    private func updateTurn(by rotation: CGFloat) {
        guard let gesture = liveGesture, gesture.kind == .turn else { return }
        let pose = ARTryOnGestureMath.turned(gesture.startPose, byScreenRadians: Double(rotation))
        movePose(ofItem: gesture.itemID, to: pose)
    }

    // MARK: End

    private var selectedMovableItem: ARTryOnItem? {
        guard let id = selectedItemID, let item = entries[id]?.item, item.isMovable else { return nil }
        return item
    }

    /// Reports where the item stands. A cancelled gesture is reported too: the item has
    /// moved on the screen, and the view model must know the same place.
    private func finishGesture(_ kind: LiveGesture.Kind) {
        guard let gesture = liveGesture, gesture.kind == kind else { return }
        liveGesture = nil
        guard let item = entries[gesture.itemID]?.item else { return }
        send(.itemMoved(id: item.id, pose: item.pose))
    }
}

/// Target of the recognisers: UIKit needs an Objective-C object, the session is none.
@MainActor
final class ARTryOnGestureTarget: NSObject {
    private let onTap: @MainActor (UITapGestureRecognizer) -> Void
    private let onPan: @MainActor (UIPanGestureRecognizer) -> Void
    private let onRotation: @MainActor (UIRotationGestureRecognizer) -> Void

    init(
        onTap: @escaping @MainActor (UITapGestureRecognizer) -> Void,
        onPan: @escaping @MainActor (UIPanGestureRecognizer) -> Void,
        onRotation: @escaping @MainActor (UIRotationGestureRecognizer) -> Void
    ) {
        self.onTap = onTap
        self.onPan = onPan
        self.onRotation = onRotation
        super.init()
    }

    @objc func tapped(_ recognizer: UITapGestureRecognizer) { onTap(recognizer) }

    @objc func panned(_ recognizer: UIPanGestureRecognizer) { onPan(recognizer) }

    @objc func rotated(_ recognizer: UIRotationGestureRecognizer) { onRotation(recognizer) }
}
#endif
