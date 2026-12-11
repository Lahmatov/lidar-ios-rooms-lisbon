import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Parametric part kit")
struct ParametricPartKitTests {
    private func parametricKitContext(_ width: Double, _ height: Double, _ depth: Double) -> ParametricBuildContext {
        ParametricBuildContext(size: SIMD3<Double>(width, height, depth), name: "Test")
    }

    @Test("clampedLength is the smaller of the ideal and the share, and always positive")
    func clampedLength() {
        #expect(ParametricPartKit.clampedLength(0.1, maxShare: 0.5, of: 1) == 0.1)
        #expect(ParametricPartKit.clampedLength(0.1, maxShare: 0.5, of: 0.1) == 0.05)
        #expect(ParametricPartKit.clampedLength(0.1, maxShare: 0.5, of: 0.01) > 0)
        #expect(ParametricPartKit.clampedLength(0.1, maxShare: 0, of: 1) > 0)
        #expect(ParametricPartKit.clampedLength(.nan, maxShare: 0.5, of: 1) > 0)
        #expect(ParametricPartKit.clampedLength(0.1, maxShare: 0.5, of: .infinity) == 0.1)
    }

    @Test("count rounds the ratio and clamps it without trapping on huge or odd input")
    func count() {
        #expect(ParametricPartKit.count(for: 1.5, per: 0.5, in: 1...8) == 3)
        #expect(ParametricPartKit.count(for: 0.01, per: 0.5, in: 1...8) == 1)
        #expect(ParametricPartKit.count(for: 1e300, per: 0.5, in: 1...8) == 8)
        #expect(ParametricPartKit.count(for: .infinity, per: 0.5, in: 1...8) == 8)
        #expect(ParametricPartKit.count(for: .nan, per: 0.5, in: 1...8) == 1)
        #expect(ParametricPartKit.count(for: 1, per: 0, in: 1...8) == 8)
        #expect(ParametricPartKit.count(for: 0.79, per: 0.2, in: 1...8, rounding: .down) == 3)
    }

    @Test("evenSlots splits a length into equal slots with gaps", arguments: [1, 2, 3, 7])
    func evenSlots(count: Int) {
        let slots = ParametricPartKit.evenSlots(count: count, along: 2, gap: 0.1)
        #expect(slots.count == count)
        let first = slots.first?.lower ?? -1
        let last = slots.last?.upper ?? -1
        #expect(parametricIsClose(first, 0))
        #expect(parametricIsClose(last, 2))
        #expect(slots.allSatisfy { $0.length > 0 })
        #expect(slots.allSatisfy { parametricIsClose($0.length, slots[0].length) })
        for (left, right) in zip(slots, slots.dropFirst()) {
            #expect(parametricIsClose(right.lower - left.upper, 0.1))
        }
    }

    @Test("evenSlots shrinks the gap when the slots would vanish and never returns an empty slot")
    func evenSlotsShrinkGap() {
        let slots = ParametricPartKit.evenSlots(count: 10, along: 0.01, gap: 0.1)
        #expect(slots.count == 10)
        #expect(slots.allSatisfy { $0.length > 0 })
        #expect(ParametricPartKit.evenSlots(count: 0, along: 1, gap: 0).count == 1)
    }

    @Test("a span keeps its ends ordered")
    func span() {
        let span = ParametricSpan(from: 2, to: 1)
        #expect(span.lower == 1 && span.upper == 2)
        #expect(span.length == 1 && span.center == 1.5)
        #expect(ParametricSpan(center: 0, length: 2).lower == -1)
        #expect(ParametricSpan(start: 1, length: 0.5).upper == 1.5)
        #expect(ParametricSpan(from: 0, to: 1).inset(by: 0.1).lower == 0.1)
        #expect(ParametricSpan(from: 0, to: 1).inset(by: 5).length > 0)
    }

    @Test("parts made from spans or centres are clamped into the item's box")
    func clampedParts() {
        let context = parametricKitContext(1, 1, 1)
        let outside = context.part(
            .leg, .box, .wood,
            x: ParametricSpan(from: 0.4, to: 0.7), y: ParametricSpan(from: -0.2, to: 0.1),
            z: ParametricSpan(from: -3, to: 3), number: 1
        )
        #expect(outside.name == "leg.1")
        #expect(ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 1), parts: [outside]).isContained())
        #expect(parametricIsClose(outside.size, SIMD3<Double>(0.3, 0.3, 1)))

        let centred = context.part(.top, .box, .wood, center: SIMD3<Double>(5, 5, 5), size: SIMD3<Double>(0.2, 0.2, 0.2))
        #expect(centred.name == "top")
        #expect(parametricIsClose(centred.center, SIMD3<Double>(0.4, 0.9, 0.4)))
    }

    @Test("a tilted part that does not fit loses its tilt; one that fits keeps it")
    func tiltedParts() {
        let context = parametricKitContext(1, 1, 0.2)
        let fits = context.part(
            .back, .box, .fabric, center: SIMD3<Double>(0, 0.5, 0), size: SIMD3<Double>(0.5, 0.5, 0.05), pitch: -0.1
        )
        #expect(fits.pitchRadians == -0.1)
        let tooBig = context.part(
            .back, .box, .fabric, center: SIMD3<Double>(0, 0.5, 0), size: SIMD3<Double>(0.5, 1, 0.2), pitch: -0.3
        )
        #expect(tooBig.pitchRadians == 0)
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 0.2), parts: [fits, tooBig])
        #expect(model.isContained())
    }

    @Test("non-finite or non-positive part sizes become small positive sides")
    func sanitizedParts() {
        let context = parametricKitContext(1, 1, 1)
        let part = context.part(.body, .box, .panel, center: .zero, size: SIMD3<Double>(.nan, -1, 0))
        #expect(part.isUsable)
        #expect(ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 1), parts: [part]).isContained())
    }

    @Test("the context sees its name's words")
    func mentions() {
        let context = ParametricBuildContext(size: SIMD3<Double>(1, 1, 1), name: "Washing machine")
        #expect(context.mentions(["washing machine"]))
        #expect(!context.mentions(["fridge"]))
    }
}
