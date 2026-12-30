import Foundation
import Testing
@testable import ScanSpaceKit

// MARK: - Settings

@Suite("LayoutValidatorSettings")
struct LayoutValidatorSettingsFoundationTests {
    private func decode(_ json: String) throws -> LayoutValidatorSettings {
        try JSONDecoder().decode(LayoutValidatorSettings.self, from: Data(json.utf8))
    }

    private func encode(_ settings: LayoutValidatorSettings) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(settings)
    }

    @Test("defaults match the documented values and enable every check")
    func defaults() {
        let settings = LayoutValidatorSettings.default

        #expect(settings.minClearanceMeters == 0.75)
        #expect(settings.windowHeightThresholdMeters == 1.0)
        #expect(settings.windowDistanceMeters == 0.5)
        #expect(settings.accessDepthMeters == 0.6)
        #expect(settings.doubleBedMinWidthMeters == 1.4)
        #expect(settings.gridResolutionMeters == 0.05)
        #expect(settings.adjacentGapMeters == 0.10)
        #expect(settings.toleranceMeters == 0.01)
        #expect(settings.enabledChecks == Set(LayoutValidationCheck.allCases))
        #expect(settings.agentRadiusMeters == 0.375)
        #expect(LayoutValidationCheck.allCases.allSatisfy { settings.isEnabled($0) })
        #expect(settings.normalized() == settings)
    }

    @Test("isEnabled follows the enabled checks")
    func isEnabled() {
        let settings = LayoutValidatorSettings(enabledChecks: [.walls, .doors])

        #expect(settings.isEnabled(.walls))
        #expect(settings.isEnabled(.doors))
        #expect(!settings.isEnabled(.windows))
    }

    @Test("normalized clamps every value into its range")
    func normalizedClamps() {
        let settings = LayoutValidatorSettings(
            minClearanceMeters: 5,
            windowHeightThresholdMeters: 0.1,
            windowDistanceMeters: 9,
            accessDepthMeters: 0,
            doubleBedMinWidthMeters: 3,
            gridResolutionMeters: 0,
            adjacentGapMeters: 1,
            toleranceMeters: -1
        )

        let normalized = settings.normalized()

        #expect(normalized.minClearanceMeters == LayoutValidatorSettings.minClearanceRange.upperBound)
        #expect(normalized.windowHeightThresholdMeters == LayoutValidatorSettings.windowHeightThresholdRange.lowerBound)
        #expect(normalized.windowDistanceMeters == LayoutValidatorSettings.windowDistanceRange.upperBound)
        #expect(normalized.accessDepthMeters == LayoutValidatorSettings.accessDepthRange.lowerBound)
        #expect(normalized.doubleBedMinWidthMeters == LayoutValidatorSettings.doubleBedMinWidthRange.upperBound)
        #expect(normalized.gridResolutionMeters == LayoutValidatorSettings.gridResolutionRange.lowerBound)
        #expect(normalized.adjacentGapMeters == LayoutValidatorSettings.adjacentGapRange.upperBound)
        #expect(normalized.toleranceMeters == LayoutValidatorSettings.toleranceRange.lowerBound)
    }

    @Test("normalized replaces NaN and infinite values with the defaults")
    func normalizedNonFinite() {
        let settings = LayoutValidatorSettings(
            minClearanceMeters: .nan,
            windowHeightThresholdMeters: .infinity,
            windowDistanceMeters: -.infinity,
            accessDepthMeters: .nan,
            doubleBedMinWidthMeters: .nan,
            gridResolutionMeters: .infinity,
            adjacentGapMeters: .nan,
            toleranceMeters: .nan
        )

        let normalized = settings.normalized()

        #expect(normalized == LayoutValidatorSettings.default)
    }

    @Test("encoding and decoding keeps the persisted values")
    func codableRoundTrip() throws {
        let settings = LayoutValidatorSettings(
            minClearanceMeters: 0.9,
            windowHeightThresholdMeters: 1.2,
            windowDistanceMeters: 0.7,
            accessDepthMeters: 0.8,
            enabledChecks: [.walls, .doors]
        )

        let decoded = try JSONDecoder().decode(LayoutValidatorSettings.self, from: try encode(settings))

        #expect(decoded == settings)
    }

    @Test("tuning values are not persisted")
    func tuningNotPersisted() throws {
        let settings = LayoutValidatorSettings(gridResolutionMeters: 0.1, toleranceMeters: 0.03)

        let decoded = try JSONDecoder().decode(LayoutValidatorSettings.self, from: try encode(settings))

        #expect(decoded.gridResolutionMeters == LayoutValidatorSettings.defaultGridResolutionMeters)
        #expect(decoded.toleranceMeters == LayoutValidatorSettings.defaultToleranceMeters)
    }

    @Test("an empty object decodes to the defaults")
    func decodeMissingFields() throws {
        #expect(try decode("{}") == LayoutValidatorSettings.default)
    }

    @Test("garbage values keep their defaults and unknown check names are dropped")
    func decodeGarbage() throws {
        let json = """
        {"minClearanceMeters": "wide", "accessDepthMeters": 0.9, "enabledChecks": ["walls", "teleport", 3]}
        """

        let settings = try decode(json)

        #expect(settings.minClearanceMeters == LayoutValidatorSettings.defaultMinClearanceMeters)
        #expect(settings.accessDepthMeters == 0.9)
        // A mixed array fails as a whole and keeps the default (every check on).
        #expect(settings.enabledChecks == Set(LayoutValidationCheck.allCases))
    }

    @Test("unknown check names are dropped from a valid list")
    func decodeUnknownCheckNames() throws {
        let settings = try decode(#"{"enabledChecks": ["walls", "teleport", "doors"]}"#)

        #expect(settings.enabledChecks == [.walls, .doors])
    }

    @Test("a wrong type for the check list keeps every check, an empty list disables all")
    func decodeCheckListShapes() throws {
        #expect(try decode(#"{"enabledChecks": 42}"#).enabledChecks == Set(LayoutValidationCheck.allCases))
        #expect(try decode(#"{"enabledChecks": []}"#).enabledChecks.isEmpty)
    }

    @Test("decoded values are normalized")
    func decodeNormalizes() throws {
        let settings = try decode(#"{"minClearanceMeters": 99, "windowDistanceMeters": -4}"#)

        #expect(settings.minClearanceMeters == LayoutValidatorSettings.minClearanceRange.upperBound)
        #expect(settings.windowDistanceMeters == LayoutValidatorSettings.windowDistanceRange.lowerBound)
    }

    @Test("equal settings encode to equal bytes with a sorted check list")
    func stableEncoding() throws {
        var first = LayoutValidatorSettings(enabledChecks: [])
        for check in LayoutValidationCheck.allCases {
            first.enabledChecks.insert(check)
        }
        var second = LayoutValidatorSettings(enabledChecks: [])
        for check in LayoutValidationCheck.allCases.reversed() {
            second.enabledChecks.insert(check)
        }

        let firstData = try encode(first)
        let secondData = try encode(second)

        #expect(firstData == secondData)
        let object = try #require(try JSONSerialization.jsonObject(with: firstData) as? [String: Any])
        let names = try #require(object["enabledChecks"] as? [String])
        #expect(names == names.sorted())
        #expect(names.count == LayoutValidationCheck.allCases.count)
        #expect(object["gridResolutionMeters"] == nil)
    }

    @Test("every check has a title and a detail")
    func checkTexts() {
        for check in LayoutValidationCheck.allCases {
            #expect(!check.title.isEmpty)
            #expect(!check.detail.isEmpty)
            #expect(check.id == check.rawValue)
        }
    }
}

// MARK: - Violations and reports

@Suite("LayoutValidationReport")
struct LayoutValidationReportFoundationTests {
    typealias Support = ValidatorKernelSupport

    let a = ValidatorKernelSupport.uuid(1)
    let b = ValidatorKernelSupport.uuid(2)
    let c = ValidatorKernelSupport.uuid(3)
    let d = ValidatorKernelSupport.uuid(4)

    @Test("violation ids are built from the kind and the elements involved")
    func violationID() {
        let feature = Support.uuid(10)
        let room = Support.uuid(11)
        let overlap = Support.violation(.itemOverlap, placements: [a, b])
        let door = LayoutViolation(
            kind: .doorSwingBlocked, placementIDs: [a], roomID: room, featureID: feature, proposalIndex: 3,
            message: "m", userDescription: "u"
        )

        #expect(overlap.id == "itemOverlap|\(a.uuidString)+\(b.uuidString)|-|-|-")
        #expect(door.id == "doorSwingBlocked|\(a.uuidString)|\(feature.uuidString)|\(room.uuidString)|3")
    }

    @Test("violation ids are deterministic and ignore the texts")
    func violationIDDeterministic() {
        let first = Support.violation(.itemOverlap, placements: [a, b], message: "first")
        let second = Support.violation(.itemOverlap, placements: [a, b], message: "second")
        let otherKind = Support.violation(.clearanceTooNarrow, placements: [a, b])
        let otherOrder = Support.violation(.itemOverlap, placements: [b, a])

        #expect(first.id == second.id)
        #expect(first.id != otherKind.id)
        #expect(first.id != otherOrder.id)
    }

    @Test("violation kinds know their check and boundary kinds come first")
    func kindProperties() {
        let boundary: [LayoutViolationKind] = [
            .malformedProposal, .tooManyPlacements, .unknownItem, .unknownRoom, .invalidNumber, .coordinateOutOfRange,
        ]

        for kind in LayoutViolationKind.allCases {
            #expect(kind.isBoundary == boundary.contains(kind))
            #expect(!kind.title.isEmpty)
        }
        #expect(LayoutViolationKind.allCases.map(\.sortIndex) == Array(0..<LayoutViolationKind.allCases.count))
        #expect(LayoutViolationKind.itemOverlap.check == .overlaps)
        #expect(LayoutViolationKind.fixedObjectCollision.check == .walls)
        #expect(LayoutViolationKind.doorUnreachable.check == .reachability)
    }

    @Test("a report sorts by kind first")
    func sortsByKind() {
        let violations = [
            Support.violation(.accessBlocked, placements: [a]),
            Support.violation(.malformedProposal),
            Support.violation(.itemOverlap, placements: [a, b]),
        ]

        let report = LayoutValidationReport(violations: violations, placementOrder: [a, b])

        #expect(report.violations.map(\.kind) == [.malformedProposal, .itemOverlap, .accessBlocked])
    }

    @Test("within a kind, a report sorts by proposal index, missing indices last")
    func sortsByProposalIndex() {
        let violations = [
            Support.violation(.unknownItem, proposalIndex: 2),
            Support.violation(.unknownItem),
            Support.violation(.unknownItem, proposalIndex: 0),
        ]

        let report = LayoutValidationReport(violations: violations)

        #expect(report.violations.map(\.proposalIndex) == [0, 2, nil])
    }

    @Test("within a kind, a report sorts by the first and second placement's position")
    func sortsByPlacementOrder() {
        let violations = [
            Support.violation(.itemOverlap, placements: [d, a]),
            Support.violation(.itemOverlap, placements: [b, c]),
            Support.violation(.itemOverlap, placements: [a, c]),
            Support.violation(.itemOverlap, placements: [a, b]),
        ]

        let report = LayoutValidationReport(violations: violations, placementOrder: [a, b, c])

        #expect(report.violations.map(\.placementIDs) == [[a, b], [a, c], [b, c], [d, a]])
    }

    @Test("violations that tie on everything else sort by id")
    func sortsByID() {
        let second = Support.violation(.doorwayBlocked, featureID: Support.uuid(20))
        let first = Support.violation(.doorwayBlocked, featureID: Support.uuid(10))

        let report = LayoutValidationReport(violations: [second, first])

        #expect(report.violations.map(\.featureID) == [Support.uuid(10), Support.uuid(20)])
    }

    @Test("a report keeps one violation per id, the first one")
    func deduplicates() {
        let violations = [
            Support.violation(.outsideRoom, placements: [a], message: "first"),
            Support.violation(.outsideRoom, placements: [a], message: "second"),
        ]

        let report = LayoutValidationReport(violations: violations)

        #expect(report.count == 1)
        #expect(report.violations.first?.message == "first")
    }

    @Test("merging combines, de-duplicates and orders again")
    func merging() {
        let first = LayoutValidationReport(violations: [Support.violation(.itemOverlap, placements: [a, b])])
        let second = LayoutValidationReport(violations: [
            Support.violation(.itemOverlap, placements: [a, b]),
            Support.violation(.outsideRoom, placements: [c]),
        ])

        let merged = first.merging(second, placementOrder: [a, b, c])

        #expect(merged.count == 2)
        #expect(merged.violations.map(\.kind) == [.outsideRoom, .itemOverlap])
    }

    @Test("lookups by placement and kind, and the violating placements")
    func lookups() {
        let report = LayoutValidationReport(violations: [
            Support.violation(.itemOverlap, placements: [a, b]),
            Support.violation(.outsideRoom, placements: [c]),
            Support.violation(.malformedProposal),
        ])

        #expect(report.violatingPlacementIDs == [a, b, c])
        #expect(report.violations(forPlacement: a).map(\.kind) == [.itemOverlap])
        #expect(report.violations(forPlacement: d).isEmpty)
        #expect(report.violations(of: .outsideRoom).count == 1)
        #expect(!report.isValid)
    }

    @Test("the valid report is empty")
    func validReport() {
        #expect(LayoutValidationReport.valid.isValid)
        #expect(LayoutValidationReport.valid.count == 0)
        #expect(LayoutValidationReport.valid.violatingPlacementIDs.isEmpty)
    }
}

// MARK: - Rules and input

@Suite("LayoutValidationRules")
struct LayoutValidationRulesFoundationTests {
    typealias Support = ValidatorKernelSupport
    typealias Rules = LayoutValidationRules

    private func object(_ category: String) -> FloorPlan.ExistingObject {
        FloorPlan.ExistingObject(category: category, center: .zero, width: 1, depth: 1, height: 1)
    }

    @Test("fixed objects are the immovable scan categories, in plan order")
    func fixedObjects() {
        let plan = FloorPlan(objects: [object("sink"), object("sofa"), object("stove"), object("aquarium")])

        let fixed = Rules.fixedObjects(in: plan)

        #expect(fixed.map(\.category) == ["sink", "stove"])
        #expect(Rules.fixedObjectCategories.count == 10)
        #expect(Rules.isFixedObject(object(PlanObjectCategory.stairs)))
        #expect(!Rules.isFixedObject(object(PlanObjectCategory.bed)))
        #expect(!Rules.isFixedObject(object(PlanObjectCategory.unknown)))
    }

    @Test("televisions and lamps may stand on supporting furniture only")
    func canStand() {
        let television = Support.item(category: .television, widthCm: 120, depthCm: 10)
        let lamp = Support.item(category: .lighting, widthCm: 30, depthCm: 30)
        let tvUnit = Support.item(category: .tvUnit, widthCm: 180, depthCm: 40)
        let desk = Support.item(category: .desk, widthCm: 140, depthCm: 70)
        let bed = Support.item(category: .bed, widthCm: 160, depthCm: 200)
        let table = Support.item(category: .table, widthCm: 120, depthCm: 80)

        #expect(Rules.canStand(television, on: tvUnit))
        #expect(Rules.canStand(lamp, on: desk))
        #expect(!Rules.canStand(television, on: bed))
        #expect(!Rules.canStand(table, on: tvUnit))
    }

    @Test("chairs do not block walking, beds and sofas need a free access zone")
    func walkingAndAccessZones() {
        let chair = Support.item(category: .chair, widthCm: 45, depthCm: 50)
        let armchair = Support.item(category: .armchair, widthCm: 80, depthCm: 80)
        let bed = Support.item(category: .bed, widthCm: 90, depthCm: 200)
        let sofa = Support.item(category: .sofa, widthCm: 200, depthCm: 90)

        #expect(!Rules.blocksWalking(chair))
        #expect(Rules.blocksWalking(armchair))
        #expect(Rules.needsFreeAccessZone(bed))
        #expect(Rules.needsFreeAccessZone(sofa))
        #expect(!Rules.needsFreeAccessZone(armchair))
    }

    @Test("long sides of wide, deep and square items")
    func longSides() {
        let wide = Support.item(category: .sofa, widthCm: 200, depthCm: 90)
        let deep = Support.item(category: .bed, widthCm: 90, depthCm: 200)
        let square = Support.item(category: .table, widthCm: 80, depthCm: 80, front: .positiveZ)
        let squareTurned = Support.item(category: .table, widthCm: 80, depthCm: 80, front: .negativeX)

        #expect(Rules.longSides(of: wide) == [.positiveZ, .negativeZ])
        #expect(Rules.longSides(of: deep) == [.positiveX, .negativeX])
        #expect(Rules.longSides(of: square) == [.positiveX, .negativeX])
        #expect(Rules.longSides(of: squareTurned) == [.positiveZ, .negativeZ])
    }

    @Test("a bed is a double bed from the minimum width on")
    func doubleBedThreshold() {
        let settings = LayoutValidatorSettings.default
        let atThreshold = Support.item(category: .bed, widthCm: 140, depthCm: 200)
        let below = Support.item(category: .bed, widthCm: 139, depthCm: 200)
        let wideSofa = Support.item(category: .sofa, widthCm: 200, depthCm: 160)
        let custom = LayoutValidatorSettings(doubleBedMinWidthMeters: 1.2)
        let narrow = Support.item(category: .bed, widthCm: 130, depthCm: 200)

        #expect(Rules.isDoubleBed(atThreshold, settings: settings))
        #expect(!Rules.isDoubleBed(below, settings: settings))
        #expect(!Rules.isDoubleBed(wideSofa, settings: settings))
        #expect(Rules.isDoubleBed(narrow, settings: custom))
    }

    @Test("access requirements per category")
    func accessRequirements() {
        let settings = LayoutValidatorSettings.default
        let doubleBed = Support.item(category: .bed, widthCm: 160, depthCm: 200)
        let singleBed = Support.item(category: .bed, widthCm: 90, depthCm: 200)
        let crossBed = Support.item(category: .bed, widthCm: 200, depthCm: 140)
        let sofa = Support.item(category: .sofa, widthCm: 200, depthCm: 90, front: .negativeX)
        let wardrobe = Support.item(category: .wardrobe, widthCm: 100, depthCm: 60)
        let table = Support.item(category: .table, widthCm: 120, depthCm: 80)
        let lamp = Support.item(category: .lighting, widthCm: 30, depthCm: 30)

        #expect(Rules.accessRequirement(for: doubleBed, settings: settings) == .allOf([.positiveX, .negativeX]))
        #expect(Rules.accessRequirement(for: singleBed, settings: settings) == .anyOf([.positiveX, .negativeX]))
        #expect(Rules.accessRequirement(for: crossBed, settings: settings) == .allOf([.positiveZ, .negativeZ]))
        #expect(Rules.accessRequirement(for: sofa, settings: settings) == .anyOf([.negativeX]))
        #expect(Rules.accessRequirement(for: wardrobe, settings: settings) == .anyOf([.positiveZ]))
        #expect(Rules.accessRequirement(for: table, settings: settings) == LayoutAccessRequirement.none)
        #expect(Rules.accessRequirement(for: lamp, settings: settings).sides.isEmpty)
        #expect(LayoutAccessRequirement.allOf([.positiveX, .negativeX]).sides == [.positiveX, .negativeX])
    }

    @Test("window blocking height is the threshold or the sill, whichever is higher")
    func windowBlockingHeight() {
        let settings = LayoutValidatorSettings.default
        let start = Support.point(0, 0)
        let end = Support.point(1, 0)
        let low = FloorPlan.Window(start: start, end: end, height: 1.2, sillHeight: 0.8)
        let high = FloorPlan.Window(start: start, end: end, height: 0.6, sillHeight: 1.3)
        let broken = FloorPlan.Window(start: start, end: end, height: 1.2, sillHeight: .nan)

        #expect(Rules.windowBlockingHeight(for: low, settings: settings) == 1.0)
        #expect(Rules.windowBlockingHeight(for: high, settings: settings) == 1.3)
        #expect(Rules.windowBlockingHeight(for: broken, settings: settings) == 1.0)
    }

    @Test("sanitizedName makes names single-line and quote-free", arguments: [
        ("MALM\nbed", "MALM bed"),
        ("Say \"hi\"", "Say 'hi'"),
        ("a\u{0007}b", "a b"),
        ("tab\tseparated", "tab separated"),
        ("  padded   name  ", "padded name"),
        ("line\r\n\r\nbreaks", "line breaks"),
        ("", "item"),
        (" \n\t ", "item"),
    ])
    func sanitizedName(raw: String, expected: String) {
        #expect(Rules.sanitizedName(raw) == expected)
    }

    @Test("sanitizedName caps very long names")
    func sanitizedLongName() {
        let long = String(repeating: "x", count: 500)
        let spaceAtCut = String(repeating: "a", count: 59) + " " + String(repeating: "b", count: 10)

        #expect(Rules.sanitizedName(long) == String(repeating: "x", count: Rules.maxNameLength))
        #expect(Rules.sanitizedName(spaceAtCut) == String(repeating: "a", count: 59))
    }

    @Test("hand-made layouts are labelled by position and sanitised item name")
    func inputLabels() {
        let bed = Support.item(category: .bed, widthCm: 90, depthCm: 200, name: "MALM bed")
        let quoted = Support.item(category: .bed, widthCm: 90, depthCm: 200, name: "Kid's \"fun\"\nbed")
        let first = FurniturePlacement(itemID: bed.id, position: .zero)
        let second = FurniturePlacement(itemID: quoted.id, position: Support.point(2, 0))
        let resolved = [
            ResolvedPlacement(placement: first, item: bed),
            ResolvedPlacement(placement: second, item: quoted),
        ]

        let input = LayoutValidationInput(plan: FloorPlan(), resolved: resolved)

        #expect(input.placements.map(\.modelLabel) == [
            "placement 1 (\"MALM bed\")",
            "placement 2 (\"Kid's 'fun' bed\")",
        ])
        #expect(input.placementOrder == [first.id, second.id])
        #expect(input.settings == .default)
        #expect(input.placements[0].footprint.count == 4)
    }
}
