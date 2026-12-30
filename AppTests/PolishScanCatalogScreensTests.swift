import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Phase 7.1 audit of the scan and catalog screens: the pure texts they show and the
/// keyboard helper added to the shared building blocks.
@MainActor
@Suite("PolishScanCatalogScreens")
struct PolishScanCatalogScreensTests {
    @Test("catalog status text is singular for one item and plural otherwise")
    func catalogStatusCounts() {
        #expect(CatalogStatusText.itemCount(shown: 0, total: 0) == "0 items")
        #expect(CatalogStatusText.itemCount(shown: 1, total: 1) == "1 item")
        #expect(CatalogStatusText.itemCount(shown: 12, total: 12) == "12 items")
    }

    @Test("catalog status text shows both numbers while a search or filter hides items")
    func catalogStatusFiltered() {
        #expect(CatalogStatusText.itemCount(shown: 3, total: 12) == "3 of 12 items")
        #expect(CatalogStatusText.itemCount(shown: 0, total: 12) == "0 of 12 items")
    }

    @Test("catalog status text clamps negative and inconsistent counts")
    func catalogStatusClamps() {
        #expect(CatalogStatusText.itemCount(shown: -4, total: -1) == "0 items")
        #expect(CatalogStatusText.itemCount(shown: 5, total: 2) == "5 items")
    }

    @Test("the list status bar text follows the kind and the count")
    func listStatusText() {
        #expect(ScanListStatusText.text(count: 2, kind: .object) == "2 objects")
        #expect(ScanListStatusText.text(count: 1, kind: .room) == "1 room")
    }

    // A smoke test: it passes when the call returns. What `sendAction` reports without a
    // focused field depends on the host app's responder chain, so nothing is asserted.
    @Test("dismissing the keyboard without a focused field does not crash")
    func keyboardDismissalIsSafeWithoutResponder() {
        KeyboardDismissal.dismiss()
    }
}
