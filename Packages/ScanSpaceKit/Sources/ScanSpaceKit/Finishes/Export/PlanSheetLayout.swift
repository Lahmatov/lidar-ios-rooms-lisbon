import Foundation

/// The dimensioned plan page of the estimate: the plan at a true scale on one A4 sheet,
/// with wall lengths, room labels and a title block.
///
/// The scale is 1:50 when the plan fits (upright or turned), else 1:100, else the largest
/// whole-number scale that fits, which the label then states. Positions are PDF points,
/// y down from the top left corner of the page.
public struct PlanSheetLayout: Equatable, Sendable {
    public enum Orientation: String, CaseIterable, Sendable {
        case portrait
        case landscape

        public var pageWidth: Double {
            self == .portrait ? EstimatePDFDocument.a4Width : EstimatePDFDocument.a4Height
        }

        public var pageHeight: Double {
            self == .portrait ? EstimatePDFDocument.a4Height : EstimatePDFDocument.a4Width
        }
    }

    public struct Scale: Equatable, Sendable {
        public var orientation: Orientation
        /// The 50 of "1:50".
        public var denominator: Int
        /// The plan is too large for 1:100.
        public var isFitToPage: Bool

        /// "SCALE 1:50", "SCALE 1:137 (fit to page)".
        public var label: String {
            isFitToPage ? "SCALE 1:\(denominator) (fit to page)" : "SCALE 1:\(denominator)"
        }

        /// Paper points per metre of the room, e.g. 56.693 at 1:50 (1 m is 20 mm).
        public var pointsPerMetre: Double { PlanSheetLayout.pointsPerMetre / Double(denominator) }
    }

    public struct RoomLabel: Identifiable, Equatable, Sendable {
        /// The room's id.
        public var id: UUID
        /// Name, area and ceiling height; lines that do not fit into the room are left out.
        public var lines: [String]
        /// Centre of the lines, inside the room.
        public var center: CGPoint
    }

    // MARK: Constants

    /// Points per metre at 1:1 (72 points per inch).
    public static let pointsPerMetre: Double = 72 / 0.0254
    /// Tried in this order, upright first.
    static let standardDenominators = [50, 100]
    /// Space between the paper's edge and the title block.
    static let sheetMargin: Double = 18
    static let titleBlockHeight: Double = 28
    static let titleBlockPadding: Double = 6
    /// Space around the plan at the top and the sides; the wall lengths outside the
    /// walls use part of it.
    static let planInset: Double = 36
    /// Space between the plan and the title block, for the same labels.
    static let labelClearance: Double = 16
    /// Points between a wall's face and the middle of its label.
    static let labelGap: Double = 8
    /// Plans smaller than this in both directions (metres) are not drawn.
    static let minimumExtent: Double = 0.1
    /// Larger plans (metres) are damaged data; no sheet for them.
    static let maximumExtent: Double = 100_000
    static let printNote = "Approximate, from a scan. Print at actual size (100 %)."

    // MARK: Content

    public var scale: Scale
    /// Plan metres to paper points; its `offset` is where the plan's origin lands.
    public var transform: PlanLayout.ViewTransform
    /// Room outlines, walls, doors, windows and openings in paper points. Its label
    /// arrays are empty: `wallLabels` and `roomLabels` are for paper.
    public var drawing: PlanLayout
    /// The length of every wall that is long enough for its text.
    public var wallLabels: [PlanLayout.DimensionLabel]
    public var roomLabels: [RoomLabel]
    public var title: String
    public var dateText: String
    /// Marks and legend of demolished and new walls; `nil` when there are none.
    public var changes: Changes?

    public var orientation: Orientation { scale.orientation }

    // MARK: Make

    /// - Parameter changes: what the edited plan changes against the scan. Demolished
    ///   walls are drawn with the plan's transform and count for the choice of scale.
    /// - Returns: `nil` when the plan has no walls and no rooms, or no usable size.
    public static func make(
        plan: FloorPlan,
        changes: PlanChangeSet = .none,
        report: PlanSurfaceReport,
        title: String,
        dateText: String,
        lengthUnit: LengthUnit,
        locale: Locale = .current
    ) -> PlanSheetLayout? {
        let legendHeight = changes.hasNoWallWorks ? 0 : Changes.legendHeight
        var covered = plan
        covered.walls += changes.demolishedWalls
        guard let bounds = PlanLayout.drawingBounds(of: covered, showsObjects: false),
              let scale = chooseScale(for: bounds, reserving: legendHeight)
        else { return nil }
        let transform = centredTransform(for: bounds, scale: scale, reserving: legendHeight)
        let context = PlanLayout.Context(
            plan: plan, transform: transform, unit: lengthUnit, locale: locale,
            minimumLabelLength: 0, labelGap: labelGap
        )
        let drawing = makeDrawing(context)
        let hasDemolished = changes.demolishedWalls.contains { context.wallShape($0) != nil }
        guard !drawing.rooms.isEmpty || !drawing.walls.isEmpty || hasDemolished else { return nil }
        let characterWidth = EstimatePDFTextStyle.planLabel.characterWidth
        let wallLabels = context.dimensionLabels().filter { label in
            let textWidth = Double(EstimatePDFText.width(label.text)) * characterWidth
            return label.kind == .wall && label.elementLength >= textWidth
        }
        let roomLabels = plan.rooms.compactMap { room in
            roomLabel(for: room, measured: report.room(id: room.id), context: context)
        }
        var sheet = PlanSheetLayout(
            scale: scale, transform: transform, drawing: drawing,
            wallLabels: wallLabels, roomLabels: roomLabels, title: title, dateText: dateText
        )
        sheet.changes = Changes.make(changes: changes, context: context, titleBlock: sheet.titleBlock)
        return sheet
    }

    private static func makeDrawing(_ context: PlanLayout.Context) -> PlanLayout {
        let plan = context.plan
        let rooms = plan.rooms.compactMap { room -> PlanLayout.RoomShape? in
            guard var shape = context.roomShape(room) else { return nil }
            shape.label = nil
            return shape
        }
        return PlanLayout(
            transform: context.transform,
            rooms: rooms,
            walls: plan.walls.compactMap { context.wallShape($0) },
            doors: plan.doors.compactMap { context.doorShape($0) },
            windows: plan.windows.compactMap {
                context.featureShape(kind: .window, span: $0, wallID: $0.wallID, id: $0.id)
            },
            openings: plan.openings.compactMap {
                context.featureShape(kind: .opening, span: $0, wallID: $0.wallID, id: $0.id)
            }
        )
    }

    // MARK: Scale

    /// The part of the page the plan may cover.
    ///
    /// - Parameter legendHeight: space kept free above the title block.
    static func planArea(_ orientation: Orientation, reserving legendHeight: Double = 0) -> CGRect {
        let bottom: Double = sheetMargin + titleBlockHeight + legendHeight + labelClearance
        return CGRect(
            x: planInset, y: planInset,
            width: orientation.pageWidth - 2 * planInset,
            height: orientation.pageHeight - planInset - bottom
        )
    }

    /// `nil` for bounds that are not finite, (almost) a point or absurdly large.
    public static func chooseScale(for bounds: PlanBounds) -> Scale? {
        chooseScale(for: bounds, reserving: 0)
    }

    static func chooseScale(for bounds: PlanBounds, reserving legendHeight: Double) -> Scale? {
        let width = bounds.width
        let depth = bounds.depth
        guard width.isFinite, depth.isFinite, width >= 0, depth >= 0,
              Swift.max(width, depth) >= minimumExtent, Swift.max(width, depth) <= maximumExtent
        else { return nil }
        for denominator in standardDenominators {
            for orientation in Orientation.allCases
            where smallestDenominator(
                width: width, depth: depth, area: planArea(orientation, reserving: legendHeight)
            ) <= denominator {
                return Scale(orientation: orientation, denominator: denominator, isFitToPage: false)
            }
        }
        let portrait = smallestDenominator(
            width: width, depth: depth, area: planArea(.portrait, reserving: legendHeight)
        )
        let landscape = smallestDenominator(
            width: width, depth: depth, area: planArea(.landscape, reserving: legendHeight)
        )
        return Scale(
            orientation: portrait <= landscape ? .portrait : .landscape,
            denominator: Swift.min(portrait, landscape),
            isFitToPage: true
        )
    }

    /// The smallest whole denominator at which the plan fits; rounded up, so the stated
    /// scale is the true one.
    private static func smallestDenominator(width: Double, depth: Double, area: CGRect) -> Int {
        let forWidth: Double = width * pointsPerMetre / Double(area.size.width)
        let forDepth: Double = depth * pointsPerMetre / Double(area.size.height)
        // The subtraction keeps an exact fit from being rounded up.
        let needed: Double = (Swift.max(forWidth, forDepth) - 1e-6).rounded(.up)
        return Swift.max(1, Int(needed))
    }

    private static func centredTransform(
        for bounds: PlanBounds,
        scale: Scale,
        reserving legendHeight: Double
    ) -> PlanLayout.ViewTransform {
        let area = planArea(scale.orientation, reserving: legendHeight)
        let pointsPerMetre = scale.pointsPerMetre
        let centerX: Double = Double(area.origin.x) + Double(area.size.width) / 2
        let centerY: Double = Double(area.origin.y) + Double(area.size.height) / 2
        let offset = CGPoint(
            x: centerX - bounds.center.x * pointsPerMetre,
            y: centerY - bounds.center.z * pointsPerMetre
        )
        return PlanLayout.ViewTransform(scale: pointsPerMetre, offset: offset)
    }

    // MARK: Room labels

    /// Name, area and ceiling height, as many of them as fit into the room's box; `nil`
    /// when not even a short name does. Every room is also in the document's tables.
    private static func roomLabel(
        for room: FloorPlan.Room,
        measured: RoomSurfaceMeasurement?,
        context: PlanLayout.Context
    ) -> RoomLabel? {
        guard room.polygon.count >= 3, room.polygon.allSatisfy({ PlanLayout.isUsable($0) }),
              let bounds = PlanBounds(points: room.polygon),
              let anchor = PlanLayout.labelAnchor(of: room.polygon)
        else { return nil }
        let style = EstimatePDFTextStyle.planLabel
        let maxWidth = style.maxCharacters(inWidth: context.transform.length(bounds.width))
        let maxLines = Int(context.transform.length(bounds.depth) / style.lineHeight)
        guard maxWidth >= 6, maxLines >= 1 else { return nil }

        let name = EstimatePDFText.truncate(measured?.name ?? PlanLayout.displayName(of: room), maxWidth: maxWidth)
        let area = PlanAreaFormat.string(squareMeters: measured?.floorArea ?? room.area, locale: context.locale)
        var details = [area]
        if let measured, let height = measured.ceilingHeight {
            let suffix = measured.usesAssumedHeight ? " (assumed)" : ""
            details.append("Ceiling \(context.unit.format(meters: height, locale: context.locale))\(suffix)")
        }
        let fitting = details.filter { EstimatePDFText.width($0) <= maxWidth }
        return RoomLabel(
            id: room.id,
            lines: Array(([name] + fitting).prefix(maxLines)),
            center: context.transform.viewPoint(anchor)
        )
    }

    // MARK: Title block

    /// The frame at the bottom of the sheet.
    public var titleBlock: CGRect {
        CGRect(
            x: Self.sheetMargin,
            y: orientation.pageHeight - Self.sheetMargin - Self.titleBlockHeight,
            width: orientation.pageWidth - 2 * Self.sheetMargin,
            height: Self.titleBlockHeight
        )
    }

    /// Two lines: title and date; scale, print note and page number.
    func titleBlockRuns(pageLabel: String) -> [EstimatePDFTextRun] {
        let frame = titleBlock
        let left: Double = Double(frame.origin.x) + Self.titleBlockPadding
        let width: Double = Double(frame.size.width) - 2 * Self.titleBlockPadding
        let firstLine: Double = Double(frame.origin.y) + 3
        let secondLine: Double = firstLine + EstimatePDFTextStyle.table.lineHeight
        let dateWidth: Double = 130
        let scaleWidth: Double = 144
        let pageWidth: Double = 80
        let titleWidth: Double = width - dateWidth
        let maxTitle = EstimatePDFTextStyle.tableBold.maxCharacters(inWidth: titleWidth)
        return [
            EstimatePDFTextRun(
                text: EstimatePDFText.truncate(title, maxWidth: maxTitle),
                x: left, y: firstLine, width: titleWidth, style: .tableBold
            ),
            EstimatePDFTextRun(
                text: dateText, x: left + titleWidth, y: firstLine, width: dateWidth, style: .table, isTrailing: true
            ),
            EstimatePDFTextRun(text: scale.label, x: left, y: secondLine, width: scaleWidth, style: .tableBold),
            EstimatePDFTextRun(
                text: Self.printNote, x: left + scaleWidth, y: secondLine,
                width: width - scaleWidth - pageWidth, style: .table
            ),
            EstimatePDFTextRun(
                text: pageLabel, x: left + width - pageWidth, y: secondLine,
                width: pageWidth, style: .table, isTrailing: true
            ),
        ]
    }
}
