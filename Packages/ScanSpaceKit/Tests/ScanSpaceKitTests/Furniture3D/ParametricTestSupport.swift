import Foundation
import Testing
@testable import ScanSpaceKit

// Shared helpers of the procedural furniture tests (`Parametric*Tests.swift`).

/// A request with the usual defaults (neutral colour, front on +Z).
func parametricRequest(
    _ category: FurnitureCategory,
    _ name: String,
    _ width: Double,
    _ depth: Double,
    _ height: Double,
    color: FurnitureColor = .neutral,
    front: FurnitureFront = .positiveZ
) -> ParametricModelRequest {
    ParametricModelRequest(
        category: category, name: name, widthCm: width, depthCm: depth, heightCm: height, color: color, front: front
    )
}

/// A typical request that the classifier maps to `kind` (checked by the classifier tests).
/// For a front on ±X the item's width and depth are swapped, so it is the same piece of
/// furniture turned sideways (its front side keeps the same length).
func parametricSampleRequest(
    for kind: ParametricFurnitureKind,
    front: FurnitureFront = .positiveZ
) -> ParametricModelRequest {
    let sample = parametricSample(for: kind)
    let sideways = front.quarterTurnsFromPositiveZ % 2 == 1
    let width = sideways ? sample.depth : sample.width
    let depth = sideways ? sample.width : sample.depth
    return parametricRequest(sample.category, sample.name, width, depth, sample.height, front: front)
}

/// The same request with another size (centimetres).
func parametricResized(
    _ request: ParametricModelRequest,
    width: Double,
    depth: Double,
    height: Double
) -> ParametricModelRequest {
    var copy = request
    copy.widthCm = width
    copy.depthCm = depth
    copy.heightCm = height
    return copy
}

private struct ParametricSample {
    var category: FurnitureCategory
    var name: String
    var width: Double
    var depth: Double
    var height: Double
}

private func parametricSample(for kind: ParametricFurnitureKind) -> ParametricSample {
    switch kind {
    case .sofa: ParametricSample(category: .sofa, name: "Sofa", width: 220, depth: 95, height: 85)
    case .cornerSofa: ParametricSample(category: .sofa, name: "Corner sofa", width: 250, depth: 160, height: 85)
    case .armchair: ParametricSample(category: .armchair, name: "Armchair", width: 85, depth: 85, height: 90)
    case .chair: ParametricSample(category: .chair, name: "Dining chair", width: 45, depth: 50, height: 90)
    case .officeChair: ParametricSample(category: .chair, name: "Office chair", width: 62, depth: 62, height: 120)
    case .bed: ParametricSample(category: .bed, name: "Double bed", width: 166, depth: 210, height: 100)
    case .crib: ParametricSample(category: .crib, name: "Crib", width: 66, depth: 126, height: 90)
    case .wardrobe: ParametricSample(category: .wardrobe, name: "Wardrobe", width: 150, depth: 60, height: 200)
    case .chestOfDrawers:
        ParametricSample(category: .storage, name: "Chest of drawers", width: 80, depth: 48, height: 100)
    case .bookcase: ParametricSample(category: .bookshelf, name: "Bookcase", width: 80, depth: 30, height: 200)
    case .cubeShelf: ParametricSample(category: .bookshelf, name: "Cube shelf", width: 77, depth: 39, height: 147)
    case .sideboard: ParametricSample(category: .storage, name: "Sideboard", width: 160, depth: 45, height: 80)
    case .tvBench: ParametricSample(category: .tvUnit, name: "TV bench", width: 180, depth: 42, height: 50)
    case .television: ParametricSample(category: .television, name: "Television", width: 145, depth: 25, height: 90)
    case .diningTable: ParametricSample(category: .table, name: "Dining table", width: 160, depth: 90, height: 75)
    case .desk: ParametricSample(category: .desk, name: "Desk", width: 120, depth: 60, height: 75)
    case .coffeeTable: ParametricSample(category: .table, name: "Coffee table", width: 90, depth: 55, height: 45)
    case .sideTable: ParametricSample(category: .table, name: "Side table", width: 50, depth: 50, height: 55)
    case .nightstand: ParametricSample(category: .storage, name: "Nightstand", width: 45, depth: 40, height: 55)
    case .lamp: ParametricSample(category: .lighting, name: "Floor lamp", width: 40, depth: 40, height: 160)
    case .rug: ParametricSample(category: .other, name: "Rug", width: 200, depth: 140, height: 1)
    case .plant: ParametricSample(category: .other, name: "Plant", width: 50, depth: 50, height: 120)
    case .kitchenCabinet:
        ParametricSample(category: .storage, name: "Kitchen cabinet", width: 60, depth: 60, height: 90)
    case .appliance: ParametricSample(category: .appliance, name: "Fridge", width: 60, depth: 65, height: 180)
    case .bathroomFixture:
        ParametricSample(category: .bathroom, name: "Washbasin", width: 60, depth: 45, height: 85)
    case .generic: ParametricSample(category: .other, name: "Box", width: 50, depth: 50, height: 50)
    }
}

/// The generic starter set plus the bundled IKEA starter set.
func parametricBundledItems() throws -> [FurnitureItem] {
    GenericFurnitureCatalog.items + (try IKEAStarterCatalog.load())
}

/// The model the app builds for `request`.
func parametricBuild(_ request: ParametricModelRequest) -> ParametricModel {
    ParametricFurnitureModelBuilder().model(for: request)
}

/// Parts whose name is `component` or `component.<n>`.
func parametricParts(_ component: String, in model: ParametricModel) -> [ParametricPart] {
    model.parts.filter { $0.name == component || $0.name.hasPrefix(component + ".") }
}

/// Parts whose name is `component` or `component.<n>`, in a list of parts.
func parametricParts(_ component: String, in parts: [ParametricPart]) -> [ParametricPart] {
    parts.filter { $0.name == component || $0.name.hasPrefix(component + ".") }
}

func parametricIsClose(_ lhs: SIMD3<Double>, _ rhs: SIMD3<Double>, tolerance: Double = 1e-9) -> Bool {
    let delta = lhs - rhs
    return (delta * delta).sum().squareRoot() <= tolerance
}

func parametricIsClose(_ lhs: Double, _ rhs: Double, tolerance: Double = 1e-9) -> Bool {
    abs(lhs - rhs) <= tolerance
}

/// Unit vector (x, z) out of the item's front side.
func parametricFrontVector(_ front: FurnitureFront) -> SIMD2<Double> {
    SIMD2<Double>(front.localX, front.localZ)
}

/// Signed distance of `part`'s centre along the item's front direction.
func parametricFrontOffset(of part: ParametricPart, front: FurnitureFront) -> Double {
    let vector = parametricFrontVector(front)
    return part.center.x * vector.x + part.center.z * vector.y
}

/// Every part name is `<component>` or `<component>.<n>` with a known component and n ≥ 1.
func parametricNameIsInVocabulary(_ name: String) -> Bool {
    let pieces = name.split(separator: ".", omittingEmptySubsequences: false)
    guard let first = pieces.first, ParametricComponent(rawValue: String(first)) != nil else { return false }
    switch pieces.count {
    case 1:
        return true
    case 2:
        guard let number = Int(pieces[1]) else { return false }
        return number >= 1
    default:
        return false
    }
}

/// The checks every built model must pass, recorded as expectations with `label`.
func parametricExpectWellFormed(
    _ model: ParametricModel,
    for request: ParametricModelRequest,
    label: String,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(model.isContained(), "\(label): not contained", sourceLocation: sourceLocation)
    #expect(!model.parts.isEmpty, "\(label): no parts", sourceLocation: sourceLocation)
    #expect(model.parts.allSatisfy { $0.isUsable }, "\(label): unusable part", sourceLocation: sourceLocation)
    #expect(
        parametricIsClose(model.size, request.sizeMeters, tolerance: 1e-9),
        "\(label): size \(model.size) != \(request.sizeMeters)",
        sourceLocation: sourceLocation
    )
    #expect(
        model.parts.count <= ParametricFurnitureModelBuilder.maximumPartCount,
        "\(label): \(model.parts.count) parts",
        sourceLocation: sourceLocation
    )
    let badNames = model.parts.map(\.name).filter { !parametricNameIsInVocabulary($0) }
    #expect(badNames.isEmpty, "\(label): names outside the vocabulary \(badNames)", sourceLocation: sourceLocation)
}
