import Foundation
import Testing
@testable import ScanSpaceKit

// Phase 7.1: low-detail procedural models (`ParametricLowDetailModel`).

private func polishLowDetailPart(
    _ name: String,
    _ primitive: ParametricPrimitive,
    center: SIMD3<Double>,
    size: SIMD3<Double>,
    role: ParametricMaterialRole = .wood
) -> ParametricPart {
    ParametricPart(name: name, primitive: primitive, role: role, center: center, size: size)
}

/// Extents (max - min) of the usable parts' box; zero for a model without usable parts.
private func polishLowDetailExtents(_ model: ParametricModel) -> SIMD3<Double> {
    guard let bounds = model.bounds else { return SIMD3<Double>(0, 0, 0) }
    return bounds.max - bounds.min
}

/// The extents of the box around the parts that stand on the model's floor.
private func polishFloorContact(_ model: ParametricModel) -> SIMD3<Double>? {
    guard let bounds = model.bounds else { return nil }
    let floor: Double = bounds.min.y + ParametricLowDetailModel.floorToleranceMeters
    let standing = model.parts.filter { part in
        part.isUsable && part.center.y - part.axisAlignedHalfExtents.y <= floor
    }
    let contact = ParametricModel(kind: model.kind, size: model.size, parts: standing)
    return polishLowDetailExtents(contact)
}

private func polishLowDetailIsRound(_ primitive: ParametricPrimitive) -> Bool {
    switch primitive {
    case .cylinder, .cone, .ellipsoid: true
    case .box, .roundedBox: false
    }
}

private func polishLowDetailHasChamfer(_ primitive: ParametricPrimitive) -> Bool {
    if case .roundedBox = primitive { return true }
    return false
}

@Suite("Parametric low-detail model")
struct PolishLowDetailModelTests {
    @Test("every kind keeps a recognisable, bounded model", arguments: ParametricFurnitureKind.allCases)
    func everyKindStaysRecognisable(kind: ParametricFurnitureKind) {
        let full = parametricBuild(parametricSampleRequest(for: kind))
        let low = ParametricLowDetailModel.simplified(full)
        let label = kind.rawValue

        #expect(!low.parts.isEmpty, "\(label): empty")
        #expect(low.parts.count <= Scene3DRenderSettings.lowDetailMaximumPartCount, "\(label): \(low.parts.count) parts")
        #expect(low.parts.count <= full.parts.count, "\(label): gained parts")
        #expect(low.kind == full.kind)
        #expect(low.size == full.size)
        #expect(low.palette == full.palette)

        let fullExtents = polishLowDetailExtents(full)
        let lowExtents = polishLowDetailExtents(low)
        for axis in 0..<3 {
            let fullExtent: Double = fullExtents[axis]
            let lowExtent: Double = lowExtents[axis]
            let allowed: Double = fullExtent * 0.1
            let difference: Double = abs(fullExtent - lowExtent)
            #expect(difference <= allowed, "\(label): axis \(axis) \(lowExtent) vs \(fullExtent)")
        }
    }

    @Test("something still stands on the floor", arguments: ParametricFurnitureKind.allCases)
    func somethingReachesTheFloor(kind: ParametricFurnitureKind) {
        let full = parametricBuild(parametricSampleRequest(for: kind))
        let low = ParametricLowDetailModel.simplified(full)
        guard let fullBounds = full.bounds, let lowBounds = low.bounds else {
            Issue.record("\(kind.rawValue): no usable parts")
            return
        }
        let fullFloor: Double = fullBounds.min.y
        let lowFloor: Double = lowBounds.min.y
        let difference: Double = abs(lowFloor - fullFloor)
        let allowed: Double = ParametricLowDetailModel.floorToleranceMeters + 1e-9
        #expect(difference <= allowed, "\(kind.rawValue): lowest part at \(lowFloor), full model at \(fullFloor)")
    }

    @Test("the model stands on the floor as wide and as deep as the full one", arguments: ParametricFurnitureKind.allCases)
    func footprintOnTheFloorStays(kind: ParametricFurnitureKind) throws {
        let full = parametricBuild(parametricSampleRequest(for: kind))
        let low = ParametricLowDetailModel.simplified(full)
        let fullContact = try #require(polishFloorContact(full))
        let lowContact = try #require(polishFloorContact(low))
        for axis in [0, 2] {
            let allowed: Double = fullContact[axis] * 0.05
            let missing: Double = fullContact[axis] - lowContact[axis]
            #expect(missing <= allowed, "\(kind.rawValue): axis \(axis) stands on \(lowContact[axis]) m")
        }
    }

    @Test(
        "furniture on small legs keeps a leg in every corner",
        arguments: [ParametricFurnitureKind.sofa, .cornerSofa, .armchair, .chair, .sideboard, .diningTable]
    )
    func smallLegsStay(kind: ParametricFurnitureKind) {
        let full = parametricBuild(parametricSampleRequest(for: kind))
        let low = ParametricLowDetailModel.simplified(full)
        let legs = parametricParts("leg", in: low).count
        #expect(legs >= 4, "\(kind.rawValue) keeps \(legs) legs")
    }

    @Test("round parts stay round, rounded boxes lose their chamfer", arguments: ParametricFurnitureKind.allCases)
    func primitivesPerKind(kind: ParametricFurnitureKind) {
        let full = parametricBuild(parametricSampleRequest(for: kind))
        let low = ParametricLowDetailModel.simplified(full)
        let originals = Dictionary(full.parts.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for part in low.parts {
            #expect(!polishLowDetailHasChamfer(part.primitive), "\(kind.rawValue): \(part.name) keeps a chamfer")
            guard let original = originals[part.name] else {
                Issue.record("\(kind.rawValue): unknown part \(part.name)")
                continue
            }
            if polishLowDetailIsRound(original.primitive) {
                #expect(part.primitive == original.primitive, "\(kind.rawValue): \(part.name) lost its shape")
            }
            #expect(part.role == original.role)
            #expect(part.center == original.center)
            #expect(part.size == original.size)
        }
    }

    @Test("simplifying twice changes nothing more", arguments: ParametricFurnitureKind.allCases)
    func idempotent(kind: ParametricFurnitureKind) {
        let full = parametricBuild(parametricSampleRequest(for: kind))
        let once = ParametricLowDetailModel.simplified(full)
        let twice = ParametricLowDetailModel.simplified(once)
        #expect(once == twice, "\(kind.rawValue) is not idempotent")
    }

    @Test("the result is deterministic", arguments: ParametricFurnitureKind.allCases)
    func deterministic(kind: ParametricFurnitureKind) {
        let request = parametricSampleRequest(for: kind)
        let first = ParametricLowDetailModel.simplified(parametricBuild(request))
        let second = ParametricLowDetailModel.simplified(parametricBuild(request))
        #expect(first == second)
    }

    @Test("parts keep their original drawing order")
    func originalOrderPreserved() {
        let full = parametricBuild(parametricSampleRequest(for: .chestOfDrawers))
        let low = ParametricLowDetailModel.simplified(full)
        let fullNames = full.parts.map(\.name)
        let positions = low.parts.compactMap { part in fullNames.firstIndex(of: part.name) }
        let sortedPositions = positions.sorted()
        let lowCount = low.parts.count
        #expect(positions.count == lowCount)
        #expect(positions == sortedPositions)
    }

    @Test("a model already under the limits only loses its chamfers")
    func smallModelOnlyLosesChamfers() {
        let size = SIMD3<Double>(1, 1, 1)
        let parts = [
            polishLowDetailPart("body", .roundedBox(cornerRadius: 0.05), center: SIMD3<Double>(0, 0.5, 0), size: size),
            polishLowDetailPart("pole", .cylinder, center: SIMD3<Double>(0, 0.5, 0), size: SIMD3<Double>(0.2, 1, 0.2)),
            polishLowDetailPart("shade", .cone(topScale: 0.6), center: SIMD3<Double>(0, 0.8, 0), size: SIMD3<Double>(0.5, 0.3, 0.5)),
            polishLowDetailPart("ball", .ellipsoid, center: SIMD3<Double>(0, 0.2, 0), size: SIMD3<Double>(0.3, 0.3, 0.3)),
        ]
        let model = ParametricModel(kind: .generic, size: size, parts: parts)
        let low = ParametricLowDetailModel.simplified(model)
        let lowNames = low.parts.map { $0.name }
        let names = parts.map { $0.name }
        let lowPrimitives = low.parts.map { $0.primitive }
        let expectedPrimitives: [ParametricPrimitive] = [.box, .cylinder, .cone(topScale: 0.6), .ellipsoid]
        let lowCenters = low.parts.map { $0.center }
        let centers = parts.map { $0.center }
        let lowSizes = low.parts.map { $0.size }
        let sizes = parts.map { $0.size }
        #expect(lowNames == names)
        #expect(lowPrimitives == expectedPrimitives)
        #expect(lowCenters == centers)
        #expect(lowSizes == sizes)
    }

    @Test("small parts are dropped, but a part that holds up the silhouette stays")
    func smallPartsDropped() {
        let size = SIMD3<Double>(1, 1, 1)
        let parts = [
            polishLowDetailPart("body", .box, center: SIMD3<Double>(0, 0.55, 0), size: SIMD3<Double>(1, 0.9, 1)),
            // Inside the body's box: a knob (0.0008 % of the model) goes.
            polishLowDetailPart("knob", .ellipsoid, center: SIMD3<Double>(0, 0.6, 0.45), size: SIMD3<Double>(0.02, 0.02, 0.02)),
            // The only part reaching the floor: kept although it is small.
            polishLowDetailPart("leg", .cylinder, center: SIMD3<Double>(0, 0.05, 0), size: SIMD3<Double>(0.02, 0.1, 0.02)),
        ]
        let model = ParametricModel(kind: .generic, size: size, parts: parts)
        let low = ParametricLowDetailModel.simplified(model)
        let names = low.parts.map { $0.name }
        #expect(names == ["body", "leg"])
    }

    @Test("more parts than the cap keeps the largest ones in their original order")
    func capKeepsLargest() {
        let size = SIMD3<Double>(2, 1, 1)
        // A base slab spanning the whole box, then twenty blocks on top of it; block n is
        // n centimetres wide, so the widest ones are the largest.
        var parts = [polishLowDetailPart("base", .box, center: SIMD3<Double>(0, 0.25, 0), size: SIMD3<Double>(2, 0.5, 1))]
        for number in 1...20 {
            let width: Double = Double(number) * 0.01
            let x: Double = Double(number) * 0.08 - 0.84
            parts.append(polishLowDetailPart(
                "block.\(number)", .box, center: SIMD3<Double>(x, 0.75, 0), size: SIMD3<Double>(width, 0.5, 0.5)
            ))
        }
        let model = ParametricModel(kind: .generic, size: size, parts: parts)
        let low = ParametricLowDetailModel.simplified(model, maximumPartCount: 5, minimumVolumeFraction: 0)
        let names = low.parts.map { $0.name }
        let expected = ["base", "block.17", "block.18", "block.19", "block.20"]
        #expect(names == expected)
    }

    @Test("a model of tiny parts keeps at least its largest part")
    func tinyPartsKeepLargest() {
        let size = SIMD3<Double>(2, 2, 2)
        let parts = [
            polishLowDetailPart("tiny", .box, center: SIMD3<Double>(0, 0.005, 0), size: SIMD3<Double>(0.01, 0.01, 0.01)),
            polishLowDetailPart("small", .box, center: SIMD3<Double>(0.5, 0.01, 0), size: SIMD3<Double>(0.02, 0.02, 0.02)),
        ]
        let model = ParametricModel(kind: .generic, size: size, parts: parts)
        let low = ParametricLowDetailModel.simplified(model)
        let names = low.parts.map { $0.name }
        let again = ParametricLowDetailModel.simplified(low)
        #expect(names == ["tiny", "small"])
        #expect(again == low)
    }

    @Test("unusable parts are dropped; a model without usable parts has nothing to draw")
    func unusableParts() {
        let size = SIMD3<Double>(1, 1, 1)
        let broken = polishLowDetailPart("leg", .cylinder, center: SIMD3<Double>(0, Double.nan, 0), size: size)
        let good = polishLowDetailPart("body", .box, center: SIMD3<Double>(0, 0.5, 0), size: size)
        let mixed = ParametricLowDetailModel.simplified(ParametricModel(kind: .generic, size: size, parts: [broken, good]))
        let mixedNames = mixed.parts.map { $0.name }
        #expect(mixedNames == ["body"])
        let onlyBroken = ParametricLowDetailModel.simplified(ParametricModel(kind: .generic, size: size, parts: [broken]))
        #expect(onlyBroken.parts.isEmpty)
    }

    @Test("odd limits never trap and never empty a model")
    func oddLimits() {
        let model = parametricBuild(parametricSampleRequest(for: .sofa))
        let zeroCap = ParametricLowDetailModel.simplified(model, maximumPartCount: 0)
        #expect(zeroCap.parts.count == 1)
        let nanFraction = ParametricLowDetailModel.simplified(model, minimumVolumeFraction: Double.nan)
        #expect(!nanFraction.parts.isEmpty)
        let hugeFraction = ParametricLowDetailModel.simplified(model, minimumVolumeFraction: 10)
        #expect(!hugeFraction.parts.isEmpty)
    }

    @Test("every bundled item simplifies to a bounded, non-empty model")
    func bundledItems() throws {
        for item in try parametricBundledItems() {
            let full = parametricBuild(ParametricModelRequest(item: item))
            let low = ParametricLowDetailModel.simplified(full)
            #expect(!low.parts.isEmpty, "\(item.name): empty")
            #expect(low.parts.count <= Scene3DRenderSettings.lowDetailMaximumPartCount, "\(item.name)")
            let again = ParametricLowDetailModel.simplified(low)
            #expect(again == low, "\(item.name) is not idempotent")
        }
    }
}
