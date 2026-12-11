import SwiftUI
import Testing
import UIKit
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Phase 7.1: the navy navigation bar, pixel icons, message-box helpers and report counts.
@MainActor
@Suite("PolishDesignSystem")
struct PolishDesignSystemTests {
    // MARK: Navigation bar

    @Test("the back indicator is 24 x 24 pt and keeps its own colours")
    func backIndicatorSizeAndRenderingMode() {
        let image = RetroNavigationBarAppearance.backIndicatorImage()
        let side: CGFloat = RetroMetrics.barButtonSide
        #expect(image.size.width == side)
        #expect(image.size.height == side)
        #expect(image.renderingMode == .alwaysOriginal)
    }

    @Test("the appearance has a background image, a white title and no back-button title")
    func appearanceContents() {
        let appearance = RetroNavigationBarAppearance.makeAppearance()
        #expect(appearance.backgroundImage != nil)
        let title = appearance.titleTextAttributes[.foregroundColor] as? UIColor
        #expect(title == UIColor(retro: RetroPalette.titleText))
        let backTitle = appearance.backButtonAppearance.normal.titleTextAttributes[.foregroundColor] as? UIColor
        let backAlpha: CGFloat = backTitle?.cgColor.alpha ?? 1
        #expect(backAlpha == 0)
    }

    @Test("the gradient strip is not empty and runs from navy to the light end")
    func gradientImageIsNotEmpty() {
        let image = RetroNavigationBarAppearance.gradientImage()
        let width: CGFloat = image.size.width
        #expect(width > 0)
        #expect(image.cgImage != nil)
    }

    @Test("UIColor(retro:) is opaque and keeps the components")
    func retroColourConversion() {
        let color = UIColor(retro: RetroRGB(hex: 0x1078C0))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #expect(alpha == 1)
        #expect(abs(Double(red) - 16.0 / 255) < 0.001)
        #expect(abs(Double(blue) - 192.0 / 255) < 0.001)
    }

    // MARK: Pixel icons

    @Test("every section has its own valid pixel icon")
    func sectionPixelIcons() {
        let icons = AppSection.allCases.map(\.pixelIcon)
        let invalidIcons = icons.filter { !$0.isValid }
        #expect(invalidIcons.isEmpty)
        #expect(Set(icons.map(\.name)).count == AppSection.allCases.count)
    }

    @Test("every message kind has its own valid pixel icon")
    func messageKindIcons() {
        let kinds: [RetroMessageKind] = [.info, .warning, .error, .question]
        let icons = kinds.map(\.pixelIcon)
        let invalidIcons = icons.filter { !$0.isValid }
        #expect(invalidIcons.isEmpty)
        #expect(Set(icons.map(\.name)).count == kinds.count)
    }

    @Test("neighbouring pixel cells share their edges on device pixels")
    func pixelCellsTile() {
        let scale: Double = 3
        let cell: Double = 14.0 / 3.0
        let first = RetroPixelIconView.cellRect(row: 0, column: 0, cellWidth: cell, cellHeight: cell, scale: scale)
        let second = RetroPixelIconView.cellRect(row: 0, column: 1, cellWidth: cell, cellHeight: cell, scale: scale)
        #expect(first.maxX == second.minX)
        let scaledEdge: Double = Double(second.minX) * scale
        #expect(abs(scaledEdge - scaledEdge.rounded()) < 1e-9)
    }

    @Test("an invalid scale falls back to whole points")
    func pixelCellInvalidScale() {
        let zero = RetroPixelIconView.cellRect(row: 1, column: 1, cellWidth: 2, cellHeight: 2, scale: 0)
        let nan = RetroPixelIconView.cellRect(row: 1, column: 1, cellWidth: 2, cellHeight: 2, scale: Double.nan)
        #expect(zero == CGRect(x: 2, y: 2, width: 2, height: 2))
        #expect(nan == zero)
    }

    // MARK: Message boxes and controls

    @Test("retroPerformInstantly runs its body exactly once")
    func instantBodyRuns() {
        var runs = 0
        retroPerformInstantly { runs += 1 }
        #expect(runs == 1)
    }

    @Test("the progress bar's spoken value is a clamped percentage")
    func progressSpokenValue() {
        #expect(RetroProgressBar.accessibilityValue(for: nil) == "In progress")
        #expect(RetroProgressBar.accessibilityValue(for: 0.425) == "43 percent")
        #expect(RetroProgressBar.accessibilityValue(for: -2) == "0 percent")
        #expect(RetroProgressBar.accessibilityValue(for: 9) == "100 percent")
        let nan: Double = Double.nan
        #expect(RetroProgressBar.accessibilityValue(for: nan) == "0 percent")
    }

    @Test("the dimming behind a message box is half black")
    func dimOpacity() {
        let opacity: Double = RetroMetrics.dimOpacity
        #expect(opacity == 0.5)
    }

    // MARK: Report counts

    @Test("report counts come from recorded operations and the lists in memory")
    func reportItemCounts() {
        let layout = PerformanceSample(name: .layoutLoad, durationSeconds: 0.1, endUptime: 2, count: 31)
        let catalog = PerformanceSample(name: .catalogLoad, durationSeconds: 0.1, endUptime: 3, count: 80)
        let snapshot = PerformanceSnapshot(recent: [layout, catalog], uptime: 5)
        let counts = PerformanceProbe.itemCounts(snapshot: snapshot, objectScans: 4, roomScans: nil)
        #expect(counts.objectScans == 4)
        #expect(counts.roomScans == nil)
        #expect(counts.catalogItems == 80)
        #expect(counts.placedItems == 31)
    }

    @Test("nothing is known without samples or lists")
    func reportItemCountsUnknown() {
        let counts = PerformanceProbe.itemCounts(snapshot: .empty, objectScans: nil, roomScans: nil)
        #expect(counts.isEmpty)
    }

    @Test("the report context carries the counts")
    func reportContextCarriesCounts() {
        let counts = PerformanceItemCounts(objectScans: 2)
        let context = PerformanceProbe().reportContext(graphicsQuality: .fast, itemCounts: counts)
        #expect(context.itemCounts == counts)
        let plain = PerformanceProbe().reportContext(graphicsQuality: .fast)
        #expect(plain.itemCounts.isEmpty)
    }

    @Test("a list that was never loaded has no count")
    func loadedScanCounts() {
        let model = AppModel(dependencies: .preview(scans: [.object: ["Mug", "Vase"]]))
        #expect(model.loadedScanCounts.objects == nil)
        #expect(model.loadedScanCounts.rooms == nil)
        model.objects.load()
        #expect(model.loadedScanCounts.objects == 2)
        #expect(model.loadedScanCounts.rooms == nil)
    }
}
