import Foundation

/// Everything an export of the estimate (CSV, PDF) is made from: a snapshot, so the
/// export can run off the main actor while the user keeps editing.
public struct EstimateExportInput: Equatable, Sendable {
    /// The room scan's name: the document title and the base of the file names.
    public var scanName: String
    /// For the dimensioned plan page.
    public var plan: FloorPlan
    /// Room areas, wall lengths, opening sizes and ceiling heights.
    public var report: PlanSurfaceReport
    public var bill: BillOfQuantities
    /// The unit lengths are shown in (the existing setting); areas stay in square metres.
    public var lengthUnit: LengthUnit
    /// What the edited plan changes against the scan; `.none` for an unedited plan.
    public var planChanges: PlanChangeSet
    /// The building work `planChanges` means.
    public var wallWorks: WallWorksSummary

    public init(
        scanName: String,
        plan: FloorPlan,
        report: PlanSurfaceReport,
        bill: BillOfQuantities,
        lengthUnit: LengthUnit,
        planChanges: PlanChangeSet = .none,
        wallWorks: WallWorksSummary = .none
    ) {
        self.scanName = scanName
        self.plan = plan
        self.report = report
        self.bill = bill
        self.lengthUnit = lengthUnit
        self.planChanges = planChanges
        self.wallWorks = wallWorks
    }
}
