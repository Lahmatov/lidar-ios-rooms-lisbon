import Foundation

/// Paint: litres = area x coats / coverage, plus waste, bought in cans.
public enum PaintCalculator {
    /// - Throws: `FinishCalculationError` for parameters or an area that cannot be used.
    public static func need(area: Double, parameters: PaintParameters) throws -> MaterialNeed {
        try validate(parameters)
        let measured = try PackRounding.checked(area)
        let net = measured * Double(parameters.coats) / parameters.coverage
        return MaterialNeed(unit: .litre, net: net, waste: net * parameters.wasteFraction)
    }

    /// The cans that cover `need` with the smallest total volume; between equal volumes
    /// the one with fewer cans.
    public static func purchase(for need: MaterialNeed, parameters: PaintParameters) throws -> PurchaseQuantity {
        try validate(parameters)
        let litres = try PackRounding.checked(need.total)
        return PurchaseQuantity(packUnit: .can, packs: try cans(covering: litres, sizes: parameters.canSizes))
    }

    static func needAssumptions(_ parameters: PaintParameters) -> [String] {
        let coverage = AssumptionText.number(parameters.coverage)
        let coats = parameters.coats == 1 ? "1 coat" : "\(parameters.coats) coats"
        return [
            "Coverage: \(coverage) m² per litre and coat, \(coats).",
            AssumptionText.waste(parameters.wasteFraction, isEstimate: parameters.wasteFraction == PaintParameters.defaultWaste),
        ]
    }

    static func packAssumptions(_ parameters: PaintParameters) -> [String] {
        let sizes = parameters.canSizes.sorted()
        let list = sizes.map { AssumptionText.number($0) + " L" }.joined(separator: ", ")
        let mark = AssumptionText.estimate(if: sizes == PaintParameters.defaultCanSizes)
        return ["Can sizes: \(list)\(mark)."]
    }

    private static func validate(_ parameters: PaintParameters) throws {
        guard parameters.isValid else {
            throw FinishCalculationError.invalidParameters("Check the coverage, coats, waste and can sizes.")
        }
    }

    // MARK: - Cans

    /// A need above this many of the largest cans is mostly bought in the largest size;
    /// only the rest, between three and four of them, is searched.
    private static let searchedLargestCans = 4
    private static let millilitresPerLitre: Double = 1_000

    private struct Can {
        var size: Double
        var millilitres: Int
    }

    /// Volumes are counted in whole steps (the greatest common divisor of the can sizes,
    /// 500 ml for 1, 2.5, 5 and 10 L), so the search is exact and small: `fewest[v]` is
    /// the smallest number of cans that holds exactly `v` steps.
    private static func cans(covering litres: Double, sizes: [Double]) throws -> [PackCount] {
        let available = try distinctCans(sizes)
        guard let largestCan = available.first else { throw FinishCalculationError.invalidParameters("Add a can size.") }
        let step = available.reduce(0) { greatestCommonDivisor($0, $1.millilitres) }
        let steps = available.map { $0.millilitres / step }
        let usedLitres = litres - PackRounding.tolerance
        let needed = try PackRounding.wholePacks(usedLitres * millilitresPerLitre / Double(step))
        guard needed > 0 else { return [] }

        let largest = largestCan.millilitres / step
        let wholeLargest = Swift.max(0, needed / largest - (searchedLargestCans - 1))
        var counts = try fewestCans(covering: needed - wholeLargest * largest, steps: steps)
        counts[0] += wholeLargest
        return zip(available, counts).filter { $0.1 > 0 }.map { PackCount(size: $0.0.size, count: $0.1) }
    }

    /// The can sizes, largest first, rounded down to whole millilitres (so a purchase
    /// never holds less than it is counted for).
    private static func distinctCans(_ sizes: [Double]) throws -> [Can] {
        var distinct: [Can] = []
        for size in sizes.sorted(by: >) {
            let millilitres = try PackRounding.wholePieces(size * millilitresPerLitre)
            guard millilitres > 0, distinct.last?.millilitres != millilitres else { continue }
            distinct.append(Can(size: size, millilitres: millilitres))
        }
        return distinct
    }

    /// Count per entry of `steps` (descending, all above zero) for the smallest reachable
    /// volume of at least `needed` (above zero).
    private static func fewestCans(covering needed: Int, steps: [Int]) throws -> [Int] {
        let smallest = steps.last ?? 1
        // A multiple of the smallest can always lies in `needed...limit`.
        let limit = needed + smallest - 1
        var fewest = [Int](repeating: Int.max, count: limit + 1)
        var lastCan = [Int](repeating: -1, count: limit + 1)
        fewest[0] = 0
        for volume in 1...limit {
            for (index, step) in steps.enumerated() where step <= volume {
                let before = fewest[volume - step]
                guard before < Int.max, before + 1 < fewest[volume] else { continue }
                fewest[volume] = before + 1
                lastCan[volume] = index
            }
        }
        var counts = [Int](repeating: 0, count: steps.count)
        var remaining = (needed...limit).first { fewest[$0] < Int.max } ?? 0
        while remaining > 0 {
            let index = lastCan[remaining]
            guard index >= 0 else { throw FinishCalculationError.invalidMeasurement }
            counts[index] += 1
            remaining -= steps[index]
        }
        return counts
    }

    private static func greatestCommonDivisor(_ first: Int, _ second: Int) -> Int {
        var (a, b) = (first, second)
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }
}
