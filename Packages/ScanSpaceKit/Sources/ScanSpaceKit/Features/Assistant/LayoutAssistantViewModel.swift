import Foundation
import Observation

/// Drives the AI layout assistant of a room: the chat, the running request with its
/// progress, the proposal preview and the user's decision about it.
///
/// Rules:
/// - One request runs at a time (`send()` or `critique()`); `cancel()` stops it at once.
///   A cancelled or superseded request never touches the state (generation counter).
/// - Nothing is stored until the user decides (`accept()`, `acceptAsNewLayout(named:)`,
///   `tweakManually()` in `+Decisions.swift`). A saved layout with placements, or an
///   unsaved draft, is only replaced after `confirm()`.
/// - Model text is untrusted: it is only ever shown as plain text.
@MainActor
@Observable
public final class LayoutAssistantViewModel {
    /// Older messages are dropped beyond this many.
    public static let maxMessages = 200
    /// Shown in place of an empty proposal summary.
    public static let defaultProposalText = "Here is a proposed layout. Check the preview, then accept or reject it."
    /// The user's chat bubble when they ask for a critique without typing anything.
    public static let critiqueRequestText = "Review my layout."
    public static let cancelledText = "Cancelled."
    /// Put before a discarded proposal in the recap Claude gets.
    static let rejectedRecapPrefix = "(The user rejected this proposal.) "

    // MARK: State

    public internal(set) var messages: [LayoutAssistantMessage] = []
    public var draftText: String = ""
    public private(set) var phase: LayoutAssistantPhase = .idle
    /// The proposal waiting for a decision.
    public internal(set) var preview: LayoutAssistantPreview?
    /// A question the screen must show before a destructive decision is carried out.
    public internal(set) var confirmation: LayoutAssistantConfirmation?
    /// An editor call (apply, save as new) is running.
    public internal(set) var isApplying = false

    @ObservationIgnored let editor: LayoutEditorViewModel
    @ObservationIgnored let assistant: any LayoutAssistantServing
    @ObservationIgnored let settingsStore: any SettingsStore
    @ObservationIgnored let locale: Locale
    @ObservationIgnored var task: Task<Void, Never>?
    /// Incremented by every request and by `cancel()`; a stale request is dropped.
    @ObservationIgnored var generation = 0
    /// What `confirm()` does.
    @ObservationIgnored var pendingDecision: PendingDecision?
    /// The last text the user typed (request or critique question), for the critique's
    /// language when nothing is typed.
    @ObservationIgnored var lastTypedText: String?
    /// The request that is running, to give its text back when it ends without an answer.
    @ObservationIgnored private var runningRequest: RunningRequest?
    /// Requests that failed or were cancelled; they are left out of the recap.
    @ObservationIgnored private var unansweredRequestIDs: Set<UUID> = []
    /// The chat message of the proposal in `preview`.
    @ObservationIgnored private var previewMessageID: UUID?
    @ObservationIgnored private var rejectedProposalIDs: Set<UUID> = []
    /// Records `.aiProposal` per finished assistant run (proposal or critique).
    @ObservationIgnored let performance: any PerformanceRecording
    /// `true` while a send or critique waits for the answer in the consent window.
    public internal(set) var isAwaitingAIConsent = false
    @ObservationIgnored let consentGate: AIConsentGate
    /// The action that asked for consent; carried out on "Allow", dropped on "Not now".
    @ObservationIgnored var pendingConsentAction: PendingConsentAction?

    enum PendingConsentAction: Equatable {
        case send
        case critique
    }

    enum PendingDecision: Equatable {
        case accept
        case tweak
    }

    private struct RunningRequest {
        var messageID: UUID
        var typedText: String
    }

    public init(
        editor: LayoutEditorViewModel,
        assistant: any LayoutAssistantServing,
        settingsStore: any SettingsStore,
        locale: Locale = .current,
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.performance = performance
        self.editor = editor
        self.assistant = assistant
        self.settingsStore = settingsStore
        self.consentGate = AIConsentGate(settingsStore: settingsStore)
        self.locale = locale
    }

    // MARK: Derived

    public var isWorking: Bool { phase.isWorking }

    public var canSend: Bool {
        guard !isWorking, !isApplying, editor.hasLoaded else { return false }
        return (try? LayoutAssistantInput.normalizedRequest(draftText)) != nil
    }

    /// Why the typed text can't be sent; only for a text that is too long (an empty
    /// field just disables the button).
    public var requestProblem: String? {
        do {
            _ = try LayoutAssistantInput.normalizedRequest(draftText)
            return nil
        } catch let error as LayoutAssistantError {
            if case .requestTooLong = error { return error.errorDescription }
            return nil
        } catch {
            return nil
        }
    }

    /// A critique needs something placed: the previewed proposal or the open layout.
    public var canCritique: Bool {
        guard !isWorking, !isApplying, editor.hasLoaded, requestProblem == nil else { return false }
        guard let layout = critiqueLayout else { return false }
        return !layout.isEmpty
    }

    public var suggestedNewLayoutName: String { editor.suggestedNewLayoutName }

    /// The previewed proposal as a layout under the open layout's name.
    var previewLayout: FurnitureLayout? {
        guard let preview else { return nil }
        let name = editor.layout?.name ?? editor.suggestedNewLayoutName
        return FurnitureLayout(name: name, placements: preview.proposal.placements)
    }

    var critiqueLayout: FurnitureLayout? { previewLayout ?? editor.layout }

    // MARK: Requests

    /// Asks for a layout (or a change of the previewed one) described by `draftText`.
    public func send() {
        guard canSend else { return }
        guard consentGate.isGranted else {
            askForConsent(before: .send)
            return
        }
        let typed = draftText
        let shown = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = LayoutProposalRequest(
            plan: editor.plan,
            catalog: editor.catalog,
            baseLayout: previewLayout ?? editor.layout,
            userRequest: typed,
            conversation: recap(),
            settings: settingsStore.load().layoutValidator
        )
        lastTypedText = shown
        beginRequest(showing: shown)
        let assistant = self.assistant
        start { progress in
            let outcome = try await assistant.proposeLayout(request, progress: progress)
            return { viewModel in viewModel.show(outcome) }
        }
    }

    /// Asks for a review of the previewed proposal or the open layout; `draftText`, when
    /// not empty, is the question to focus on.
    public func critique() {
        guard canCritique, let layout = critiqueLayout else { return }
        guard consentGate.isGranted else {
            askForConsent(before: .critique)
            return
        }
        let focus = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let languageText = focus.isEmpty ? (lastTypedText ?? "") : focus
        let request = LayoutCritiqueRequest(
            plan: editor.plan,
            catalog: editor.catalog,
            layout: layout,
            settings: settingsStore.load().layoutValidator,
            language: LayoutAssistantLanguage.detect(text: languageText, locale: locale),
            focus: focus.isEmpty ? nil : focus
        )
        if !focus.isEmpty { lastTypedText = focus }
        beginRequest(showing: focus.isEmpty ? Self.critiqueRequestText : focus)
        let assistant = self.assistant
        start { progress in
            let critique = try await assistant.critiqueLayout(request, progress: progress)
            return { viewModel in
                viewModel.append(LayoutAssistantMessage(role: .assistant, kind: .critique, text: critique.text))
            }
        }
    }

    /// Stops the running request; its result (if any arrives) is ignored.
    public func cancel() {
        guard isWorking else { return }
        task?.cancel()
        generation += 1
        phase = .idle
        closeUnansweredRequest()
        append(LayoutAssistantMessage(role: .assistant, kind: .notice, text: Self.cancelledText))
    }

    /// Suspends until the running request (and any started meanwhile) has finished.
    public func waitUntilIdle() async {
        while let current = task {
            await current.value
            if current == task { return }
        }
    }

    // MARK: Running

    /// What a finished request does to the view model (on the main actor).
    typealias Completion = @MainActor @Sendable (LayoutAssistantViewModel) -> Void

    /// Runs `work` as the one current request: shows its progress, applies its completion
    /// or reports its error, and ends idle, unless a newer request or `cancel()` came
    /// first. A run that finishes (with a result or an error) is recorded as `.aiProposal`;
    /// a cancelled or superseded one is not.
    private func start(_ work: @escaping @Sendable (@escaping LayoutAssistantProgressHandler) async throws -> Completion) {
        generation += 1
        let current = generation
        let performance = self.performance
        let span = performance.begin(.aiProposal)
        phase = .working(.preparing)
        let progress: LayoutAssistantProgressHandler = { [weak self] step in
            guard let self, self.generation == current else { return }
            self.phase = .working(step)
        }
        task = Task { [weak self] in
            do {
                let completion = try await work(progress)
                guard let self, self.generation == current else { return }
                performance.end(span)
                self.runningRequest = nil
                completion(self)
                self.phase = .idle
            } catch {
                guard let self, self.generation == current else { return }
                performance.end(span)
                self.closeUnansweredRequest()
                self.report(error)
                self.phase = .idle
            }
        }
    }

    /// Adds the user's bubble and empties the text field, keeping what was typed.
    private func beginRequest(showing text: String) {
        let message = LayoutAssistantMessage(role: .user, kind: .request, text: text)
        runningRequest = RunningRequest(messageID: message.id, typedText: draftText)
        append(message)
        draftText = ""
    }

    /// The running request failed or was cancelled: its text goes back into the field, so
    /// it does not have to be typed again, unless something new was typed meanwhile.
    private func closeUnansweredRequest() {
        guard let request = runningRequest else { return }
        runningRequest = nil
        unansweredRequestIDs.insert(request.messageID)
        if draftText.isEmpty { draftText = request.typedText }
    }

    /// Marks the previewed proposal as rejected, for the recap of the next request.
    func markPreviewRejected() {
        if let previewMessageID { rejectedProposalIDs.insert(previewMessageID) }
    }

    private func show(_ outcome: LayoutProposalOutcome) {
        let layout = FurnitureLayout(name: "", placements: outcome.proposal.placements)
        let resolved = LayoutMath.resolve(layout, catalog: editor.catalog).placements
        preview = LayoutAssistantPreview(outcome: outcome, resolved: resolved)
        confirmation = nil
        pendingDecision = nil
        let summary = outcome.proposal.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = LayoutAssistantMessage(
            role: .assistant, kind: .proposal, text: summary.isEmpty ? Self.defaultProposalText : summary
        )
        previewMessageID = message.id
        append(message)
        if let text = Self.outcomeNotice(outcome) {
            append(LayoutAssistantMessage(role: .assistant, kind: .notice, text: text))
        }
    }

    private func report(_ error: any Error) {
        guard let failure = LayoutAssistantFailure.make(from: error) else {
            append(LayoutAssistantMessage(role: .assistant, kind: .notice, text: Self.cancelledText))
            return
        }
        append(LayoutAssistantMessage(
            role: .assistant, kind: .failure(pointsToSettings: failure.pointsToSettings), text: failure.message
        ))
    }

    /// Remaining problems, an interruption and a shortened catalog, in one sentence each.
    static func outcomeNotice(_ outcome: LayoutProposalOutcome) -> String? {
        var parts: [String] = []
        let count = outcome.report.count
        if count > 0 {
            let noun = count == 1 ? "problem remains" : "problems remain"
            parts.append("\(count) \(noun). They are marked in red in the preview.")
        }
        if case .interrupted(let error) = outcome.termination {
            let reason = error.errorDescription ?? LayoutAssistantFailure.genericMessage
            parts.append("Claude stopped before fixing everything: \(reason)")
        }
        if outcome.isCatalogTruncated {
            parts.append("Claude only saw the first \(LayoutAssistantLimits.maxCatalogItems) catalog items.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: Messages

    /// Earlier requests, proposals and critiques, newest last, capped like the service
    /// expects. Requests without an answer are left out: the text usually comes again in
    /// the next request. A discarded proposal is marked, so Claude does not repeat it.
    func recap() -> [LayoutAssistantTurn] {
        let turns = messages.compactMap { message -> LayoutAssistantTurn? in
            switch message.kind {
            case .request, .proposal, .critique:
                guard !unansweredRequestIDs.contains(message.id) else { return nil }
                let prefix = rejectedProposalIDs.contains(message.id) ? Self.rejectedRecapPrefix : ""
                let text = LayoutAssistantInput.singleLine(
                    prefix + message.text, maxLength: LayoutAssistantLimits.maxConversationTurnLength
                )
                guard !text.isEmpty else { return nil }
                return LayoutAssistantTurn(role: message.role == .user ? .user : .assistant, text: text)
            case .notice, .failure:
                return nil
            }
        }
        return Array(turns.suffix(LayoutAssistantLimits.maxConversationTurns))
    }

    func append(_ message: LayoutAssistantMessage) {
        messages.append(message)
        let excess = messages.count - Self.maxMessages
        if excess > 0 { messages.removeFirst(excess) }
    }

    func appendNotice(_ text: String) {
        append(LayoutAssistantMessage(role: .assistant, kind: .notice, text: text))
    }
}
