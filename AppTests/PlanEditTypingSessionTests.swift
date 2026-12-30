import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// The property panel's typed texts: when they are applied, kept and dropped.
@MainActor
@Suite("Edit Plan typing")
struct PlanEditTypingSessionTests {
    private let wall = PlanEditSelection.wall(UUID())
    private let otherWall = PlanEditSelection.wall(UUID())

    @Test("a field shows the model's text until something else is typed")
    func shownText() {
        let session = PlanEditTypingSession()
        #expect(session.text(for: .wallLength, shown: "400.0") == "400.0")

        session.type("350", for: .wallLength, shown: "400.0", selection: wall)
        #expect(session.text(for: .wallLength, shown: "400.0") == "350")
        #expect(session.text(for: .wallHeight, shown: "250.0") == "250.0")

        session.type("400.0", for: .wallLength, shown: "400.0", selection: wall)
        #expect(session.text(for: .wallLength, shown: "410.0") == "410.0")
    }

    @Test("an accepted value is applied once and the field shows the model again")
    func accepted() {
        let session = PlanEditTypingSession()
        var applied: [String] = []
        session.type("350", for: .wallLength, shown: "400.0", selection: wall)

        let first = session.commit(.wallLength, selection: wall) { text in
            applied.append(text)
            return nil
        }
        let second = session.commit(.wallLength, selection: wall) { text in
            applied.append(text)
            return nil
        }

        #expect(first)
        #expect(second)
        #expect(applied == ["350"])
        #expect(session.text(for: .wallLength, shown: "350.0") == "350.0")
        #expect(session.refusal(for: .wallLength) == nil)
    }

    @Test("a refused value stays with its reason and is not asked twice")
    func refused() {
        let session = PlanEditTypingSession()
        var attempts = 0
        session.type("1", for: .wallLength, shown: "400.0", selection: wall)

        for _ in 0..<2 {
            let isApplied = session.commit(.wallLength, selection: wall) { _ in
                attempts += 1
                return "Too short."
            }
            #expect(!isApplied)
        }
        #expect(attempts == 1)
        #expect(session.text(for: .wallLength, shown: "400.0") == "1")
        #expect(session.refusal(for: .wallLength) == "Too short.")

        // Coming back to the field asks again when it is left: the reason may be gone.
        session.focus(.wallLength)
        let isApplied = session.commit(.wallLength, selection: wall) { _ in
            attempts += 1
            return nil
        }
        #expect(isApplied)
        #expect(attempts == 2)
        #expect(session.refusal(for: .wallLength) == nil)
    }

    @Test("typing again takes the reason away")
    func typingClearsRefusal() {
        let session = PlanEditTypingSession()
        session.type("1", for: .wallLength, shown: "400.0", selection: wall)
        session.commit(.wallLength, selection: wall) { _ in "Too short." }

        session.type("12", for: .wallLength, shown: "400.0", selection: wall)

        #expect(session.refusal(for: .wallLength) == nil)
    }

    @Test("an emptied field goes back to the model's value", arguments: ["", "  "])
    func blank(text: String) {
        let session = PlanEditTypingSession()
        var attempts = 0
        session.type(text, for: .wallLength, shown: "400.0", selection: wall)

        let isApplied = session.commit(.wallLength, selection: wall) { _ in
            attempts += 1
            return nil
        }

        #expect(isApplied)
        #expect(attempts == 0)
        #expect(session.text(for: .wallLength, shown: "400.0") == "400.0")
    }

    @Test("a value never goes to another element than the one it was typed for")
    func otherSelection() {
        let session = PlanEditTypingSession()
        var attempts = 0
        session.type("350", for: .wallLength, shown: "400.0", selection: wall)

        session.commit(.wallLength, selection: otherWall) { _ in
            attempts += 1
            return nil
        }

        #expect(attempts == 0)
        #expect(session.text(for: .wallLength, shown: "300.0") == "300.0")
    }

    @Test("a new selection forgets the texts; the same one keeps them")
    func selectionChange() {
        let session = PlanEditTypingSession()
        session.type("350", for: .wallLength, shown: "400.0", selection: wall)

        session.selectionDidChange(to: wall)
        #expect(session.text(for: .wallLength, shown: "400.0") == "350")

        session.selectionDidChange(to: otherWall)
        #expect(session.text(for: .wallLength, shown: "400.0") == "400.0")
    }

    @Test("the session is active while a field has the keyboard")
    func focus() {
        let session = PlanEditTypingSession()
        #expect(!session.isActive)
        session.focus(.wallHeight)
        #expect(session.isActive)
        session.reset()
        #expect(!session.isActive)
    }
}

/// The typing session together with a real `PlanEditorViewModel`: a typed value is applied
/// before the selection or the plan changes, and a refused value stops the command once.
@MainActor
@Suite("Edit Plan typing with the model")
struct PlanEditTypingModelTests {
    private let wallID = UUID()

    /// A 4 x 3 m room with its first wall selected. Lengths are typed in centimetres (the
    /// default of the settings).
    private func makeModel() -> PlanEditorViewModel {
        let roomID = UUID()
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3),
        ]
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(id: roomID, name: "Studio", polygon: corners)],
            walls: (0..<4).map { index in
                FloorPlan.Wall(
                    id: index == 0 ? wallID : UUID(),
                    roomID: roomID,
                    start: corners[index],
                    end: corners[(index + 1) % 4],
                    thickness: 0.1,
                    height: 2.5
                )
            }
        )
        // The same arguments as `RoomDetailScreen` passes (see the NOTE at the top). The scan
        // is not in the store: nothing here depends on `meta.json`.
        let root = URL.temporaryDirectory.appending(path: "ScanSpaceTypingTests-\(UUID().uuidString)")
        let model = PlanEditorViewModel(
            scan: ScanMeta(id: UUID(), kind: .room, name: "Studio", createdAt: .now),
            current: CurrentFloorPlan(scanned: plan, edit: nil, notice: nil),
            store: ScanStore(rootURL: root),
            planEditStore: InMemoryPlanEditStore(),
            settingsStore: InMemorySettingsStore(),
            locale: Locale(identifier: "en_US_POSIX"),
            onPlanCommitted: { _ in },
            onFinishChanges: { _ in },
            onScanChanged: { _ in }
        )
        model.select(.wall(wallID))
        return model
    }

    private func wallLength(in model: PlanEditorViewModel) -> Double? {
        model.state.plan.wall(id: wallID)?.length
    }

    /// Writes what the test edited, so no save timer outlives the test.
    private func settle(_ model: PlanEditorViewModel) async {
        model.flush()
        await model.waitForPendingWrites()
    }

    @Test("a typed value is applied before the command runs")
    func runAppliesTheTypedValueFirst() async {
        let model = makeModel()
        let session = PlanEditTypingSession()
        session.focus(.wallLength)
        session.type("350", for: .wallLength, shown: "400.0", selection: model.selection)

        var commandCount = 0
        var lengthInCommand: Double?
        var wasTypingInCommand = true
        session.run(in: model) {
            commandCount += 1
            lengthInCommand = wallLength(in: model)
            wasTypingInCommand = session.isActive
        }

        #expect(commandCount == 1)
        #expect(lengthInCommand.map { abs($0 - 3.5) < 1e-6 } == true)
        #expect(!wasTypingInCommand)
        #expect(session.focusedField == nil)
        #expect(session.refusal(for: .wallLength) == nil)
        // The field shows the model's text again.
        #expect(session.text(for: .wallLength, shown: "350.0") == "350.0")
        await settle(model)
    }

    @Test("a refused value stops the command once; the next try goes on")
    func runStopsAtARefusedValue() async {
        let model = makeModel()
        let before = model.state
        let session = PlanEditTypingSession()
        session.focus(.wallLength)
        session.type("abc", for: .wallLength, shown: "400.0", selection: model.selection)

        var commandCount = 0
        session.run(in: model) { commandCount += 1 }

        #expect(commandCount == 0)
        #expect(session.refusal(for: .wallLength) != nil)
        #expect(session.text(for: .wallLength, shown: "400.0") == "abc")
        #expect(session.focusedField == nil)
        #expect(model.state == before)

        session.run(in: model) { commandCount += 1 }

        #expect(commandCount == 1)
        #expect(model.state == before)
        await settle(model)
    }

    @Test("finishing applies the typed value and puts the keyboard away")
    func finishAppliesTheTypedValue() async {
        let model = makeModel()
        let session = PlanEditTypingSession()
        #expect(session.finish(in: model), "Nothing is typed: nothing to refuse")

        session.focus(.wallLength)
        session.type("350", for: .wallLength, shown: "400.0", selection: model.selection)
        let isApplied = session.finish(in: model)

        #expect(isApplied)
        #expect(!session.isActive)
        #expect(wallLength(in: model).map { abs($0 - 3.5) < 1e-6 } == true)
        await settle(model)
    }
}
