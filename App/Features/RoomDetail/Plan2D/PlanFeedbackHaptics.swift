import UIKit
import ScanSpaceKit

/// When the editor ticks under the finger: once when snap guides appear (none before) and
/// once when a collision starts (none before). Pure, so the rule is easy to read.
enum PlanFeedbackHaptics {
    static func shouldTick(from old: LayoutDragFeedback, to new: LayoutDragFeedback) -> Bool {
        let guidesAppeared = old.guides.isEmpty && !new.guides.isEmpty
        let collisionStarted = old.collidingPlacementIDs.isEmpty && !new.collidingPlacementIDs.isEmpty
        return guidesAppeared || collisionStarted
    }
}

/// A light impact tick. Haptics are optional: devices without a Taptic Engine ignore the
/// generator, and nothing depends on it.
@MainActor
final class PlanHapticTicker {
    private var generator: UIImpactFeedbackGenerator?

    init() {}

    /// Wakes the engine at the start of a gesture so the first tick is not late.
    func prepare() {
        makeGenerator().prepare()
    }

    func tick() {
        makeGenerator().impactOccurred()
    }

    private func makeGenerator() -> UIImpactFeedbackGenerator {
        if let generator { return generator }
        let created = UIImpactFeedbackGenerator(style: .light)
        generator = created
        return created
    }
}
