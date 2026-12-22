import SwiftUI
import UIKit

/// Empties the 2D plan's caches (`PlanSymbolCache`, `PlanLayoutCache`; both are bounded
/// by an LRU limit as well) when the system reports memory pressure. They are rebuilt on
/// demand, so the only cost is one layout pass.
@MainActor
enum PlanCacheMemoryPressure {
    static func release(
        symbols: PlanSymbolCache = PlanSymbolCache.shared,
        layouts: PlanLayoutCache = PlanLayoutCache.shared
    ) {
        symbols.removeAll()
        layouts.removeAll()
    }
}

extension View {
    /// Empties the plan caches on `UIApplication.didReceiveMemoryWarningNotification`.
    /// Put on a view that exists while a plan is on screen.
    @MainActor
    func releasesPlanCachesOnMemoryWarning() -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            PlanCacheMemoryPressure.release()
        }
    }
}
