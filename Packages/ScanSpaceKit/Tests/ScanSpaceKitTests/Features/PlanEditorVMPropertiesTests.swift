import Foundation
import Testing
@testable import ScanSpaceKit

/// The property panel: rows, typed values and buttons.
@MainActor
@Suite("PlanEditorViewModel properties")
struct PlanEditorVMPropertiesTests {
    private typealias Fixture = PlanEditorVMFixture

    private let harness = PlanEditorVMHarness()

    // MARK: Rows

    @Test func aWallShowsLengthHeightAndThickness() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let properties = model.properties

        #expect(properties?.title == "Wall 1 of Living room")
        #expect(properties?.rows.map(\.field) == [.wallLength, .wallHeight, .wallThickness])
        #expect(properties?.rows.map(\.text) == ["400.0", "250.0", "10.0"])
        #expect(properties?.rows.map(\.unitSymbol) == ["cm", "cm", "cm"])
        #expect(properties?.canLock == true)
        #expect(properties?.isLocked == false)
        #expect(properties?.movingEnd == .end)
        #expect(properties?.canAddFeatures == true)
        #expect(properties?.canFlipSwing == false)
    }

    @Test func aDoorHasNoSillAndCanFlipItsSwing() {
        let model = harness.model(selecting: .feature(Fixture.doorRef))
        let properties = model.properties

        #expect(properties?.title == "Door in Wall 1 of Living room")
        #expect(properties?.rows.map(\.field) == [.featureWidth, .featureHeight, .featureOffset])
        #expect(properties?.rows.map(\.text) == ["90.0", "210.0", "50.0"])
        #expect(properties?.canFlipSwing == true)
        #expect(properties?.canLock == false)
        #expect(properties?.movingEnd == nil)
    }

    @Test func aWindowShowsItsSill() {
        let model = harness.model(selecting: .feature(Fixture.windowRef))
        #expect(model.properties?.rows.map(\.field)
            == [.featureWidth, .featureHeight, .featureSillHeight, .featureOffset])
        #expect(model.properties?.rows.map(\.text) == ["120.0", "140.0", "90.0", "100.0"])
        #expect(model.properties?.canFlipSwing == false)
    }

    @Test func aCornerHasNoFieldsAndCannotBeDeleted() {
        let model = harness.model(selecting: .corner(wallID: Fixture.wall1, end: .start))
        #expect(model.properties?.title == "Corner of Wall 1 of Living room")
        #expect(model.properties?.rows.isEmpty == true)
        #expect(model.properties?.canDelete == false)
    }

    @Test func textsFollowTheUnitAndTheLocale() {
        let model = harness.model(locale: Locale(identifier: "pt_PT"))
        model.select(.wall(Fixture.wall1))
        #expect(model.properties?.rows.first?.text == "400,0")

        harness.setUnit(.mm)
        model.refreshSettings()
        #expect(model.lengthUnit == .mm)
        #expect(model.properties?.rows.map(\.text) == ["4000", "2500", "100"])
        #expect(model.properties?.rows.first?.unitSymbol == "mm")
        #expect(model.dimensions.first?.text == "4000 mm")
        #expect(model.elements.first?.accessibilityLabel == "Wall 1 of Living room, 4000 mm")
    }

    @Test func everyWallAndFeatureHasAnElementAndEveryWallALength() {
        let model = harness.model()
        #expect(model.elements.count == 7)
        #expect(model.elements.last?.selection == .feature(Fixture.windowRef))
        #expect(model.elements.last?.accessibilityLabel == "Window in Wall 3 of Living room, 120.0 cm wide")
        #expect(model.dimensions.map(\.text) == ["400.0 cm", "300.0 cm", "400.0 cm", "300.0 cm", "300.0 cm"])
    }

    // MARK: Typed values

    @Test func aTypedLengthUsesTheMovingEndAndTheLock() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let first = model.setValue("350", for: .wallLength)
        #expect(model.statusMessage == "Wall 1 of Living room is now 350.0 cm long.")
        model.setMovingEnd(.start)
        model.setLock(true)
        let second = model.setValue("342,5", for: .wallLength)

        #expect(first)
        #expect(second)
        #expect(harness.engine.operations == [
            .wall(.setLength(wallID: Fixture.wall1, meters: 3.5, movingEnd: .end, lock: false)),
            .wall(.setLock(wallID: Fixture.wall1, isLocked: true)),
            .wall(.setLength(wallID: Fixture.wall1, meters: 3.425, movingEnd: .start, lock: true)),
        ])
        #expect(model.state.lock(forWall: Fixture.wall1)?.lengthMeters == Optional(3.425))
        #expect(model.properties?.rows.first?.text == "342.5")
        #expect(harness.committed.count == 3)
    }

    @Test func aFieldLeftWithoutAChangeIsNotAnEdit() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let same = model.setValue("400.0", for: .wallLength)
        let sameWithoutDigits = model.setValue(" 400 ", for: .wallLength)
        #expect(same)
        #expect(sameWithoutDigits)
        #expect(harness.engine.operations.isEmpty)
        #expect(!model.isChangedFromScan)
    }

    @Test(arguments: ["", "  ", "abc", "-5", "nan", "inf"])
    func aTextThatIsNotALengthIsRefused(text: String) {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let accepted = model.setValue(text, for: .wallLength)
        #expect(!accepted)
        #expect(model.errorMessage?.contains("centimetres") == true)
        #expect(harness.engine.operations.isEmpty)

        model.dismissError()
        #expect(model.errorMessage == nil)
    }

    @Test func aRefusedEditLeavesEverythingAsItWas() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let failure = PlanEditFailure.valueOutOfRange(.wallLength)
        harness.engine.refuse(with: failure)
        let accepted = model.setValue("99999", for: .wallLength)
        await harness.finish(model)

        #expect(!accepted)
        #expect(model.errorMessage == failure.message)
        #expect(model.state == PlanEditState(plan: Fixture.plan()))
        #expect(model.selection == .wall(Fixture.wall1))
        #expect(!model.canUndo)
        #expect(harness.committed.isEmpty)
        #expect(harness.edits.saveCount == 0)
        #expect(harness.edits.removeCount == 0)
        #expect(PerfVMSupport.spanCount(.planEditCommit, in: harness.monitor) == 0)
    }

    @Test func heightAndThicknessGoToTheWallOrToItsRoom() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("260", for: .wallHeight)
        model.appliesWallSizeToRoom = true
        // Wall 1 has this height already, the other walls of the room do not.
        model.setValue("260", for: .wallHeight)
        model.setValue("12", for: .wallThickness)

        let room = [Fixture.wall1, Fixture.wall2, Fixture.wall3, Fixture.wall4]
        #expect(harness.engine.operations == [
            .wall(.setHeight(wallIDs: [Fixture.wall1], meters: 2.6)),
            .wall(.setHeight(wallIDs: room, meters: 2.6)),
            .wall(.setThickness(wallIDs: room, meters: 0.12)),
        ])
        #expect(model.statusMessage == "All walls of Living room are now 12.0 cm thick.")
        #expect(model.state.plan.wall(id: Fixture.sharedWall)?.height == Optional(2.5))
    }

    @Test func aWallWithoutARoomIsChangedAlone() {
        let model = harness.model(selecting: .wall(Fixture.sharedWall))
        model.appliesWallSizeToRoom = true
        model.setValue("260", for: .wallHeight)
        #expect(harness.engine.operations == [.wall(.setHeight(wallIDs: [Fixture.sharedWall], meters: 2.6))])
    }

    @Test func featureFieldsBecomeFeatureOperations() throws {
        let model = harness.model(selecting: .feature(Fixture.windowRef))
        model.setValue("100", for: .featureWidth)
        model.setValue("130", for: .featureHeight)
        model.setValue("80", for: .featureSillHeight)
        #expect(harness.engine.operations == [
            .feature(.resize(Fixture.windowRef, width: 1, anchor: .center)),
            .feature(.setHeight(Fixture.windowRef, meters: 1.3)),
            .feature(.setSillHeight(Fixture.windowRef, meters: 0.8)),
        ])

        // The field is the distance to the nearer end; the window is 1 m wide now.
        let accepted = model.setValue("50", for: .featureOffset)
        #expect(accepted)
        guard case .feature(.move(let ref, let center))? = harness.engine.operations.last else {
            Issue.record("The window was not moved.")
            return
        }
        #expect(ref == Fixture.windowRef)
        #expect(Fixture.isClose(center, 1))
        #expect(model.properties?.rows.last?.text == "50.0")
    }

    @Test func aFieldThatDoesNotFitTheSelectionIsRefused() {
        let model = harness.model(selecting: .feature(Fixture.doorRef))
        let asWall = model.setValue("350", for: .wallLength)
        model.select(.wall(Fixture.wall1))
        let asFeature = model.setValue("80", for: .featureWidth)
        #expect(!asWall)
        #expect(!asFeature)
        #expect(model.errorMessage != nil)
        #expect(harness.engine.operations.isEmpty)
    }

    // MARK: Lock and swing

    @Test func theLockIsShownAndCanBeRemoved() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setLock(true)
        #expect(model.properties?.isLocked == true)
        #expect(model.properties?.rows.first?.accessibilityLabel == "Length, 400.0 centimetres, locked")
        #expect(model.elements.first?.isLocked == true)
        #expect(model.elements.first?.accessibilityLabel == "Wall 1 of Living room, 400.0 cm, length locked")
        #expect(model.dimensions.map(\.isLocked) == [true, false, false, false, false])
        #expect(model.isChangedFromScan)
        #expect(model.changes.isEmpty)

        model.setLock(false)
        #expect(model.properties?.isLocked == false)
        #expect(model.dimensions.first?.isLocked == false)
        #expect(!model.isChangedFromScan)
    }

    @Test func onlyADoorHasASwingToFlip() {
        let model = harness.model(selecting: .feature(Fixture.windowRef))
        model.flipDoorSwing(.side)
        #expect(model.errorMessage != nil)
        #expect(harness.engine.operations.isEmpty)

        model.select(.feature(Fixture.doorRef))
        model.flipDoorSwing(.hinge)
        #expect(harness.engine.operations == [.feature(.flipDoorSwing(doorID: Fixture.door, flip: .hinge))])
        #expect(model.state.plan.doors.first?.swing != nil)
    }

    @Test func anotherWallStartsWithItsEndAsTheMovingEnd() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setMovingEnd(.start)
        #expect(model.properties?.movingEnd == .start)
        model.select(.wall(Fixture.wall2))
        #expect(model.properties?.movingEnd == .end)
    }

    // MARK: Nudging

    @Test func aWallIsNudgedAlongItsNormalOnly() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        // Down on screen is wall 1's right side; the step along the wall has no effect.
        model.nudgeSelection(dx: 3, dz: 1)
        #expect(harness.engine.operations == [.wall(.moveAlongNormal(wallID: Fixture.wall1, meters: 0.05))])

        model.nudgeSelection(dx: 1, dz: 0)
        #expect(harness.engine.operations.count == 1)
        #expect(model.errorMessage == "Wall 1 of Living room can't move in this direction.")
    }

    @Test func aCornerIsNudgedFreelyAndAFeatureAlongItsWall() {
        let model = harness.model(selecting: .corner(wallID: Fixture.wall1, end: .end))
        model.nudgeSelection(dx: 1, dz: -1)
        guard case .wall(.moveCorner(_, let end, let position))? = harness.engine.operations.last else {
            Issue.record("The corner was not moved.")
            return
        }
        #expect(end == .end)
        #expect(Fixture.isClose(position, Fixture.point(4.05, -0.05)))

        // Wall 3 runs to the left, so one step to the left is a step along it.
        model.select(.feature(Fixture.windowRef))
        model.nudgeSelection(dx: -1, dz: 0)
        guard case .feature(.move(_, let center))? = harness.engine.operations.last else {
            Issue.record("The window was not moved.")
            return
        }
        #expect(Fixture.isClose(center, 1.65))
    }

    // MARK: Adding without tapping the plan

    @Test func featuresAreAddedAtTheFreePlaceNearestToTheMiddle() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.addFeatureToSelectedWall(.door)
        model.select(.wall(Fixture.wall1))
        model.addFeatureToSelectedWall(.door)

        var centers: [Double] = []
        for operation in harness.engine.operations {
            if case .feature(.add(_, _, _, let center, _, _, _)) = operation { centers.append(center) }
        }
        let last = centers.last ?? 0
        #expect(centers.count == 2)
        #expect(centers.first == Optional(2.0))
        // The first new door ends at 2.45 m; the place on its left is taken by the scan's door.
        #expect(Fixture.isClose(last, 2.9))
        #expect(model.state.plan.doors.count == 3)
    }

    @Test func aWallWithoutAFreePlaceIsRefused() {
        var plan = Fixture.plan()
        plan.walls[4].end = Fixture.point(6, 0.6)
        let model = harness.model(current: CurrentFloorPlan(scanned: plan))
        model.select(.wall(Fixture.sharedWall))
        model.addFeatureToSelectedWall(.door)
        #expect(model.errorMessage == "Shared wall 1 has no free place for a door 90.0 cm wide.")
        #expect(harness.engine.operations.isEmpty)
    }

    @Test func aPartitionRunsStraightAcrossTheRoom() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.addPartitionFromSelectedWall()
        #expect(harness.engine.operations == [
            .wall(.addWall(
                id: harness.newIDs[0],
                start: Fixture.point(2, 0),
                end: Fixture.point(2, 3),
                thickness: PlanFeatureDefaults.partitionThickness,
                height: 2.5,
                newRoomID: harness.newIDs[1]
            )),
        ])
        #expect(model.selection == .wall(harness.newIDs[0]))
    }

    @Test func aPartitionNeedsAWallWithARoom() {
        let model = harness.model(selecting: .wall(Fixture.sharedWall))
        model.addPartitionFromSelectedWall()
        #expect(model.errorMessage?.hasPrefix("Shared wall 1 belongs to no single room") == true)
        #expect(harness.engine.operations.isEmpty)
    }

    @Test func aPartitionStartsOnAnOutlineThatIsALittleOffTheWall() throws {
        let polygon = [Fixture.point(0, 0.04), Fixture.point(4, 0.04), Fixture.point(4, 3), Fixture.point(0, 3)]
        let room = FloorPlan.Room(id: Fixture.room, name: "Living room", polygon: polygon)
        let wall = try #require(Fixture.plan().wall(id: Fixture.wall1))
        let line = try #require(PlanEditPlacement.partitionLine(from: wall, across: room))
        #expect(Fixture.isClose(line.start, Fixture.point(2, 0.04)))
        #expect(Fixture.isClose(line.end, Fixture.point(2, 3)))
    }

    // MARK: With the real engine

    @Test func theRealEngineSetsAHeightAndAddsAWindow() {
        let model = harness.model(engine: PlanEditEngine())
        model.select(.wall(Fixture.wall1))
        let accepted = model.setValue("260", for: .wallHeight)
        #expect(accepted)
        #expect(model.state.plan == Fixture.editedPlan())
        #expect(model.changes.correctedWallIDs == [Fixture.wall1])

        model.setTool(.addWindow)
        let added = model.tap(atPlanPoint: Fixture.point(3, 0), tolerance: 0.1)
        #expect(added)
        #expect(model.state.plan.windows.count == 2)
        #expect(model.changes.newFeatures.map(\.id) == [harness.newIDs[0]])
    }

    @Test func theRealEngineRefusesADoorOnTopOfAnother() {
        let model = harness.model(engine: PlanEditEngine())
        model.setTool(.addDoor)
        let added = model.tap(atPlanPoint: Fixture.point(1, 0), tolerance: 0.1)
        #expect(!added)
        #expect(model.errorMessage?.contains("overlap") == true)
        #expect(model.tool == .addDoor)
        #expect(model.state.plan == Fixture.plan())
    }
}

@Suite("PlanEditFieldFormat")
struct PlanEditorVMFieldFormatTests {
    private let english = Locale(identifier: "en_US")
    private let portuguese = Locale(identifier: "pt_PT")

    @Test func formatsInTheUnitWithoutGrouping() {
        #expect(PlanEditFieldFormat.text(meters: 3.42, unit: .cm, locale: english) == "342.0")
        #expect(PlanEditFieldFormat.text(meters: 3.42, unit: .cm, locale: portuguese) == "342,0")
        #expect(PlanEditFieldFormat.text(meters: 12.3456, unit: .cm, locale: portuguese) == "1234,6")
        #expect(PlanEditFieldFormat.text(meters: 12.3456, unit: .mm, locale: english) == "12346")
    }

    @Test func noiseBelowZeroIsZero() {
        #expect(PlanEditFieldFormat.text(meters: -1e-12, unit: .cm, locale: english) == "0.0")
        #expect(PlanEditFieldFormat.text(meters: .nan, unit: .cm, locale: english) == FinishNumberFormat.placeholder)
    }

    @Test(arguments: LengthUnit.allCases)
    func textParsesBack(unit: LengthUnit) {
        for locale in [english, portuguese] {
            for meters in [0.0, 0.123, 0.9, 3.42, 12.345] {
                let text = PlanEditFieldFormat.text(meters: meters, unit: unit, locale: locale)
                guard case .meters(let parsed) = PlanEditFieldFormat.parse(text, unit: unit) else {
                    Issue.record("\(text) was not parsed.")
                    continue
                }
                #expect(abs(parsed - meters) < 1e-9)
            }
        }
    }

    @Test func bothSeparatorsAreAccepted() {
        #expect(PlanEditFieldFormat.parse("342.5", unit: .cm) == .meters(3.425))
        #expect(PlanEditFieldFormat.parse("342,5", unit: .cm) == .meters(3.425))
        #expect(PlanEditFieldFormat.parse(" ", unit: .cm) == .empty)
        #expect(PlanEditFieldFormat.parse("12x", unit: .cm) == .notANumber)
    }

    @Test func messagesNameTheFieldAndGiveAnExample() {
        let empty = PlanEditFieldFormat.message(for: .empty, field: .wallLength, unit: .cm, locale: portuguese)
        #expect(empty == "Length is empty. Enter a number in centimetres, for example 342,5.")
        let wrong = PlanEditFieldFormat.message(for: .notANumber, field: .featureWidth, unit: .mm, locale: english)
        #expect(wrong == "Width is not a number. Enter a number in millimetres, for example 3425.")
        let fine = PlanEditFieldFormat.message(for: .meters(1), field: .wallLength, unit: .cm, locale: english)
        #expect(fine == nil)
    }
}
