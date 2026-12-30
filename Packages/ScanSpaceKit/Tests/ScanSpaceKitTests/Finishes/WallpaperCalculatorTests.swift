import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("WallpaperCalculator")
struct WallpaperCalculatorTests {
    typealias Support = FinishEstimateTestSupport

    private func rolls(_ strips: [WallpaperStripGroup], reserve: Int = 0) throws -> Int {
        let need = MaterialNeed(unit: .meter, net: 0, waste: 0, strips: strips)
        let purchase = try WallpaperCalculator.purchase(for: need, parameters: WallpaperParameters(reserveRolls: reserve))
        #expect(purchase.packUnit == .roll)
        return purchase.packCount
    }

    // MARK: Strips

    @Test("a free match cuts the height plus the trim")
    func freeMatch() throws {
        // 4 m wide: 4 / 0.53 = 7.55 -> 8 strips of 2.5 + 0.1 = 2.6 m.
        // Net 8 x 2.5 = 20 m, waste 8 x 0.1 = 0.8 m.
        let need = try WallpaperCalculator.need(area: 10, height: 2.5, parameters: WallpaperParameters())
        #expect(need.unit == .meter)
        #expect(Support.isClose(need.net, 20))
        #expect(Support.isClose(need.waste, 0.8))
        let strip = try #require(need.strips.first)
        #expect(need.strips.count == 1)
        #expect(strip.count == 8)
        #expect(Support.isClose(strip.cutLength, 2.6))
    }

    @Test("a wall of exactly ten strips does not get an eleventh")
    func exactStrips() throws {
        // 5.3 m / 0.53 m = 10 strips; 5.31 m needs 11.
        let exact = try WallpaperCalculator.need(area: 5.3 * 2.5, height: 2.5, parameters: WallpaperParameters())
        let above = try WallpaperCalculator.need(area: 5.31 * 2.5, height: 2.5, parameters: WallpaperParameters())
        #expect(exact.strips.first?.count == 10)
        #expect(above.strips.first?.count == 11)
    }

    @Test("a straight match rounds the cut up to whole repeats")
    func straightMatch() throws {
        // 2.6 m / 0.64 m = 4.06 -> 5 repeats = 3.2 m. Waste 8 x (3.2 - 2.5) = 5.6 m.
        let parameters = WallpaperParameters(patternRepeat: 0.64, match: .straight)
        let need = try WallpaperCalculator.need(area: 10, height: 2.5, parameters: parameters)
        let strip = try #require(need.strips.first)
        #expect(Support.isClose(strip.cutLength, 3.2))
        #expect(Support.isClose(need.waste, 5.6))
    }

    @Test("a cut that is already whole repeats stays as it is")
    func straightMatchExactRepeat() throws {
        // 2.4 + 0.1 = 2.5 m = 5 repeats of 0.5 m.
        let parameters = WallpaperParameters(patternRepeat: 0.5, match: .straight)
        let need = try WallpaperCalculator.need(area: 9.6, height: 2.4, parameters: parameters)
        let strip = try #require(need.strips.first)
        #expect(Support.isClose(strip.cutLength, 2.5))
    }

    @Test("an offset match adds half a repeat to the straight cut")
    func offsetMatch() throws {
        // 3.2 m + 0.64 / 2 = 3.52 m.
        let parameters = WallpaperParameters(patternRepeat: 0.64, match: .offset)
        let need = try WallpaperCalculator.need(area: 10, height: 2.5, parameters: parameters)
        let strip = try #require(need.strips.first)
        #expect(Support.isClose(strip.cutLength, 3.52))
        let sentences = WallpaperCalculator.needAssumptions(parameters)
        let isMarked = sentences.contains { $0.hasPrefix("Offset match") && $0.hasSuffix("(estimate).") }
        #expect(isMarked)
    }

    @Test("a match without a repeat, or a repeat without a match, changes nothing", arguments: [
        WallpaperParameters(patternRepeat: 0, match: .straight),
        WallpaperParameters(patternRepeat: 0, match: .offset),
        WallpaperParameters(patternRepeat: 0.64, match: .free),
    ])
    func noPattern(parameters: WallpaperParameters) throws {
        let cut = try WallpaperCalculator.cutLength(height: 2.5, parameters: parameters)
        #expect(Support.isClose(cut, 2.6))
    }

    @Test("openings count only when the policy deducts them")
    func openings() throws {
        // 4 x 2.5 m with a 2 m² door. Not deducted: 8 strips. Deducted: 8 m² / 2.5 m =
        // 3.2 m wide, 3.2 / 0.53 = 6.04 -> 7 strips.
        let faces = [Support.face(Support.ref(1), length: 4, openings: [Support.door()])]
        let kept = try WallpaperCalculator.need(faces: faces, parameters: WallpaperParameters())
        let deducted = try WallpaperCalculator.need(faces: faces, parameters: WallpaperParameters(openings: .deductAll))
        #expect(kept.strips.first?.count == 8)
        #expect(deducted.strips.first?.count == 7)
    }

    @Test("strips are counted per face and joined by cut length, longest first")
    func stripsPerFace() throws {
        // Two faces of 1 m: 1 / 0.53 = 1.89 -> 2 strips of 2.6 m each. One face of 3 m,
        // 3 m high: 3 / 0.53 = 5.66 -> 6 strips of 3.1 m.
        let faces = [
            Support.face(Support.ref(1), length: 1),
            Support.face(Support.ref(2), length: 3, height: 3),
            Support.face(Support.ref(3), length: 1),
        ]
        let need = try WallpaperCalculator.need(faces: faces, parameters: WallpaperParameters())
        #expect(need.strips.map { $0.count } == [6, 4])
        // Net 6 x 3 + 4 x 2.5 = 28 m; waste 10 x 0.1 = 1 m.
        #expect(Support.isClose(need.net, 28))
        #expect(Support.isClose(need.waste, 1))
    }

    // MARK: Errors

    @Test("a wall taller than a roll is a typed error with both lengths")
    func tallWall() {
        // 10 + 0.1 = 10.1 m, but the roll has 10.05 m.
        let expected = FinishCalculationError.wallTallerThanRoll(cutLength: 10.0 + 0.1, rollLength: 10.05)
        #expect(throws: expected) {
            _ = try WallpaperCalculator.need(area: 20, height: 10, parameters: WallpaperParameters())
        }
    }

    @Test("a strip of exactly one roll still fits")
    func stripOfOneRoll() throws {
        // 9.95 + 0.1 = 10.05 m: one strip per roll. 1 m -> 2 strips -> 2 rolls.
        let parameters = WallpaperParameters(reserveRolls: 0)
        let need = try WallpaperCalculator.need(area: 9.95, height: 9.95, parameters: parameters)
        let purchase = try WallpaperCalculator.purchase(for: need, parameters: parameters)
        #expect(purchase.packCount == 2)
    }

    @Test("zero area needs nothing, a zero height with an area is not a wall")
    func zeroSizes() throws {
        let need = try WallpaperCalculator.need(area: 0, height: 2.5, parameters: WallpaperParameters())
        #expect(need.strips.isEmpty)
        #expect(need.total == 0.0)
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try WallpaperCalculator.need(area: 5, height: 0, parameters: WallpaperParameters())
        }
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try WallpaperCalculator.need(area: Double.nan, height: 2.5, parameters: WallpaperParameters())
        }
    }

    @Test("parameters out of range are rejected", arguments: [
        WallpaperParameters(rollWidth: 0),
        WallpaperParameters(rollLength: Double.infinity),
        WallpaperParameters(patternRepeat: -1),
        WallpaperParameters(reserveRolls: -1),
    ])
    func invalidParameters(parameters: WallpaperParameters) {
        #expect(throws: FinishCalculationError.self) {
            _ = try WallpaperCalculator.need(area: 10, height: 2.5, parameters: parameters)
        }
    }

    // MARK: Rolls

    @Test("rolls are counted from strips, not from metres")
    func rollsFromStrips() throws {
        // 10.05 / 2.6 = 3.87 -> 3 strips per roll: 8 or 9 strips take 3 rolls, 10 take 4.
        // Counted in metres, 10 strips (26 m / 10.05 m = 2.6) would look like 3 rolls.
        #expect(try rolls([WallpaperStripGroup(cutLength: 2.6, count: 8)]) == 3)
        #expect(try rolls([WallpaperStripGroup(cutLength: 2.6, count: 9)]) == 3)
        #expect(try rolls([WallpaperStripGroup(cutLength: 2.6, count: 10)]) == 4)
    }

    @Test("short strips are cut from what is left on the rolls")
    func firstFitDecreasing() throws {
        // 4 x 2.6 m: roll 1 holds three (2.25 m left), roll 2 one (7.45 m left).
        // 5 x 1.6 m: one from roll 1, four from roll 2 (6.4 m). Two rolls; counted apart
        // they would take 2 + 1 = 3. The order of the groups does not matter.
        let long = WallpaperStripGroup(cutLength: 2.6, count: 4)
        let short = WallpaperStripGroup(cutLength: 1.6, count: 5)
        #expect(try rolls([long, short]) == 2)
        #expect(try rolls([short, long]) == 2)
        #expect(try rolls([long]) + rolls([short]) == 3)
    }

    @Test("the reserve is added once, and never to nothing")
    func reserve() throws {
        let strips = [WallpaperStripGroup(cutLength: 2.6, count: 4), WallpaperStripGroup(cutLength: 2.6, count: 4)]
        #expect(try rolls(strips, reserve: 1) == 4)
        #expect(try rolls([], reserve: 1) == 0)
    }

    @Test("more different strip lengths than a real job has are an error, not a long wait")
    func tooManyCutLengths() {
        // One more length than the limit, 1 mm apart from 1 m on: all fit on a roll.
        let strips = (0...WallpaperCalculator.maximumCutLengths).map { index in
            WallpaperStripGroup(cutLength: 1 + Double(index) / 1_000, count: 1)
        }
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try WallpaperCalculator.rollCount(for: strips, rollLength: 10.05)
        }
    }

    @Test("a very large job is counted without cutting strip by strip")
    func largeJob() throws {
        // 3 strips per roll: 3 000 000 strips -> 1 000 000 rolls.
        #expect(try rolls([WallpaperStripGroup(cutLength: 2.6, count: 3_000_000)]) == 1_000_000)
    }
}
