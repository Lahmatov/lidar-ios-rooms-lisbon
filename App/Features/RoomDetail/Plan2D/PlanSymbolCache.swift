import Foundation
import ScanSpaceKit

/// Builds each plan symbol once per `ParametricModelRequest` (never per frame). A view
/// keeps one in `@State`; it is only used from the main actor, while views are built,
/// and the symbols it returns are plain values the `Canvas` closures capture.
@MainActor
final class PlanSymbolCache {
    /// Past this many distinct requests the cache starts again (a layout has far fewer).
    static let capacity = 256

    private var symbols: [ParametricModelRequest: PlanSymbol] = [:]
    private let builder = ParametricFurnitureModelBuilder()

    init() {}

    func symbol(for request: ParametricModelRequest) -> PlanSymbol {
        if let cached = symbols[request] { return cached }
        let symbol = PlanSymbolBuilder.symbol(for: builder.model(for: request))
        if symbols.count >= Self.capacity { symbols.removeAll(keepingCapacity: true) }
        symbols[request] = symbol
        return symbol
    }

    /// The symbols of every shape that has a request, keyed by the request.
    func symbols(for shapes: [PlacementShape]) -> [ParametricModelRequest: PlanSymbol] {
        var result: [ParametricModelRequest: PlanSymbol] = [:]
        for shape in shapes {
            guard let request = shape.parametric, result[request] == nil else { continue }
            result[request] = symbol(for: request)
        }
        return result
    }
}
