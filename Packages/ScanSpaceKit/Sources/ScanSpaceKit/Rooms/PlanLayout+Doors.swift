import Foundation

// Doors, windows and openings: quads cut across their wall, door leaves and swing arcs.

extension PlanLayout {
    /// How far (points) a door gap reaches past each face of its wall, so it fully covers
    /// the wall's anti-aliased edges.
    public static let doorGapOverdraw: Double = 1

    /// A door leaf in plan coordinates.
    struct DoorLeaf: Equatable {
        /// The hinged end of the door.
        var hinge: PlanPoint
        /// Where the leaf's tip is when the door is closed: the door's other end.
        var closedTip: PlanPoint
        /// Where the leaf's tip is when the door is open at 90 degrees.
        var openTip: PlanPoint
    }

    /// The leaf of `door` for `swing`; `nil` for a zero-length or non-finite door.
    ///
    /// The open leaf points from the hinge along `PlanGeometry.normal(of:side:)` of the
    /// door's start → end direction, whichever end is hinged, with the door's width.
    static func doorLeaf(of door: FloorPlan.Door, swing: DoorSwing) -> DoorLeaf? {
        guard isUsable(door.start), isUsable(door.end),
              let direction = PlanGeometry.direction(from: door.start, to: door.end)
        else { return nil }
        let hinge = swing.hinge == .start ? door.start : door.end
        let closedTip = swing.hinge == .start ? door.end : door.start
        let openTip = hinge + PlanGeometry.normal(of: direction, side: swing.side) * door.width
        return DoorLeaf(hinge: hinge, closedTip: closedTip, openTip: openTip)
    }

    /// Points that bound a door's swing (hinge, both leaf tips and the middle of the arc);
    /// empty when the swing is unknown. Used to fit the drawing.
    static func doorSwingPoints(of door: FloorPlan.Door) -> [PlanPoint] {
        guard let swing = door.swing, let leaf = doorLeaf(of: door, swing: swing) else { return [] }
        let halfway = (leaf.closedTip - leaf.hinge) + (leaf.openTip - leaf.hinge)
        let arcMiddle = leaf.hinge + halfway * (1 / 2.0.squareRoot())
        return [leaf.hinge, leaf.closedTip, leaf.openTip, arcMiddle]
    }

    /// The quarter circle from the closed to the open leaf, as `Path.addArc` takes it.
    static func doorArc(for leaf: DoorLeaf, transform: ViewTransform) -> DoorArc {
        let closed = leaf.closedTip - leaf.hinge
        let open = leaf.openTip - leaf.hinge
        // The plan maps to the view with a positive uniform scale and no flip, so plan
        // angles atan2(z, x) are view angles atan2(y, x).
        let startAngle = atan2(closed.z, closed.x)
        let endAngle = atan2(open.z, open.x)
        let sweep = (endAngle - startAngle).remainder(dividingBy: 2 * Double.pi)
        return DoorArc(
            center: transform.viewPoint(leaf.hinge),
            radius: transform.length(closed.magnitude),
            startAngle: startAngle,
            endAngle: endAngle,
            // `addArc(clockwise: false)` runs towards increasing angles; take the short way.
            clockwise: sweep < 0
        )
    }
}

extension PlanLayout.Context {
    /// Thickness of the wall with `wallID`, or the default when there is none.
    func wallThickness(for wallID: UUID?) -> Double {
        guard let wallID, let wall = plan.wall(id: wallID) else { return FloorPlanMapper.defaultWallThickness }
        return PlanLayout.usableThickness(wall.thickness)
    }

    func doorShape(_ door: FloorPlan.Door) -> PlanLayout.DoorShape? {
        let overdraw = 2 * PlanLayout.doorGapOverdraw / transform.scale
        guard let gap = PlanLayout.band(
            from: door.start,
            to: door.end,
            thickness: wallThickness(for: door.wallID) + overdraw
        ) else { return nil }
        guard let swing = door.swing, let leaf = PlanLayout.doorLeaf(of: door, swing: swing) else {
            return PlanLayout.DoorShape(
                id: door.id,
                gap: viewPoints(gap),
                leafStart: transform.viewPoint(door.start),
                leafEnd: transform.viewPoint(door.end),
                arc: nil
            )
        }
        return PlanLayout.DoorShape(
            id: door.id,
            gap: viewPoints(gap),
            leafStart: transform.viewPoint(leaf.hinge),
            leafEnd: transform.viewPoint(leaf.openTip),
            arc: PlanLayout.doorArc(for: leaf, transform: transform)
        )
    }

    /// A window or opening as a quad across its wall's full thickness.
    func featureShape(
        kind: FloorPlan.WallFeature.Kind,
        span: some PlanSpan,
        wallID: UUID?,
        id: UUID
    ) -> PlanLayout.FeatureShape? {
        let thickness = wallThickness(for: wallID)
        guard let corners = PlanLayout.band(from: span.start, to: span.end, thickness: thickness) else { return nil }
        return PlanLayout.FeatureShape(
            id: id,
            kind: kind,
            corners: viewPoints(corners),
            start: transform.viewPoint(span.start),
            end: transform.viewPoint(span.end)
        )
    }
}
