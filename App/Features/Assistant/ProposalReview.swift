import Foundation
import ScanSpaceKit

/// Everything the proposal preview shows as text, made once per proposal (Phase 7): the
/// plan's accessibility value, the checks grouped by kind, the reasons per item and the
/// IKEA total. The views only read these values; nothing is grouped, filtered or
/// formatted in a `body`.
struct ProposalReview: Equatable, Sendable {
    /// One kind of problem with its rows, in the report's order.
    struct ViolationGroup: Identifiable, Equatable, Sendable {
        let kind: LayoutViolationKind
        let title: String
        let rows: [ViolationRow]

        var id: String { kind.rawValue }
    }

    struct ViolationRow: Identifiable, Equatable, Sendable {
        /// `LayoutViolation.id`: unique within a report.
        let id: String
        let text: String
        let accessibilityLabel: String
    }

    /// The "Checks" group.
    struct Checks: Equatable, Sendable {
        let problemCount: Int
        let headerText: String
        let groups: [ViolationGroup]
        let roundsText: String
        let isCatalogTruncated: Bool
    }

    /// One item of "Why here".
    struct ReasonRow: Identifiable, Equatable, Sendable {
        /// The placement id.
        let id: UUID
        let name: String
        let reason: String

        var accessibilityLabel: String { "\(name). \(reason)" }
    }

    /// One currency of the IKEA total.
    struct PriceLine: Identifiable, Equatable, Sendable {
        /// The currency code.
        let id: String
        let countText: String
        let amountText: String
    }

    struct Price: Equatable, Sendable {
        let lines: [PriceLine]
        let unpricedText: String?
    }

    /// The proposal's own summary; empty when Claude gave none.
    let summary: String
    let planSummary: String
    let checks: Checks
    let reasons: [ReasonRow]
    /// `nil` when nothing in the proposal is from IKEA.
    let price: Price?

    init(preview: LayoutAssistantPreview, locale: Locale) {
        let outcome = preview.outcome
        summary = preview.proposal.summary
        planSummary = Self.planSummary(items: preview.resolved.count, problems: preview.report.count)
        checks = Checks(
            problemCount: outcome.report.count,
            headerText: Self.headerText(count: outcome.report.count),
            groups: Self.groups(of: outcome.report),
            roundsText: Self.roundsText(tries: outcome.rounds.count, termination: outcome.termination),
            isCatalogTruncated: outcome.isCatalogTruncated
        )
        reasons = Self.reasons(resolved: preview.resolved, reasons: preview.proposal.reasons)
        price = Self.price(preview.priceSummary, locale: locale)
    }

    // MARK: Texts

    /// Count of items and problems: the plan's accessibility value.
    static func planSummary(items: Int, problems: Int) -> String {
        let itemText = countText(items)
        let problemText = problems == 0 ? "no problems" : (problems == 1 ? "1 problem" : "\(problems) problems")
        return "\(itemText), \(problemText). The list of problems is below."
    }

    static func headerText(count: Int) -> String {
        switch count {
        case 0: "No problems found"
        case 1: "1 problem remains"
        default: "\(count) problems remain"
        }
    }

    static func roundsText(tries: Int, termination: LayoutProposalOutcome.Termination) -> String {
        let triesText = tries == 1 ? "1 try" : "\(tries) tries"
        switch termination {
        case .valid:
            return "Checked after \(triesText)."
        case .roundLimitReached:
            return "Claude used all \(triesText) and this is the best result."
        case .interrupted(let error):
            let reason = error.errorDescription ?? "The request failed."
            return "Stopped after \(triesText): \(reason)"
        }
    }

    /// "1 item" or "3 items".
    static func countText(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count) items"
    }

    /// "1 item has no price." / "2 items have no price."; `nil` when every item has one.
    static func unpricedText(count: Int) -> String? {
        guard count > 0 else { return nil }
        let noun = count == 1 ? "item has" : "items have"
        return "\(count) \(noun) no price."
    }

    // MARK: Lists

    /// Keeps the report's order (kind order first), one group per kind.
    static func groups(of report: LayoutValidationReport) -> [ViolationGroup] {
        var order: [LayoutViolationKind] = []
        var byKind: [LayoutViolationKind: [ViolationRow]] = [:]
        var seenIDs = Set<String>()
        for violation in report.violations where seenIDs.insert(violation.id).inserted {
            if byKind[violation.kind] == nil { order.append(violation.kind) }
            byKind[violation.kind, default: []].append(ViolationRow(
                id: violation.id,
                text: violation.userDescription,
                accessibilityLabel: "\(violation.kind.title): \(violation.userDescription)"
            ))
        }
        return order.map { ViolationGroup(kind: $0, title: $0.title, rows: byKind[$0] ?? []) }
    }

    /// The items Claude gave a reason for, in drawing order, once per placement.
    static func reasons(resolved: [ResolvedPlacement], reasons: [UUID: String]) -> [ReasonRow] {
        var seen = Set<UUID>()
        return resolved.compactMap { placement in
            guard let reason = reasons[placement.id], !reason.isEmpty, seen.insert(placement.id).inserted else {
                return nil
            }
            return ReasonRow(id: placement.id, name: placement.item.name, reason: reason)
        }
    }

    static func price(_ summary: LayoutPriceSummary, locale: Locale) -> Price? {
        guard !summary.isEmpty else { return nil }
        let lines = summary.totals.map { total in
            PriceLine(id: total.currencyCode, countText: countText(total.itemCount), amountText: total.formatted(locale: locale))
        }
        return Price(lines: lines, unpricedText: unpricedText(count: summary.unpricedCount))
    }
}

/// Remembers the review of the last proposal, so the preview's `body` makes it once per
/// proposal. A reference type held in `@State`: filling it during `body` does not
/// invalidate the view.
@MainActor
final class ProposalReviewMemo {
    private var preview: LayoutAssistantPreview?
    private var locale: Locale?
    private var review: ProposalReview?
    /// How many reviews were made. For tests.
    private(set) var madeCount = 0

    init() {}

    func review(for preview: LayoutAssistantPreview, locale: Locale) -> ProposalReview {
        if let review, self.locale == locale, self.preview == preview { return review }
        let made = ProposalReview(preview: preview, locale: locale)
        self.preview = preview
        self.locale = locale
        review = made
        madeCount += 1
        return made
    }
}
