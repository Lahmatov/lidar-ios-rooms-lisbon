import Foundation
import ScanSpaceKit

/// Builds each plan symbol once per `ParametricModelRequest` (never per frame) and keeps
/// the most recently used ones in a bounded `LRUCache`. Only used from the main actor,
/// while views are built; the symbols it returns are plain values the `Canvas` closures
/// capture.
///
/// `shared` serves the editor layers and the proposal preview, so leaving the 2D tab and
/// coming back (which rebuilds the plan views) does not build the symbols again.
@MainActor
final class PlanSymbolCache {
    static let shared = PlanSymbolCache()

    /// Most symbols kept (a layout has far fewer distinct requests).
    static let capacity = 256

    private var symbols: LRUCache<ParametricModelRequest, PlanSymbol>
    private let builder = ParametricFurnitureModelBuilder()
    /// How many symbols were built (cache misses). For tests.
    private(set) var buildCount = 0

    init(capacity: Int = 256) {
        symbols = LRUCache(countLimit: capacity)
    }

    var count: Int { symbols.count }

    func symbol(for request: ParametricModelRequest) -> PlanSymbol {
        if let cached = symbols.value(forKey: request) { return cached }
        let symbol = PlanSymbolBuilder.symbol(for: builder.model(for: request))
        buildCount += 1
        symbols.insert(symbol, forKey: request)
        return symbol
    }

    /// The symbols of every shape that has a request, keyed by the request.
    func symbols(for shapes: [PlacementShape]) -> [ParametricModelRequest: PlanSymbol] {
        symbolsByRequest(shapes.compactMap { $0.parametric })
    }

    /// The symbols of the scanned objects that have a furniture model.
    func symbols(for objects: [PlanLayout.ObjectShape]) -> [ParametricModelRequest: PlanSymbol] {
        symbolsByRequest(objects.compactMap { $0.parametric })
    }

    private func symbolsByRequest(_ requests: [ParametricModelRequest]) -> [ParametricModelRequest: PlanSymbol] {
        var result: [ParametricModelRequest: PlanSymbol] = [:]
        for request in requests where result[request] == nil {
            result[request] = symbol(for: request)
        }
        return result
    }

    func removeAll() {
        symbols.removeAll()
    }
}
