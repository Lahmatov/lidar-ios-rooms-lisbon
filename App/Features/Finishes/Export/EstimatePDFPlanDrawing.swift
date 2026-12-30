import CoreGraphics
import Foundation
import ScanSpaceKit
import UIKit

/// Draws the plan page of the estimate from `PlanSheetLayout`: walls with their
/// thickness, doors, windows and openings as gaps, wall lengths, room labels and the
/// frame of the title block (its texts are the page's footer runs). An edited plan also
/// has its demolished and new walls marked, with a legend. Black on white.
enum EstimatePDFPlanDrawing {
    private static let outlineWidth: CGFloat = 0.75
    private static let hairline: CGFloat = 0.4
    private static let wallGray: CGFloat = 0.25

    static func draw(_ sheet: PlanSheetLayout, in context: CGContext) {
        context.saveGState()
        drawRooms(sheet.drawing.rooms, in: context)
        drawWalls(sheet.drawing.walls, in: context)
        if let changes = sheet.changes { drawChanges(changes, in: context) }
        for door in sheet.drawing.doors { drawDoor(door, in: context) }
        for window in sheet.drawing.windows { drawWindow(window, in: context) }
        for opening in sheet.drawing.openings { drawOpening(opening, in: context) }
        for label in sheet.wallLabels { drawWallLabel(label, in: context) }
        for label in sheet.roomLabels { drawRoomLabel(label) }
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(outlineWidth)
        context.stroke(sheet.titleBlock)
        context.restoreGState()
    }

    // MARK: Rooms and walls

    private static func drawRooms(_ rooms: [PlanLayout.RoomShape], in context: CGContext) {
        context.setStrokeColor(gray: 0.5, alpha: 1)
        context.setLineWidth(hairline)
        for room in rooms {
            addPolygon(room.outline, to: context)
            context.strokePath()
        }
    }

    private static func drawWalls(_ walls: [PlanLayout.WallShape], in context: CGContext) {
        context.setFillColor(gray: wallGray, alpha: 1)
        // One by one: overlapping corners must stay filled.
        for wall in walls {
            addPolygon(wall.corners, to: context)
            context.fillPath()
        }
    }

    // MARK: Demolished and new walls

    private static let demolishedDash: [CGFloat] = [3, 2]

    /// The marks and the legend's samples; the legend's words are footer runs.
    private static func drawChanges(_ changes: PlanSheetLayout.Changes, in context: CGContext) {
        for mark in changes.added + [changes.legend.newSample] { drawNewWall(mark, in: context) }
        for mark in changes.demolished + [changes.legend.demolishedSample] {
            drawDemolishedWall(mark, in: context)
        }
    }

    /// White with an outline and hatching.
    private static func drawNewWall(_ mark: PlanSheetLayout.WallMark, in context: CGContext) {
        fillWhite(mark.corners, in: context)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(outlineWidth)
        addPolygon(mark.corners, to: context)
        context.strokePath()
        context.setLineWidth(hairline)
        addSegments(mark.strokes, to: context)
        context.strokePath()
    }

    /// A dashed outline with a solid cross.
    private static func drawDemolishedWall(_ mark: PlanSheetLayout.WallMark, in context: CGContext) {
        context.saveGState()
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(hairline)
        addSegments(mark.strokes, to: context)
        context.strokePath()
        context.setLineWidth(outlineWidth)
        context.setLineDash(phase: 0, lengths: demolishedDash)
        addPolygon(mark.corners, to: context)
        context.strokePath()
        context.restoreGState()
    }

    // MARK: Doors, windows, openings

    private static func drawDoor(_ door: PlanLayout.DoorShape, in context: CGContext) {
        fillWhite(door.gap, in: context)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(outlineWidth)
        context.move(to: door.leafStart)
        context.addLine(to: door.leafEnd)
        context.strokePath()
        guard let arc = door.arc else { return }
        context.setLineWidth(hairline)
        // The renderer's context is y-down like the layout, so the arc's angles and its
        // direction are used as they are.
        context.addArc(
            center: arc.center, radius: arc.radius,
            startAngle: arc.startAngle, endAngle: arc.endAngle, clockwise: arc.clockwise
        )
        context.strokePath()
    }

    /// A white gap with an outline and the glass as a line along the middle.
    private static func drawWindow(_ window: PlanLayout.FeatureShape, in context: CGContext) {
        fillWhite(window.corners, in: context)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(hairline)
        addPolygon(window.corners, to: context)
        context.strokePath()
        context.move(to: window.start)
        context.addLine(to: window.end)
        context.strokePath()
    }

    /// A white gap with a dashed outline.
    private static func drawOpening(_ opening: PlanLayout.FeatureShape, in context: CGContext) {
        fillWhite(opening.corners, in: context)
        context.saveGState()
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(hairline)
        context.setLineDash(phase: 0, lengths: [2, 2])
        addPolygon(opening.corners, to: context)
        context.strokePath()
        context.restoreGState()
    }

    // MARK: Labels

    private static func drawWallLabel(_ label: PlanLayout.DimensionLabel, in context: CGContext) {
        let text = EstimatePDFTextDrawing.attributedText(label.text, style: .planLabel)
        let size = text.size()
        let box = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        context.saveGState()
        context.translateBy(x: label.anchor.x, y: label.anchor.y)
        // y-down context: a positive angle turns clockwise on paper, as the layout means it.
        context.rotate(by: label.angle)
        // White behind the text keeps it readable where it crosses a door arc.
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(box)
        text.draw(at: box.origin)
        context.restoreGState()
    }

    private static func drawRoomLabel(_ label: PlanSheetLayout.RoomLabel) {
        let lineHeight = EstimatePDFTextStyle.planLabel.lineHeight
        let top = Double(label.center.y) - Double(label.lines.count) * lineHeight / 2
        for (index, line) in label.lines.enumerated() {
            let text = EstimatePDFTextDrawing.attributedText(line, style: .planLabel)
            let x = Double(label.center.x) - Double(text.size().width) / 2
            text.draw(at: CGPoint(x: x, y: top + Double(index) * lineHeight))
        }
    }

    // MARK: Paths

    private static func addPolygon(_ points: [CGPoint], to context: CGContext) {
        guard points.count >= 3 else { return }
        context.addLines(between: points)
        context.closePath()
    }

    private static func addSegments(_ segments: [PlanSheetLayout.Segment], to context: CGContext) {
        for segment in segments {
            context.move(to: segment.start)
            context.addLine(to: segment.end)
        }
    }

    private static func fillWhite(_ points: [CGPoint], in context: CGContext) {
        context.setFillColor(gray: 1, alpha: 1)
        addPolygon(points, to: context)
        context.fillPath()
    }
}
