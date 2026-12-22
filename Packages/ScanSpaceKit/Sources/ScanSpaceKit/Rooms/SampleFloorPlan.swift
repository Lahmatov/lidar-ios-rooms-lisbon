import Foundation

/// The hand-written sample apartment shipped with the package (a two-room flat with
/// doors, windows and some furniture). It lets every screen after capture run in the
/// Simulator and gives tests and previews a realistic `FloorPlan`.
public enum SampleFloorPlan {
    /// Default name of a room scan created from the sample.
    public static let scanName = "Sample apartment"

    /// Decodes the bundled sample.
    /// - Throws: `FloorPlanError.sampleUnavailable` when the resource is missing,
    ///   or the `FloorPlanCodec.decode` errors when it is damaged.
    public static func apartment() throws -> FloorPlan {
        guard let url = Bundle.module.url(forResource: "SampleApartment", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else {
            throw FloorPlanError.sampleUnavailable
        }
        return try FloorPlanCodec.decode(data)
    }
}
