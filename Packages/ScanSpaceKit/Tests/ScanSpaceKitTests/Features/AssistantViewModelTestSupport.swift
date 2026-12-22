import Foundation
import Synchronization
@testable import ScanSpaceKit

/// `LayoutAssistantServing` with queued results, recorded requests, optional progress
/// steps and an async gate.
///
/// A call takes its queued result when it starts, so results go to calls in call order
/// whatever order gated calls finish in.
///
/// While `isGated` is set, every call reports its progress steps, signals its arrival and
/// then suspends on an `AsyncStream` until `release()`. Nothing blocks a thread and
/// nothing sleeps:
/// - a cancellable call ends its wait as soon as its task is cancelled (the stream's
///   iteration returns `nil`), records the cancellation and throws `CancellationError`;
/// - with `ignoresCancellation` the wait runs in an unstructured task (which does not
///   inherit cancellation), so the call returns its queued result late, like a service
///   that does not react to cancellation.
final class AssistantVMFakeService: LayoutAssistantServing {
    struct State {
        var proposalResults: [Result<LayoutProposalOutcome, any Error>] = []
        var critiqueResults: [Result<LayoutCritique, any Error>] = []
        var proposalRequests: [LayoutProposalRequest] = []
        var critiqueRequests: [LayoutCritiqueRequest] = []
        var progressSteps: [LayoutAssistantProgress] = []
        var isGated = false
        var ignoresCancellation = false
        var observedCancellations = 0
        var arrivals = 0
        fileprivate var gates: [AsyncStream<Void>.Continuation] = []
        fileprivate var arrivalWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private let state = Mutex(State())

    func update(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var snapshot: State { state.withLock { $0 } }

    func enqueue(_ outcome: LayoutProposalOutcome) {
        state.withLock { $0.proposalResults.append(.success(outcome)) }
    }

    func enqueueProposalError(_ error: any Error) {
        state.withLock { $0.proposalResults.append(.failure(error)) }
    }

    func enqueue(_ critique: LayoutCritique) {
        state.withLock { $0.critiqueResults.append(.success(critique)) }
    }

    func enqueueCritiqueError(_ error: any Error) {
        state.withLock { $0.critiqueResults.append(.failure(error)) }
    }

    /// Opens the gate: every waiting call continues and later calls don't wait.
    func release() {
        let gates = state.withLock { state -> [AsyncStream<Void>.Continuation] in
            state.isGated = false
            defer { state.gates = [] }
            return state.gates
        }
        gates.forEach { $0.finish() }
    }

    /// Suspends until `count` calls in total have reached the gate (or passed it).
    func waitForArrivals(_ count: Int = 1) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let isReady = state.withLock { state -> Bool in
                if state.arrivals >= count { return true }
                state.arrivalWaiters.append((count, continuation))
                return false
            }
            if isReady { continuation.resume() }
        }
    }

    // MARK: LayoutAssistantServing

    func proposeLayout(
        _ request: LayoutProposalRequest,
        progress: @escaping LayoutAssistantProgressHandler
    ) async throws -> LayoutProposalOutcome {
        let (steps, result) = state.withLock {
            state -> ([LayoutAssistantProgress], Result<LayoutProposalOutcome, any Error>) in
            state.proposalRequests.append(request)
            guard !state.proposalResults.isEmpty else {
                return (state.progressSteps, .failure(LayoutAssistantError.noUsableProposal))
            }
            return (state.progressSteps, state.proposalResults.removeFirst())
        }
        try await pass(steps: steps, progress: progress)
        return try result.get()
    }

    func critiqueLayout(
        _ request: LayoutCritiqueRequest,
        progress: @escaping LayoutAssistantProgressHandler
    ) async throws -> LayoutCritique {
        let (steps, result) = state.withLock {
            state -> ([LayoutAssistantProgress], Result<LayoutCritique, any Error>) in
            state.critiqueRequests.append(request)
            guard !state.critiqueResults.isEmpty else {
                return (state.progressSteps, .failure(LayoutAssistantError.emptyAnswer))
            }
            return (state.progressSteps, state.critiqueResults.removeFirst())
        }
        try await pass(steps: steps, progress: progress)
        return try result.get()
    }

    // MARK: Gate

    private func pass(steps: [LayoutAssistantProgress], progress: LayoutAssistantProgressHandler) async throws {
        for step in steps {
            await progress(step)
        }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let (isGated, ignoresCancellation, waiters) = state.withLock { state in
            state.arrivals += 1
            let arrivals = state.arrivals
            let ready = state.arrivalWaiters.filter { $0.count <= arrivals }.map { $0.continuation }
            state.arrivalWaiters.removeAll { $0.count <= arrivals }
            if state.isGated { state.gates.append(continuation) }
            return (state.isGated, state.ignoresCancellation, ready)
        }
        waiters.forEach { $0.resume() }
        guard isGated else { return }
        if ignoresCancellation {
            await Task { for await _ in stream {} }.value
            return
        }
        for await _ in stream {}
        if Task.isCancelled {
            state.withLock { $0.observedCancellations += 1 }
            throw CancellationError()
        }
    }
}

/// An editor and the fakes behind it, for the assistant and draft tests.
@MainActor
struct AssistantVMEnvironment {
    let scan = ScanMeta.fixture("Flat", kind: .room)
    let scanStore: FakeScanStore
    let layoutStore = FurnitureFakeLayoutStore()
    let catalogStore = FurnitureFakeCatalogStore()
    let settingsStore = InMemorySettingsStore(
        aiDataSharingConsent: .grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000))
    )
    let service = AssistantVMFakeService()
    let sofa = LayoutUITestSupport.sofa()
    let table = LayoutUITestSupport.table()

    init() {
        scanStore = FakeScanStore(scans: [scan])
        scanStore.update { $0.filesOnDisk = ["floorplan.json", "layouts"] }
        let sofa = self.sofa
        catalogStore.update { $0.items = [sofa] }
    }

    var folder: URL { scanStore.folderURL(id: scan.id, kind: .room) }

    func makeEditor(layoutStore: (any LayoutStoring)? = nil) -> LayoutEditorViewModel {
        LayoutEditorViewModel(
            scan: scan,
            plan: LayoutUITestSupport.twoRoomPlan(),
            store: scanStore,
            furniture: FurnitureTestSupport.services(
                catalogStore: catalogStore,
                builtInCatalog: FurnitureFakeBuiltInCatalog(items: [table]),
                layoutStore: layoutStore ?? self.layoutStore
            ),
            locale: LayoutUITestSupport.posix,
            lengthUnit: .cm
        )
    }

    /// A loaded editor whose scan has `layouts` stored.
    func loadedEditor(layouts: [FurnitureLayout] = []) async -> LayoutEditorViewModel {
        let folder = self.folder
        if !layouts.isEmpty { layoutStore.update { $0.layouts[folder] = layouts } }
        let editor = makeEditor()
        await editor.load()
        return editor
    }

    func makeAssistant(
        editor: LayoutEditorViewModel,
        locale: Locale = LayoutUITestSupport.posix
    ) -> LayoutAssistantViewModel {
        LayoutAssistantViewModel(editor: editor, assistant: service, settingsStore: settingsStore, locale: locale)
    }

    func storedLayout(_ name: String) -> FurnitureLayout? {
        layoutStore.snapshot.layouts[folder]?.first { $0.name == name }
    }

    var saveCount: Int { layoutStore.snapshot.savedLayouts.count }
}

enum AssistantVMTestSupport {
    static func placement(_ number: UInt8, item: FurnitureItem, x: Double, z: Double) -> FurniturePlacement {
        LayoutUITestSupport.placement(number, item: item, at: PlanPoint(x: x, z: z))
    }

    static func violation(on placementID: UUID, tag: String = "overlap") -> LayoutViolation {
        LayoutViolation(
            kind: .itemOverlap,
            placementIDs: [placementID],
            message: "placement overlaps (\(tag)); move it",
            userDescription: "Two items overlap (\(tag))."
        )
    }

    static func outcome(
        _ placements: [FurniturePlacement],
        summary: String = "A cosy layout.",
        violatingIDs: [UUID] = [],
        termination: LayoutProposalOutcome.Termination? = nil,
        isCatalogTruncated: Bool = false
    ) -> LayoutProposalOutcome {
        let violations = violatingIDs.map { violation(on: $0) }
        let report = LayoutValidationReport(violations: violations, placementOrder: placements.map(\.id))
        let rounds = [LayoutProposalRound(number: 1, placementCount: placements.count, violationCount: violations.count)]
        return LayoutProposalOutcome(
            proposal: LayoutProposal(placements: placements, summary: summary),
            report: report,
            rounds: rounds,
            termination: termination ?? (violations.isEmpty ? .valid : .roundLimitReached),
            isCatalogTruncated: isCatalogTruncated
        )
    }

    static func critique(_ text: String, language: LayoutAssistantLanguage = .english) -> LayoutCritique {
        LayoutCritique(text: text, report: .valid, language: language)
    }

    @MainActor
    static func notices(_ vm: LayoutAssistantViewModel) -> [String] {
        vm.messages.filter { $0.kind == .notice }.map(\.text)
    }
}
