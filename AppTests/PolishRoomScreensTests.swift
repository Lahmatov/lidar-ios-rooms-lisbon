import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Phase 7.1 audit of the room detail, 2D editor and assistant screens: the texts of the
/// draft restore prompt and the cache behaviour on a memory warning.
@MainActor
@Suite("PolishRoomScreens")
struct PolishRoomScreensTests {
    // MARK: Restore prompt

    @Test("the restore prompt has the agreed title and buttons")
    func restorePromptWording() {
        #expect(RoomDetailText.restoreDraftTitle == "Restore unsaved AI proposal?")
        #expect(RoomDetailText.restoreDraftRestoreTitle == "Restore")
        #expect(RoomDetailText.restoreDraftDiscardTitle == "Discard")
    }

    @Test("the restore message names the item count, singular and plural")
    func restoreMessageCounts() {
        #expect(RoomDetailText.restoreDraftMessage(itemCount: 1)
            == "ScanSpace kept a proposal with 1 item that was not saved.")
        #expect(RoomDetailText.restoreDraftMessage(itemCount: 2)
            == "ScanSpace kept a proposal with 2 items that was not saved.")
        #expect(RoomDetailText.restoreDraftMessage(itemCount: 12)
            == "ScanSpace kept a proposal with 12 items that was not saved.")
    }

    @Test("the restore message never shows a negative count")
    func restoreMessageClamps() {
        #expect(RoomDetailText.restoreDraftMessage(itemCount: 0)
            == "ScanSpace kept a proposal with 0 items that was not saved.")
        #expect(RoomDetailText.restoreDraftMessage(itemCount: -3)
            == "ScanSpace kept a proposal with 0 items that was not saved.")
    }

    @Test("the restore announcement follows the result")
    func restoreAnnouncements() {
        #expect(RoomDetailText.restoreDraftAnnouncement(restored: true, itemCount: 1)
            == "AI proposal restored with 1 item. Save it or discard it.")
        #expect(RoomDetailText.restoreDraftAnnouncement(restored: true, itemCount: 5)
            == "AI proposal restored with 5 items. Save it or discard it.")
        #expect(RoomDetailText.restoreDraftAnnouncement(restored: false, itemCount: 5)
            == "The proposal could not be restored.")
    }

    // MARK: Memory warning

    @Test("a memory warning empties the plan caches")
    func memoryWarningEmptiesCaches() {
        let symbols = PlanSymbolCache(capacity: 4)
        let layouts = PlanLayoutCache(countLimit: 2)
        let key = PolishPlanKeys.key()
        layouts.insert(PolishPlanKeys.layout(for: key), for: key)
        _ = symbols.symbol(for: PolishPlanKeys.request())
        #expect(symbols.count == 1)
        #expect(layouts.count == 1)

        PlanCacheMemoryPressure.release(symbols: symbols, layouts: layouts)

        #expect(symbols.count == 0)
        #expect(layouts.count == 0)
    }
}

/// Small plan values for the cache test.
@MainActor
private enum PolishPlanKeys {
    static func key() -> PlanLayoutKey {
        let size = CGSize(width: 100, height: 100)
        return PlanLayoutKey(
            plan: .empty,
            size: size,
            unit: .cm,
            locale: Locale(identifier: "en_US_POSIX"),
            showsObjects: true,
            padding: 8,
            minimumLabelLength: 40,
            labelGap: 4
        )
    }

    static func layout(for key: PlanLayoutKey) -> PlanLayout {
        key.makeLayout()
    }

    static func request() -> ParametricModelRequest {
        ParametricModelRequest(category: .sofa, name: "Polish sofa", widthCm: 200, depthCm: 90, heightCm: 80)
    }
}
