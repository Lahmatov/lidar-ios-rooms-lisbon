import CoreGraphics
import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced
// (`FloorPlan.empty`, `LengthUnit`, `RotationSnap`, `LayoutProposalOutcome.Termination`,
// `PerformanceMonitor.shared` through the loader's default).
import ScanSpaceKit
@testable import ScanSpace

/// The pure parts of the Phase 7 room and assistant screens: the 2D plan's layout key,
/// cache and loader, the memoised dimension texts, the row models and the texts.
@MainActor
@Suite("RoomAssistantScreens")
struct RoomAssistantScreensTests {
    private static let posix = Locale(identifier: "en_US_POSIX")

    private func key(
        width: CGFloat = 320,
        height: CGFloat = 240,
        unit: LengthUnit = .cm,
        showsObjects: Bool = true
    ) -> PlanLayoutKey {
        PlanLayoutKey(
            plan: .empty,
            size: CGSize(width: width, height: height),
            unit: unit,
            locale: Self.posix,
            showsObjects: showsObjects,
            padding: 24,
            minimumLabelLength: 0.4,
            labelGap: 6
        )
    }

    // MARK: PlanLayoutKey

    @Test("the size is bucketed to whole points, so sub-point wobble keeps the key")
    func keyBucketsSize() {
        let settled = key(width: 320.2, height: 240.9)
        let wobbled = key(width: 320.7, height: 240.1)
        #expect(settled.size == CGSize(width: 320, height: 240))
        #expect(settled == wobbled)
        #expect(settled.hashValue == wobbled.hashValue)
        #expect(key(width: 321) != settled)
    }

    @Test("negative and non-finite sides become zero and are not drawable")
    func keyRejectsBadSizes() {
        #expect(PlanLayoutKey.bucketedSize(CGSize(width: -5, height: CGFloat.nan)) == .zero)
        #expect(PlanLayoutKey.bucketedSize(CGSize(width: CGFloat.infinity, height: 10)) == CGSize(width: 0, height: 10))
        #expect(!key(width: 0, height: 0).isDrawable)
        #expect(!key(width: 0.9, height: 400).isDrawable)
        #expect(key(width: 1, height: 1).isDrawable)
    }

    @Test("unit and object visibility are part of the key")
    func keyIncludesInputs() {
        #expect(key(unit: .cm) != key(unit: .mm))
        #expect(key(showsObjects: true) != key(showsObjects: false))
    }

    // MARK: PlanLayoutCache

    @Test("the layout cache keeps at most its count limit, dropping the oldest")
    func cacheIsBounded() {
        let cache = PlanLayoutCache(countLimit: 2)
        let first = key(width: 100)
        let second = key(width: 200)
        let third = key(width: 300)
        cache.insert(first.makeLayout(), for: first)
        cache.insert(second.makeLayout(), for: second)
        cache.insert(third.makeLayout(), for: third)
        #expect(cache.count == 2)
        #expect(cache.peek(first) == nil)
        #expect(cache.peek(second) != nil)
        #expect(cache.peek(third) != nil)
        cache.removeAll()
        #expect(cache.count == 0)
    }

    // MARK: PlanLayoutLoader

    @Test("a layout is made once per key and found in the cache afterwards")
    func loaderMakesOnce() async {
        let cache = PlanLayoutCache(countLimit: 4)
        let loader = PlanLayoutLoader(cache: cache)
        let planKey = key()

        await loader.load(planKey)
        await loader.load(planKey)

        #expect(loader.madeCount == 1)
        #expect(loader.current?.key == planKey)
        #expect(loader.current?.layout == planKey.makeLayout())

        let second = PlanLayoutLoader(cache: cache)
        await second.load(planKey)
        #expect(second.madeCount == 0)
        #expect(second.current?.key == planKey)
    }

    @Test("a zero size is never laid out")
    func loaderSkipsUndrawableKeys() async {
        let loader = PlanLayoutLoader(cache: PlanLayoutCache())
        await loader.load(key(width: 0, height: 0))
        #expect(loader.madeCount == 0)
        #expect(loader.current == nil)
    }

    @Test("while a new size is pending, the last layout stays on screen")
    func loaderShowsStaleLayout() async {
        let loader = PlanLayoutLoader(cache: PlanLayoutCache())
        let small = key(width: 200)
        let large = key(width: 400)
        #expect(loader.displayed(for: small) == nil)

        await loader.load(small)

        #expect(loader.displayed(for: small)?.key == small)
        #expect(loader.displayed(for: large)?.key == small)
    }

    @Test("a cached key is displayed at once, before any load")
    func loaderDisplaysCachedKey() {
        let cache = PlanLayoutCache()
        let planKey = key()
        cache.insert(planKey.makeLayout(), for: planKey)
        let loader = PlanLayoutLoader(cache: cache)
        #expect(loader.displayed(for: planKey)?.key == planKey)
        #expect(loader.madeCount == 0)
    }

    // MARK: PlanDimensionTextMemo

    @Test("dimension texts match LengthUnit.format", arguments: [0.4567, 1.0, 0.001, 3.2541, 0])
    func memoMatchesFormat(meters: Double) {
        let memo = PlanDimensionTextMemo()
        for unit in LengthUnit.allCases {
            #expect(memo.text(forMeters: meters, unit: unit, locale: Self.posix)
                == unit.format(meters: meters, locale: Self.posix))
        }
    }

    @Test("distances within one display step are formatted once")
    func memoFormatsOncePerStep() {
        let memo = PlanDimensionTextMemo()
        let first = memo.text(forMeters: 0.45671, unit: .cm, locale: Self.posix)
        let second = memo.text(forMeters: 0.45674, unit: .cm, locale: Self.posix)
        #expect(first == "45.7 cm")
        #expect(second == first)
        #expect(memo.formatCount == 1)
        _ = memo.text(forMeters: 0.4581, unit: .cm, locale: Self.posix)
        #expect(memo.formatCount == 2)
    }

    @Test("non-finite and huge distances are formatted directly, never trapping")
    func memoHandlesExtremes() {
        let memo = PlanDimensionTextMemo()
        #expect(PlanDimensionTextMemo.steps(forMeters: .infinity, unit: .mm) == nil)
        #expect(PlanDimensionTextMemo.steps(forMeters: .nan, unit: .cm) == nil)
        #expect(PlanDimensionTextMemo.steps(forMeters: 1e13, unit: .mm) == nil)
        let text = memo.text(forMeters: .infinity, unit: .mm, locale: Self.posix)
        #expect(text == LengthUnit.mm.format(meters: .infinity, locale: Self.posix))
        #expect(memo.formatCount == 1)
    }

    @Test("steps round-trip to the displayed value")
    func memoStepsRoundTrip() {
        #expect(PlanDimensionTextMemo.stepsPerMeter(.cm) == 1000)
        #expect(PlanDimensionTextMemo.stepsPerMeter(.mm) == 1000)
        #expect(PlanDimensionTextMemo.steps(forMeters: 0.4567, unit: .cm) == 457)
        #expect(PlanDimensionTextMemo.meters(forSteps: 457, unit: .cm) == 0.457)
    }

    // MARK: Room detail rows and texts

    @Test("placed furniture rows keep the first row of a repeated id")
    func placedRowsAreUnique() {
        let shared = UUID()
        let other = UUID()
        let rows = [
            placedRow(id: shared, name: "Sofa"),
            placedRow(id: other, name: "Chair"),
            placedRow(id: shared, name: "Sofa copy"),
        ]
        let unique = PlacedFurnitureRowModel.unique(rows)
        #expect(unique.map(\.name) == ["Sofa", "Chair"])
        #expect(PlacedFurnitureRowModel.unique([]).isEmpty)
        #expect(PlacedFurnitureRowModel.lockedIDs(in: nil).isEmpty)
    }

    @Test("layout manager rows: one per exact name, current matched without case")
    func layoutManagerRows() {
        let rows = LayoutManagerRow.rows(names: ["Main", "Cosy", "Main", "cosy"], currentName: "COSY")
        #expect(rows.map(\.name) == ["Main", "Cosy", "cosy"])
        #expect(rows.map(\.isCurrent) == [false, true, true])
        #expect(Set(rows.map(\.id)).count == rows.count)
        #expect(LayoutManagerRow.rows(names: [], currentName: nil).isEmpty)
        #expect(LayoutManagerRow.rows(names: ["A"], currentName: nil).map(\.isCurrent) == [false])
    }

    @Test("rotation snap buttons keep their spoken titles")
    func snapSpokenTitles() {
        #expect(RotationSnap.allCases.map(LayoutControlsText.spokenTitle(of:))
            == ["Free rotation", "Snap to 15 degrees", "Snap to 90 degrees"])
    }

    @Test("problems line and detected subtitle texts")
    func roomDetailTexts() {
        #expect(RoomDetailText.problemsText(count: 1, first: "Sofa blocks a door") == "Sofa blocks a door")
        #expect(RoomDetailText.problemsText(count: 3, first: "Sofa blocks a door")
            == "3 problems. Sofa blocks a door")
        #expect(RoomDetailText.detectedSubtitle(sizeText: "80 × 200 cm", roomName: "Bedroom")
            == "80 × 200 cm · Bedroom")
        #expect(RoomDetailText.detectedSubtitle(sizeText: "80 × 200 cm", roomName: nil) == "80 × 200 cm")
        #expect(RoomProblemsSummary(report: nil) == nil)
    }

    // MARK: Assistant

    @Test("proposal review texts")
    func proposalTexts() {
        #expect(ProposalReview.headerText(count: 0) == "No problems found")
        #expect(ProposalReview.headerText(count: 1) == "1 problem remains")
        #expect(ProposalReview.headerText(count: 4) == "4 problems remain")
        #expect(ProposalReview.countText(1) == "1 item")
        #expect(ProposalReview.countText(0) == "0 items")
        #expect(ProposalReview.unpricedText(count: 0) == nil)
        #expect(ProposalReview.unpricedText(count: 1) == "1 item has no price.")
        #expect(ProposalReview.unpricedText(count: 2) == "2 items have no price.")
        #expect(ProposalReview.planSummary(items: 3, problems: 0)
            == "3 items, no problems. The list of problems is below.")
        #expect(ProposalReview.planSummary(items: 1, problems: 1)
            == "1 item, 1 problem. The list of problems is below.")
    }

    @Test("rounds text per termination")
    func roundsTexts() {
        #expect(ProposalReview.roundsText(tries: 1, termination: .valid) == "Checked after 1 try.")
        #expect(ProposalReview.roundsText(tries: 3, termination: .roundLimitReached)
            == "Claude used all 3 tries and this is the best result.")
    }

    @Test("the assistant window is titled with the room name")
    func assistantWindowTitle() {
        #expect(AssistantSheetText.windowTitle(scanName: "Living room") == "Living room - AI assistant")
        #expect(AssistantSheetText.windowTitle(scanName: "  Studio \n") == "Studio - AI assistant")
        #expect(AssistantSheetText.windowTitle(scanName: "   ") == "AI assistant")
        #expect(AssistantSheetText.windowTitle(scanName: "") == "AI assistant")
    }

    // MARK: Helpers

    private func placedRow(id: UUID, name: String) -> PlacedFurnitureRowModel {
        PlacedFurnitureRowModel(
            id: id,
            name: name,
            detail: "",
            isMissing: false,
            isLocked: false,
            isSelected: false,
            accessibilityLabel: name
        )
    }
}
