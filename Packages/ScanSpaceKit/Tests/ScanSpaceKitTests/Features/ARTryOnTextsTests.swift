import Foundation
import Testing
@testable import ScanSpaceKit

/// The wording of the AR try-on: units, "about", counts and VoiceOver texts.
@Suite("AR try-on texts")
struct ARTryOnTextsTests {
    private static let posix = Locale(identifier: "en_US_POSIX")

    private func solution(plan: Double?, measured: Double?, height: Double = 0) -> PlanAlignmentSolution {
        PlanAlignmentSolution(
            alignment: .identity, planDistance: plan, measuredDistance: measured, heightDifference: height
        )
    }

    @Test("the mismatch is worded as approximate, in the Settings unit, to a centimetre")
    func mismatchLine() {
        let solved = solution(plan: 3.5, measured: 3.4234)
        #expect(ARTryOnTexts.mismatchLine(solved, unit: .cm, locale: Self.posix)
            == "About 342 cm measured, 350 cm in the plan.")
        #expect(ARTryOnTexts.mismatchLine(solved, unit: .mm, locale: Self.posix)
            == "About 3420 mm measured, 3500 mm in the plan.")
        #expect(ARTryOnTexts.mismatchLine(solution(plan: nil, measured: nil), unit: .cm, locale: Self.posix) == nil)
    }

    @Test("a good fit gets no advice, a bad fit and marks at different heights do")
    func advice() {
        #expect(ARTryOnTexts.markAgainAdvice(solution(plan: 3.5, measured: 3.45)) == nil)
        #expect(ARTryOnTexts.markAgainAdvice(solution(plan: 3.5, measured: 3.2)) == ARTryOnTexts.mismatchAdvice)
        #expect(ARTryOnTexts.markAgainAdvice(solution(plan: 3.5, measured: 3.5, height: 0.3))
            == ARTryOnTexts.heightAdvice)
        #expect(ARTryOnTexts.markAgainAdvice(solution(plan: nil, measured: nil, height: 0.3))
            == ARTryOnTexts.heightAdvice)
    }

    @Test("the steps name the corner or the wall")
    func steps() {
        #expect(ARTryOnTexts.stepText(.markFirst, usesWallDirection: false, unit: .cm, locale: Self.posix)
            == "Point the phone at corner 1, where the two walls meet the floor, then tap Mark corner 1.")
        #expect(ARTryOnTexts.stepText(.markSecond, usesWallDirection: false, unit: .cm, locale: Self.posix)
            == "Now point at corner 2, where the two walls meet the floor, then tap Mark corner 2.")
        let wall = ARTryOnTexts.stepText(.markSecond, usesWallDirection: true, unit: .cm, locale: Self.posix)
        #expect(wall.contains("highlighted wall"))
        #expect(wall.contains("50 cm"))
        #expect(ARTryOnTexts.markButton(.markFirst, usesWallDirection: true) == "Mark corner 1")
        #expect(ARTryOnTexts.markButton(.markSecond, usesWallDirection: false) == "Mark corner 2")
        #expect(ARTryOnTexts.markButton(.markSecond, usesWallDirection: true) == "Mark wall")
        #expect(ARTryOnTexts.markButton(.notStarted, usesWallDirection: false) == nil)
    }

    @Test("a size reads width, depth and height in the unit")
    func size() {
        // Local X width, Y height, Z depth.
        let size = SIMD3<Double>(2, 0.8, 0.9)
        #expect(ARTryOnTexts.sizeText(size, unit: .cm, locale: Self.posix) == "200.0 cm × 90.0 cm × 80.0 cm")
        #expect(ARTryOnTexts.spokenSize(size, unit: .mm, locale: Self.posix)
            == "Width 2000 mm, depth 900 mm, height 800 mm")
    }

    @Test("the camera view's value names the selection and the moved items")
    func cameraValue() {
        #expect(ARTryOnTexts.cameraValue(
            mode: .wholeLayout, selectedName: "Sofa", movedCount: 2, itemCount: 5
        ) == "Sofa selected, 2 of 5 items moved")
        #expect(ARTryOnTexts.cameraValue(
            mode: .wholeLayout, selectedName: nil, movedCount: 0, itemCount: 0
        ) == "No furniture shown")
        #expect(ARTryOnTexts.cameraValue(
            mode: .placeItem, selectedName: "Sofa", movedCount: 0, itemCount: 1
        ) == "Sofa selected")
        #expect(ARTryOnTexts.cameraValue(
            mode: .placeItem, selectedName: nil, movedCount: 0, itemCount: 1
        ) == "Nothing selected")
    }

    @Test("the apply question and result count in the singular and the plural")
    func applying() {
        #expect(ARTryOnTexts.applyQuestion(count: 1)
            == "Move 1 item in the layout? You can undo this in the plan.")
        #expect(ARTryOnTexts.applyQuestion(count: 3)
            == "Move 3 items in the layout? You can undo this in the plan.")
        #expect(ARTryOnTexts.applyResult(count: 0) == "Nothing was changed in the layout.")
        #expect(ARTryOnTexts.applyResult(count: 1) == "Moved 1 item in the layout.")
        #expect(ARTryOnTexts.applyResult(count: 2) == "Moved 2 items in the layout.")
    }

    @Test("a corner is counted from 1 and named with its room")
    func corners() {
        #expect(ARTryOnTexts.cornerLabel(index: 2, roomName: "Living room") == "Corner 3 of Living room")
        #expect(ARTryOnTexts.cornerLabel(index: 0, roomName: nil) == "Corner 1")
        #expect(ARTryOnTexts.cornerValue(isFirst: true, isSecond: false) == "Used as corner 1")
        #expect(ARTryOnTexts.cornerValue(isFirst: false, isSecond: true) == "Used as corner 2")
        #expect(ARTryOnTexts.cornerValue(isFirst: false, isSecond: false).isEmpty)
    }

    @Test("placing an item names it")
    func placing() {
        #expect(ARTryOnTexts.placeText(itemName: nil, isPlacing: false) == ARTryOnTexts.chooseItem)
        #expect(ARTryOnTexts.placeText(itemName: "Sofa", isPlacing: true).contains("Sofa"))
        #expect(ARTryOnTexts.placeText(itemName: "Sofa", isPlacing: false).contains("real size"))
    }
}
