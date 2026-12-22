import Foundation
import Synchronization
@testable import ScanSpaceKit

/// In-memory `FloorPlanStoring` with switchable failures, keyed by scan folder.
/// Shared by the room view-model tests of Phase 3.
final class RoomFakeFloorPlanStore: FloorPlanStoring {
    struct State {
        /// Plans by scan folder; a folder without an entry throws `FloorPlanError.missing`.
        var plans: [URL: FloorPlan] = [:]
        var loadError: FloorPlanError?
        var saveError: FloorPlanError?
        var loadCalls: [URL] = []
        var saveCalls: [URL] = []
    }

    private let state: Mutex<State>

    init(plans: [URL: FloorPlan] = [:]) {
        state = Mutex(State(plans: plans))
    }

    func update(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var snapshot: State { state.withLock { $0 } }

    func loadFloorPlan(inScanFolder folder: URL) throws -> FloorPlan {
        try state.withLock { state in
            state.loadCalls.append(folder)
            if let error = state.loadError { throw error }
            guard let plan = state.plans[folder] else { throw FloorPlanError.missing }
            return plan
        }
    }

    func saveFloorPlan(_ plan: FloorPlan, inScanFolder folder: URL) throws {
        try state.withLock { state in
            state.saveCalls.append(folder)
            if let error = state.saveError { throw error }
            state.plans[folder] = plan
        }
    }
}
