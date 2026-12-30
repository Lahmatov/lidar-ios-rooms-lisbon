import Foundation
import Observation

/// Drives the estimate screen (Phase 8): measures the plan, makes the bill off the main
/// actor and holds the rows to show.
@MainActor
@Observable
public final class FinishEstimateViewModel {
    public enum State: Equatable, Sendable {
        case loading
        case ready
    }

    public enum Tab: Hashable, CaseIterable, Sendable {
        case byRoom
        case shoppingList
    }

    public typealias Measure = @Sendable (FloorPlan, SurfaceMeasureOptions) -> PlanSurfaceReport
    public typealias MakeBill = @Sendable (FinishesDocument, PlanSurfaceReport, [FurnitureCostInput]) -> BillOfQuantities

    public var tab: Tab = .byRoom
    /// Whether the layout's furniture is part of the estimate. Not persisted; call
    /// `build()` after changing it.
    public var includesFurniture = false
    public private(set) var state: State = .loading
    public private(set) var content: FinishEstimateContent = .empty
    /// The snapshot the export buttons work from; `nil` until the first build finished.
    public private(set) var exportInput: EstimateExportInput?

    /// There is furniture to offer.
    public var offersFurniture: Bool { !furniture.isEmpty }

    @ObservationIgnored private let scanName: String
    @ObservationIgnored private let plan: FloorPlan
    /// The scan, when `plan` is an edited plan; `nil` otherwise.
    @ObservationIgnored private let scannedPlan: FloorPlan?
    @ObservationIgnored private let document: FinishesDocument
    @ObservationIgnored private let furniture: [FurnitureCostInput]
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let measure: Measure
    @ObservationIgnored private let makeBill: MakeBill
    @ObservationIgnored private let performance: any PerformanceRecording
    @ObservationIgnored private let locale: Locale
    /// Counts builds, so a slow older one never replaces a newer result.
    @ObservationIgnored private var generation = 0

    public init(
        scanName: String,
        plan: FloorPlan,
        scannedPlan: FloorPlan? = nil,
        document: FinishesDocument,
        furniture: [FurnitureCostInput],
        settingsStore: any SettingsStore,
        measure: @escaping Measure = { SurfaceAreaEngine.measure($0, options: $1) },
        makeBill: @escaping MakeBill = { FinishEstimator.makeBill(document: $0, report: $1, furniture: $2) },
        performance: any PerformanceRecording = PerformanceMonitor.shared,
        locale: Locale = .current
    ) {
        self.scanName = scanName
        self.plan = plan
        self.scannedPlan = scannedPlan
        self.document = document
        self.furniture = furniture
        self.settingsStore = settingsStore
        self.measure = measure
        self.makeBill = makeBill
        self.performance = performance
        self.locale = locale
    }

    private struct BuildResult: Sendable {
        var content: FinishEstimateContent
        var exportInput: EstimateExportInput
    }

    /// Calculates the estimate. Safe to call again; only the newest call's result is kept.
    public func build() async {
        generation += 1
        let current = generation
        let unit = settingsStore.load().lengthUnit
        let included = includesFurniture ? furniture : []
        let scanName = self.scanName
        let plan = self.plan
        let scannedPlan = self.scannedPlan
        let document = self.document
        let measure = self.measure
        let makeBill = self.makeBill
        let rows = FinishEstimateRows(lengthUnit: unit, locale: locale)

        let span = performance.begin(.estimateBuild)
        // The work does not throw; `try?` only satisfies `BlockingWork`'s signature.
        let result = try? await BlockingWork.run { () -> BuildResult in
            let report = measure(plan, SurfaceMeasureOptions(assumedWallHeight: document.assumedWallHeight))
            let bill = makeBill(document, report, included)
            let changes = scannedPlan.map { PlanChangeSet.make(scanned: $0, edited: plan) } ?? PlanChangeSet.none
            let wallWorks = WallWorksSummary.make(changes: changes)
            let input = EstimateExportInput(
                scanName: scanName, plan: plan, report: report, bill: bill, lengthUnit: unit,
                planChanges: changes, wallWorks: wallWorks
            )
            return BuildResult(content: rows.content(for: bill, wallWorks: wallWorks), exportInput: input)
        }
        performance.end(span, count: result?.exportInput.bill.shoppingList.count)

        guard current == generation, let result else { return }
        content = result.content
        exportInput = result.exportInput
        state = .ready
    }
}
