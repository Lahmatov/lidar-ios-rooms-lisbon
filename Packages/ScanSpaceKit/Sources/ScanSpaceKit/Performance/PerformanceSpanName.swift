import Foundation

/// The name of a measured operation ("room.open", "thumbnail.render").
///
/// Names are code constants, never user data: the raw value is reduced to ASCII letters,
/// digits, `.`, `_` and `-` and cut to `maximumLength`, so a scan name, a path or a key
/// can never travel into the performance report through a span name (anything that looks
/// like a Claude API key, `sk-ant`, becomes "unnamed").
public struct PerformanceSpanName: RawRepresentable, Hashable, Comparable, Sendable,
    ExpressibleByStringLiteral, CustomStringConvertible {
    public static let maximumLength = 48

    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = Self.sanitized(rawValue)
    }

    public init(stringLiteral value: String) {
        self.init(rawValue: value)
    }

    public var description: String { rawValue }

    public static func < (lhs: PerformanceSpanName, rhs: PerformanceSpanName) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// A name that contains this (case-insensitively) after filtering looks like an API key
    /// and becomes "unnamed": defence in depth, names are code constants.
    private static let keyMarker = "sk-ant"

    private static func sanitized(_ raw: String) -> String {
        var text = ""
        for scalar in raw.unicodeScalars where isAllowed(scalar) {
            text.unicodeScalars.append(scalar)
        }
        guard !text.isEmpty, !text.lowercased().contains(keyMarker) else { return "unnamed" }
        return String(text.prefix(maximumLength))
    }

    private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", ".", "_", "-": true
        default: false
        }
    }
}

/// The spans Phase 7 instruments. Add new ones here so the report stays readable.
extension PerformanceSpanName {
    /// Process start to the first frame of the root view.
    public static let appLaunch: PerformanceSpanName = "app.launch"
    /// Listing a scan directory and decoding its `meta.json` files.
    public static let scanListLoad: PerformanceSpanName = "scans.list"
    /// Deleting a scan folder.
    public static let scanDelete: PerformanceSpanName = "scans.delete"
    /// Reading and merging the catalog.
    public static let catalogLoad: PerformanceSpanName = "catalog.load"
    /// Filtering and sectioning the catalog for a query.
    public static let catalogFilter: PerformanceSpanName = "catalog.filter"
    /// Writing `catalog.json`.
    public static let catalogSave: PerformanceSpanName = "catalog.save"
    /// Room row tapped to floor plan on screen (read, decode, layout editor ready).
    public static let roomOpen: PerformanceSpanName = "room.open"
    /// Reading and decoding `floorplan.json`.
    public static let floorPlanLoad: PerformanceSpanName = "floorplan.load"
    /// `PlanLayout.make` for the 2D plan.
    public static let planLayout: PerformanceSpanName = "plan2d.layout"
    /// Switching to 3D until the scene graph is built.
    public static let scene3DOpen: PerformanceSpanName = "scene3d.open"
    /// One incremental update of the 3D scene graph.
    public static let scene3DUpdate: PerformanceSpanName = "scene3d.update"
    /// Parsing a USDZ / OBJ / glTF model file into a scene.
    public static let modelLoad: PerformanceSpanName = "model.load"
    /// Building SceneKit nodes of one procedural model.
    public static let parametricBuild: PerformanceSpanName = "parametric.build"
    /// Rendering one thumbnail off screen.
    public static let thumbnailRender: PerformanceSpanName = "thumbnail.render"
    /// Decoding and downsampling one thumbnail file.
    public static let thumbnailDecode: PerformanceSpanName = "thumbnail.decode"
    /// Reading the layouts of a room.
    public static let layoutLoad: PerformanceSpanName = "layout.load"
    /// Writing one layout file.
    public static let layoutSave: PerformanceSpanName = "layout.save"
    /// One run of `LayoutValidator`.
    public static let layoutValidation: PerformanceSpanName = "layout.validate"
    /// One Claude API request, sent to response received.
    public static let aiRoundTrip: PerformanceSpanName = "ai.roundtrip"
    /// A whole assistant request including the fix loop.
    public static let aiProposal: PerformanceSpanName = "ai.proposal"
    /// Loading a mesh with ModelIO.
    public static let meshLoad: PerformanceSpanName = "mesh.load"
    /// Preparing and writing an STL / OBJ export.
    public static let meshExport: PerformanceSpanName = "mesh.export"
    /// Mapping and cleaning a captured room into a `FloorPlan`.
    public static let floorPlanProcessing: PerformanceSpanName = "floorplan.process"
    /// Writing the settings.
    public static let settingsSave: PerformanceSpanName = "settings.save"
    /// Phase 8: reading and decoding `finishes.json`.
    public static let finishesLoad: PerformanceSpanName = "finishes.load"
    /// Phase 8: writing `finishes.json`.
    public static let finishesSave: PerformanceSpanName = "finishes.save"
    /// Phase 8: measuring the plan's surfaces and building the bill of quantities.
    public static let estimateBuild: PerformanceSpanName = "estimate.build"
    /// Phase 8: writing the estimate as CSV or PDF.
    public static let estimateExport: PerformanceSpanName = "estimate.export"
    /// Phase 8: applying changed finishes to the 3D scene's materials.
    public static let scene3DFinishes: PerformanceSpanName = "scene3d.finishes"
    /// Phase 9: reading and decoding `plan-edit.json`.
    public static let planEditLoad: PerformanceSpanName = "planedit.load"
    /// Phase 9: writing (or removing) `plan-edit.json`.
    public static let planEditSave: PerformanceSpanName = "planedit.save"
    /// Phase 9: one finished edit of the plan, from the gesture's end or the typed value
    /// to the committed state (engine, undo step, derived rows). Never a drag tick.
    public static let planEditCommit: PerformanceSpanName = "planedit.commit"
    /// Phase 9: a whole drag in the plan editor, from its start to its end; `count` is
    /// the number of ticks, so the report shows the average cost of one tick.
    public static let planEditDrag: PerformanceSpanName = "planedit.drag"
    /// Phase 9: everything that follows a committed edit on the room screen (layout
    /// validation started, surfaces measured again, finishes refreshed).
    public static let planEditPropagate: PerformanceSpanName = "planedit.propagate"
    /// Phase 10: writing a backup archive, from the first file to the finished ZIP;
    /// `count` is the number of files.
    public static let backupExport: PerformanceSpanName = "backup.export"
    /// Phase 10: opening an archive and checking its directory and manifest.
    public static let backupInspect: PerformanceSpanName = "backup.inspect"
    /// Phase 10: extracting and checking an archive in the staging folder; `count` is the
    /// number of files.
    public static let backupPrepare: PerformanceSpanName = "backup.prepare"
    /// Phase 10: moving a prepared import into place.
    public static let backupCommit: PerformanceSpanName = "backup.commit"
    /// Phase 10: the AR try-on from opening the screen to the first tracked camera frame.
    public static let arSessionStart: PerformanceSpanName = "ar.start"
    /// Phase 10: building the entities of the shown furniture; `count` is the number of items.
    public static let arContentBuild: PerformanceSpanName = "ar.content"
    /// Phase 10: from the second mark to the aligned layout on screen.
    public static let arAlignment: PerformanceSpanName = "ar.align"
    /// Phase 10: taking a photo of the AR view.
    public static let arPhoto: PerformanceSpanName = "ar.photo"
}
