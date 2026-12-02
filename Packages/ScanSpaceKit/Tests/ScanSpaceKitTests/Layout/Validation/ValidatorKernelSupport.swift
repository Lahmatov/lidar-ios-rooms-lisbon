import Foundation
@testable import ScanSpaceKit

/// Shapes and comparisons for the validator kernel and foundation tests.
enum ValidatorKernelSupport {
    static let tolerance: Double = 1e-9

    static func isClose(_ a: Double, _ b: Double, tolerance: Double = ValidatorKernelSupport.tolerance) -> Bool {
        abs(a - b) <= tolerance
    }

    static func isClose(
        _ a: PlanPoint,
        _ b: PlanPoint,
        tolerance: Double = ValidatorKernelSupport.tolerance
    ) -> Bool {
        isClose(a.x, b.x, tolerance: tolerance) && isClose(a.z, b.z, tolerance: tolerance)
    }

    static func isClose(
        _ a: [PlanPoint],
        _ b: [PlanPoint],
        tolerance: Double = ValidatorKernelSupport.tolerance
    ) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { isClose($0, $1, tolerance: tolerance) }
    }

    static func point(_ x: Double, _ z: Double) -> PlanPoint {
        PlanPoint(x: x, z: z)
    }

    /// Corners in `LayoutMath.footprint` order.
    static func rectangle(
        centerX: Double,
        centerZ: Double,
        width: Double,
        depth: Double,
        rotationDegrees: Double = 0
    ) -> [PlanPoint] {
        LayoutMath.footprint(
            center: PlanPoint(x: centerX, z: centerZ),
            widthMeters: width,
            depthMeters: depth,
            rotationDegrees: rotationDegrees
        )
    }

    /// Axis-aligned box from its min and max corner, in footprint order.
    static func box(minX: Double, minZ: Double, maxX: Double, maxZ: Double) -> [PlanPoint] {
        [point(minX, minZ), point(maxX, minZ), point(maxX, maxZ), point(minX, maxZ)]
    }

    /// An L-shaped room: 4 × 2 along the top, 2 × 4 down the left (reflex corner at (2, 2)).
    static let lShape: [PlanPoint] = [
        PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2),
        PlanPoint(x: 2, z: 2), PlanPoint(x: 2, z: 4), PlanPoint(x: 0, z: 4),
    ]

    static func item(
        category: FurnitureCategory,
        widthCm: Double,
        depthCm: Double,
        heightCm: Double = 80,
        front: FurnitureFront = .positiveZ,
        name: String = "Test item"
    ) -> FurnitureItem {
        FurnitureItem(
            name: name,
            category: category,
            widthCm: widthCm,
            depthCm: depthCm,
            heightCm: heightCm,
            front: front,
            source: .generic
        )
    }

    static func violation(
        _ kind: LayoutViolationKind,
        placements: [UUID] = [],
        featureID: UUID? = nil,
        proposalIndex: Int? = nil,
        message: String = "message"
    ) -> LayoutViolation {
        LayoutViolation(
            kind: kind,
            placementIDs: placements,
            featureID: featureID,
            proposalIndex: proposalIndex,
            message: message,
            userDescription: "description"
        )
    }

    /// Fixed UUIDs so ids and orderings are reproducible.
    static func uuid(_ index: Int) -> UUID {
        let suffix = String(format: "%012d", index)
        return UUID(uuidString: "00000000-0000-0000-0000-\(suffix)") ?? UUID()
    }
}
