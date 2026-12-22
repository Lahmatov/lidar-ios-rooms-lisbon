import Foundation

/// Draw-ready 2D geometry of a `FloorPlan`, in **view points** (x right, y down), so a
/// SwiftUI `Canvas` only has to stroke and fill what it gets.
///
/// `make(plan:size:unit:…)` fits the plan into the view (uniform scale, centred, z of the
/// plan pointing down the screen, no flip) and turns every element into polygons, lines,
/// arcs and labels. Labels that would be unreadable (their element is too short on
/// screen) are left out rather than shrunk.
///
/// Split over three files: this one (types, fit, rooms, walls, objects),
/// `PlanLayout+Doors.swift` (doors, windows, openings) and `PlanLayout+Labels.swift`
/// (dimension labels, room label anchors, accessibility text).
public struct PlanLayout: Equatable, Sendable {
    // MARK: Constants

    /// Default margin around the plan in points; leaves room for the outer dimension labels.
    public static let defaultPadding: Double = 32
    /// Elements shorter than this on screen (points) get no dimension label.
    public static let defaultMinimumLabelLength: Double = 48
    /// A room narrower or shallower than this on screen (points) gets no name/area label.
    public static let minimumRoomLabelExtent: Double = 56
    /// Default gap in points between the face of a wall and a dimension label's anchor.
    public static let dimensionLabelGap: Double = 12

    // MARK: Content

    /// The plan-to-view mapping; `nil` for an empty layout.
    public var transform: ViewTransform?
    public var rooms: [RoomShape]
    public var walls: [WallShape]
    public var doors: [DoorShape]
    public var windows: [FeatureShape]
    public var openings: [FeatureShape]
    /// Empty when the layout was made with `showsObjects == false`.
    public var objects: [ObjectShape]
    public var dimensionLabels: [DimensionLabel]
    /// One sentence for VoiceOver, e.g. "Floor plan with 1 room: Studio 12.0 m². 1 door, …".
    public var accessibilitySummary: String
    /// One line per room, wall, door, window, opening and shown object.
    public var accessibilityItems: [String]

    public init(
        transform: ViewTransform? = nil,
        rooms: [RoomShape] = [],
        walls: [WallShape] = [],
        doors: [DoorShape] = [],
        windows: [FeatureShape] = [],
        openings: [FeatureShape] = [],
        objects: [ObjectShape] = [],
        dimensionLabels: [DimensionLabel] = [],
        accessibilitySummary: String = "",
        accessibilityItems: [String] = []
    ) {
        self.transform = transform
        self.rooms = rooms
        self.walls = walls
        self.doors = doors
        self.windows = windows
        self.openings = openings
        self.objects = objects
        self.dimensionLabels = dimensionLabels
        self.accessibilitySummary = accessibilitySummary
        self.accessibilityItems = accessibilityItems
    }

    /// `true` when there is nothing to draw.
    public var isEmpty: Bool {
        rooms.isEmpty && walls.isEmpty && doors.isEmpty && windows.isEmpty && openings.isEmpty && objects.isEmpty
    }
}

// MARK: - Primitives

extension PlanLayout {
    /// Uniform scale plus translation from plan metres to view points. Plan x maps to view
    /// x and plan z to view y, so the plan's "bottom" (+z) is the bottom of the screen.
    public struct ViewTransform: Equatable, Sendable {
        /// View points per metre.
        public var scale: Double
        /// Where the plan origin lands in the view.
        public var offset: CGPoint

        public init(scale: Double, offset: CGPoint) {
            self.scale = scale
            self.offset = offset
        }

        public func viewPoint(_ point: PlanPoint) -> CGPoint {
            CGPoint(x: point.x * scale + Double(offset.x), y: point.z * scale + Double(offset.y))
        }

        public func planPoint(_ point: CGPoint) -> PlanPoint {
            PlanPoint(x: (Double(point.x) - Double(offset.x)) / scale, z: (Double(point.y) - Double(offset.y)) / scale)
        }

        /// A length in metres converted to points.
        public func length(_ metres: Double) -> Double {
            metres * scale
        }
    }

    public struct RoomShape: Identifiable, Equatable, Sendable {
        public var id: UUID
        /// The floor outline, closed implicitly (first corner not repeated).
        public var outline: [CGPoint]
        /// `nil` when the room is too small on screen for its name and area.
        public var label: RoomLabel?
    }

    public struct RoomLabel: Equatable, Sendable {
        public var name: String
        /// e.g. "12.0 m²".
        public var areaText: String
        /// Centre of the two-line label; always inside the room's outline.
        public var anchor: CGPoint
    }

    public struct WallShape: Identifiable, Equatable, Sendable {
        public var id: UUID
        /// Four corners of the wall, extended by half its thickness at both ends so
        /// corners of adjoining walls close.
        public var corners: [CGPoint]
    }

    /// A window or opening: its quad across the wall and its centre line.
    public struct FeatureShape: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var kind: FloorPlan.WallFeature.Kind
        /// Four corners across the full wall thickness.
        public var corners: [CGPoint]
        public var start: CGPoint
        public var end: CGPoint
    }

    /// A quarter circle for a door's swing, in the form SwiftUI's
    /// `Path.addArc(center:radius:startAngle:endAngle:clockwise:)` takes in a y-down view.
    ///
    /// Angles are `atan2(dy, dx)` in view space (0 = right, π/2 = down). `clockwise`
    /// follows the CoreGraphics maths convention used by `addArc`: `false` sweeps towards
    /// increasing angles, which looks clockwise on a y-down screen.
    public struct DoorArc: Equatable, Sendable {
        /// The hinge.
        public var center: CGPoint
        /// The door width in points.
        public var radius: Double
        /// Direction of the closed leaf (towards the door's other end).
        public var startAngle: Double
        /// Direction of the open leaf.
        public var endAngle: Double
        public var clockwise: Bool
    }

    public struct DoorShape: Identifiable, Equatable, Sendable {
        public var id: UUID
        /// The hole in the wall, slightly wider than the wall so it covers the wall's edges.
        public var gap: [CGPoint]
        /// The hinge, or the door's start when the swing is unknown.
        public var leafStart: CGPoint
        /// The open leaf's tip, or the door's end (closed leaf) when the swing is unknown.
        public var leafEnd: CGPoint
        /// `nil` when the swing is unknown.
        public var arc: DoorArc?
    }

    public struct ObjectShape: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var category: String
        /// `PlanObjectCategory.displayName(for:)`.
        public var label: String
        public var corners: [CGPoint]
        public var center: CGPoint
        /// Rotation for the label along the object's longer side, kept upright
        /// (radians, view space, within −π/2…π/2).
        public var labelAngle: Double
        /// The object's longer side in points: the room the label has along `labelAngle`.
        public var labelLength: Double
        /// The object's shorter side in points: the room the label has across it.
        public var labelThickness: Double
        /// What the object's top-view symbol is built from; `nil` draws the plain
        /// rectangle (`ParametricModelRequest.init(scannedObject:color:)`).
        public var parametric: ParametricModelRequest?
    }

    public struct DimensionLabel: Identifiable, Equatable, Sendable {
        public enum Kind: String, CaseIterable, Sendable {
            case wall
            case door
            case window
        }

        public var kind: Kind
        public var elementID: UUID
        /// e.g. "400.0 cm".
        public var text: String
        /// Centre of the text, offset from the element so it does not cover it.
        public var anchor: CGPoint
        /// Rotation of the text around `anchor`: parallel to the element, kept upright
        /// (radians, view space, within −π/2…π/2).
        public var angle: Double
        /// The element's length on screen in points.
        public var elementLength: Double

        public var id: String { "\(kind.rawValue)-\(elementID.uuidString)" }
    }
}

// MARK: - Fit

extension PlanLayout.ViewTransform {
    /// A padding is never more than this fraction of the view's shorter side, so tiny
    /// views still show the plan.
    static let maximumPaddingFraction = 0.25
    /// Extents below this (metres) count as zero.
    static let degenerateExtent = 1e-9

    /// The transform that shows `bounds` as large as possible inside `size` minus
    /// `padding` on every side, centred. `nil` for a zero, negative or non-finite size,
    /// non-finite bounds, or bounds that are a single point. Bounds with zero width or
    /// depth (a single straight wall) are fitted along their other extent.
    public static func fit(bounds: PlanBounds, in size: CGSize, padding: Double) -> Self? {
        let width = Double(size.width)
        let height = Double(size.height)
        let values = [width, height, bounds.minX, bounds.minZ, bounds.maxX, bounds.maxZ]
        guard values.allSatisfy(\.isFinite), width > 0, height > 0 else { return nil }
        let safePadding = padding.isFinite ? padding : 0
        let inset = Swift.max(0, Swift.min(safePadding, Swift.min(width, height) * maximumPaddingFraction))
        let scaleX = bounds.width > degenerateExtent ? (width - 2 * inset) / bounds.width : Double.infinity
        let scaleZ = bounds.depth > degenerateExtent ? (height - 2 * inset) / bounds.depth : Double.infinity
        let scale = Swift.min(scaleX, scaleZ)
        guard scale.isFinite, scale > 0 else { return nil }
        let center = bounds.center
        return Self(
            scale: scale,
            offset: CGPoint(x: width / 2 - center.x * scale, y: height / 2 - center.z * scale)
        )
    }
}

// MARK: - Make

extension PlanLayout {
    /// Lays out `plan` for a view of `size` points.
    ///
    /// - Parameters:
    ///   - unit: Unit of the dimension labels (areas are always m²).
    ///   - showsObjects: `false` leaves out the scanned furniture.
    ///   - padding: Margin around the plan in points.
    ///   - minimumLabelLength: Elements shorter than this on screen get no dimension label;
    ///     pass a larger value for larger text.
    ///   - labelGap: Points between a wall's face and its dimension labels' anchors; pass
    ///     a larger value for larger text.
    /// - Returns: An empty layout (`isEmpty`) for an empty plan or an unusable size. The
    ///   accessibility text always describes the plan.
    public static func make(
        plan: FloorPlan,
        size: CGSize,
        unit: LengthUnit,
        locale: Locale = .current,
        showsObjects: Bool = true,
        padding: Double = PlanLayout.defaultPadding,
        minimumLabelLength: Double = PlanLayout.defaultMinimumLabelLength,
        labelGap: Double = PlanLayout.dimensionLabelGap
    ) -> PlanLayout {
        let text = AccessibilityText(plan: plan, unit: unit, locale: locale, showsObjects: showsObjects)
        guard let bounds = drawingBounds(of: plan, showsObjects: showsObjects),
              let transform = ViewTransform.fit(bounds: bounds, in: size, padding: padding)
        else {
            return PlanLayout(accessibilitySummary: text.summary, accessibilityItems: text.items)
        }
        let context = Context(
            plan: plan,
            transform: transform,
            unit: unit,
            locale: locale,
            minimumLabelLength: minimumLabelLength,
            labelGap: labelGap
        )
        return PlanLayout(
            transform: transform,
            rooms: plan.rooms.compactMap(context.roomShape),
            walls: plan.walls.compactMap(context.wallShape),
            doors: plan.doors.compactMap(context.doorShape),
            windows: plan.windows.compactMap {
                context.featureShape(kind: .window, span: $0, wallID: $0.wallID, id: $0.id)
            },
            openings: plan.openings.compactMap {
                context.featureShape(kind: .opening, span: $0, wallID: $0.wallID, id: $0.id)
            },
            objects: showsObjects ? plan.objects.compactMap(context.objectShape) : [],
            dimensionLabels: context.dimensionLabels(),
            accessibilitySummary: text.summary,
            accessibilityItems: text.items
        )
    }

    /// Everything `make` needs while turning elements into shapes.
    struct Context {
        let plan: FloorPlan
        let transform: ViewTransform
        let unit: LengthUnit
        let locale: Locale
        let minimumLabelLength: Double
        let labelGap: Double

        func viewPoints(_ points: [PlanPoint]) -> [CGPoint] {
            points.map(transform.viewPoint)
        }
    }
}

// MARK: - Plan-space helpers

extension PlanLayout {
    static func isUsable(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }

    /// `thickness` when it is a usable positive number, else the mapper's default.
    static func usableThickness(_ thickness: Double) -> Double {
        thickness.isFinite && thickness > 0 ? thickness : FloorPlanMapper.defaultWallThickness
    }

    /// The four corners of a band of `thickness` centred on `start`–`end`, with both ends
    /// pushed outwards by `endExtension`. Order: start+left, end+left, end−left, start−left.
    /// `nil` for a zero-length or non-finite segment.
    static func band(
        from start: PlanPoint,
        to end: PlanPoint,
        thickness: Double,
        extendingEndsBy endExtension: Double = 0
    ) -> [PlanPoint]? {
        guard isUsable(start), isUsable(end),
              let direction = PlanGeometry.direction(from: start, to: end)
        else { return nil }
        let halfWidth = PlanGeometry.normal(of: direction, side: .left) * (thickness / 2)
        let first = start - direction * endExtension
        let last = end + direction * endExtension
        return [first + halfWidth, last + halfWidth, last - halfWidth, first - halfWidth]
    }

    /// The area the drawing covers: rooms, wall bands, feature spans, open door leaves
    /// and (when shown) object footprints. Non-finite points are ignored.
    static func drawingBounds(of plan: FloorPlan, showsObjects: Bool) -> PlanBounds? {
        let roomPoints = plan.rooms.flatMap(\.polygon)
        let wallPoints = plan.walls.flatMap { wall -> [PlanPoint] in
            let thickness = usableThickness(wall.thickness)
            return band(from: wall.start, to: wall.end, thickness: thickness, extendingEndsBy: thickness / 2) ?? []
        }
        let featurePoints = plan.wallFeatures.flatMap { [$0.start, $0.end] }
        let swingPoints = plan.doors.flatMap(doorSwingPoints(of:))
        let objectPoints = showsObjects ? plan.objects.flatMap(\.footprint) : []
        let points = roomPoints + wallPoints + featurePoints + swingPoints + objectPoints
        return PlanBounds(points: points.filter(isUsable))
    }
}

// MARK: - Rooms, walls, objects

extension PlanLayout.Context {
    func roomShape(_ room: FloorPlan.Room) -> PlanLayout.RoomShape? {
        let polygon = room.polygon
        guard polygon.count >= 3, polygon.allSatisfy(PlanLayout.isUsable) else { return nil }
        return PlanLayout.RoomShape(id: room.id, outline: viewPoints(polygon), label: roomLabel(room))
    }

    func wallShape(_ wall: FloorPlan.Wall) -> PlanLayout.WallShape? {
        let thickness = PlanLayout.usableThickness(wall.thickness)
        guard let corners = PlanLayout.band(
            from: wall.start,
            to: wall.end,
            thickness: thickness,
            extendingEndsBy: thickness / 2
        ) else { return nil }
        return PlanLayout.WallShape(id: wall.id, corners: viewPoints(corners))
    }

    func objectShape(_ object: FloorPlan.ExistingObject) -> PlanLayout.ObjectShape? {
        let footprint = object.footprint
        guard footprint.allSatisfy(PlanLayout.isUsable), object.width.isFinite, object.depth.isFinite else {
            return nil
        }
        let alongWidth = abs(object.width) >= abs(object.depth)
        let axis = alongWidth
            ? PlanGeometry.widthAxis(rotationRadians: object.rotationRadians)
            : PlanGeometry.depthAxis(rotationRadians: object.rotationRadians)
        let longer = Swift.max(abs(object.width), abs(object.depth))
        let shorter = Swift.min(abs(object.width), abs(object.depth))
        return PlanLayout.ObjectShape(
            id: object.id,
            category: object.category,
            label: PlanObjectCategory.displayName(for: object.category),
            corners: viewPoints(footprint),
            center: transform.viewPoint(object.center),
            labelAngle: PlanLayout.uprightAngle(atan2(axis.z, axis.x)),
            labelLength: transform.length(longer),
            labelThickness: transform.length(shorter),
            parametric: ParametricModelRequest(scannedObject: object)
        )
    }
}
