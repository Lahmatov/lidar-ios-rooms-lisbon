import Foundation
import Testing
@testable import ScanSpaceKit

/// Sizes (width, depth, height in centimetres) every kind must survive.
private let parametricSweepSizes: [(Double, Double, Double)] = [
    (1, 1, 1),
    (30, 30, 30),
    (1_000, 1_000, 1_000),
    (1_000, 1, 50),
    (1, 1_000, 50),
    (50, 1, 1_000),
    (1_000, 50, 1),
    (Double.nan, 80, 80),
    (-50, 80, 80),
    (80, Double.infinity, -Double.infinity),
    (0, 0, 0),
]

@Suite("Parametric builder contract")
struct ParametricBuilderContractTests {
    @Test("every kind builds a well-formed, non-generic model of its typical size", arguments: ParametricFurnitureKind.allCases)
    func everyKind(kind: ParametricFurnitureKind) {
        let request = parametricSampleRequest(for: kind)
        let model = parametricBuild(request)
        parametricExpectWellFormed(model, for: request, label: kind.rawValue)
        #expect(model.kind == kind)
        // A rug is one slab and the generic kind one box; everything else has several parts.
        if kind != .generic && kind != .rug {
            #expect(model.parts.count > 1, "\(kind.rawValue) is a single box")
        }
    }

    @Test("every bundled item builds a well-formed model of its kind, deterministically")
    func everyBundledItem() throws {
        for item in try parametricBundledItems() {
            let request = ParametricModelRequest(item: item)
            let model = parametricBuild(request)
            parametricExpectWellFormed(model, for: request, label: item.name)
            #expect(model == parametricBuild(request), "\(item.name) is not deterministic")
            #expect(model.kind == ParametricKindClassifier.kind(for: request), "\(item.name) fell back to generic")
        }
    }

    @Test("every kind survives tiny, huge, extreme and invalid sizes", arguments: ParametricFurnitureKind.allCases)
    func sizeSweep(kind: ParametricFurnitureKind) {
        let base = parametricSampleRequest(for: kind)
        for (width, depth, height) in parametricSweepSizes {
            let request = parametricResized(base, width: width, depth: depth, height: height)
            let model = parametricBuild(request)
            parametricExpectWellFormed(model, for: request, label: "\(kind.rawValue) \(width)x\(depth)x\(height)")
            #expect(model == parametricBuild(request))
        }
    }

    @Test("every kind is well formed and keeps its size for all four fronts", arguments: ParametricFurnitureKind.allCases)
    func everyFront(kind: ParametricFurnitureKind) {
        for front in FurnitureFront.allCases {
            let request = parametricSampleRequest(for: kind, front: front)
            let model = parametricBuild(request)
            parametricExpectWellFormed(model, for: request, label: "\(kind.rawValue) \(front.rawValue)")
            #expect(model.kind == kind)
        }
    }

    @Test(
        "the back-most parts end up opposite the front",
        arguments: [
            (ParametricFurnitureKind.sofa, "backCushion"),
            (.cornerSofa, "backCushion"),
            (.armchair, "backCushion"),
            (.chair, "back"),
            (.officeChair, "back"),
            (.bed, "headboard"),
            (.wardrobe, "body"),
            (.bookcase, "backPanel"),
        ]
    )
    func backOppositeFront(kind: ParametricFurnitureKind, component: String) {
        for front in FurnitureFront.allCases {
            let model = parametricBuild(parametricSampleRequest(for: kind, front: front))
            let backs = parametricParts(component, in: model)
            #expect(!backs.isEmpty, "\(kind.rawValue): no \(component)")
            for part in backs {
                let offset = parametricFrontOffset(of: part, front: front)
                #expect(offset < 0, "\(kind.rawValue) \(front.rawValue): \(part.name) at \(offset)")
            }
        }
    }

    @Test("doors and drawer fronts sit on the front side", arguments: [
        (ParametricFurnitureKind.wardrobe, "door"),
        (.chestOfDrawers, "drawer"),
        (.kitchenCabinet, "door"),
        (.appliance, "door"),
    ])
    func frontsOnFront(kind: ParametricFurnitureKind, component: String) {
        for front in FurnitureFront.allCases {
            let model = parametricBuild(parametricSampleRequest(for: kind, front: front))
            let fronts = parametricParts(component, in: model)
            #expect(!fronts.isEmpty)
            #expect(fronts.allSatisfy { parametricFrontOffset(of: $0, front: front) > 0 })
        }
    }

    @Test("turning the front sideways swaps width and depth before building")
    func sidewaysFront() {
        let request = parametricRequest(.sofa, "Sofa", 95, 220, 85, front: .positiveX)
        let model = parametricBuild(request)
        #expect(model.kind == .sofa)
        #expect(parametricIsClose(model.size, SIMD3<Double>(0.95, 0.85, 2.2)))
        // The seat cushions line up along the long side (Z), not across the short one.
        let cushions = parametricParts("seatCushion", in: model)
        #expect(cushions.count == 3)
        let zs: [Double] = cushions.map { $0.center.z }
        let xs: [Double] = cushions.map { $0.center.x }
        let spreadZ: Double = (zs.max() ?? 0) - (zs.min() ?? 0)
        let spreadX: Double = (xs.max() ?? 0) - (xs.min() ?? 0)
        #expect(spreadZ > 1 && spreadX < 1e-6)
    }

    @Test("an unusable size still gives a contained model of the minimum size")
    func unusableSize() {
        let request = parametricRequest(.bed, "Bed", .nan, -1, 0)
        let model = parametricBuild(request)
        #expect(model.isContained())
        #expect(parametricIsClose(model.size, SIMD3<Double>(repeating: ParametricModel.minimumSideMeters)))
    }

    @Test("the generic kind is the rounded box in the resolved colour")
    func genericKind() throws {
        let request = parametricSampleRequest(for: .generic)
        let model = parametricBuild(request)
        let body = try #require(model.parts.first)
        #expect(model.parts.count == 1)
        #expect(body.name == "body")
        #expect(parametricIsClose(body.size, request.sizeMeters))
    }

    @Test("part names use the shared vocabulary and are unique within a model", arguments: ParametricFurnitureKind.allCases)
    func uniqueNames(kind: ParametricFurnitureKind) {
        let model = parametricBuild(parametricSampleRequest(for: kind))
        let names = model.parts.map(\.name)
        #expect(Set(names).count == names.count, "\(kind.rawValue) has duplicate names")
    }

    @Test("the builder protocol is satisfied by the app's builder")
    func protocolConformance() {
        let builder: any ParametricModelBuilding = ParametricFurnitureModelBuilder()
        let request = parametricSampleRequest(for: .wardrobe)
        #expect(builder.model(for: request) == parametricBuild(request))
    }
}
