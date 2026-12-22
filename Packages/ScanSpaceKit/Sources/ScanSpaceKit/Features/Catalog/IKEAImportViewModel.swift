import Foundation
import Observation

/// Drives "Add IKEA product": validates a link or article number, asks the importer for a
/// draft and turns it into an editor for review. A manual-entry fallback is always offered.
/// This type never sees the API key; the importer owns it.
@MainActor
@Observable
public final class IKEAImportViewModel: AIConsentRequesting {
    public enum InputMode: String, CaseIterable, Identifiable, Sendable {
        case link
        case article

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .link: "Link"
            case .article: "Article number"
            }
        }
    }

    /// A failed import: what happened and, when it helps, where to fix it.
    public struct Failure: Equatable, Sendable {
        public var message: String
        /// `true` when the fix is in the Settings tab (API key or model name).
        public var pointsToSettings: Bool

        public var hint: String? {
            pointsToSettings
                ? "Looking up a product is optional. To use it, check your Claude API key and model in the Settings tab, or enter the details yourself."
                : nil
        }
    }

    public enum Phase: Equatable, Sendable {
        case idle
        case loading
        /// `editor` holds the draft for review.
        case draft
        case failed(Failure)
    }

    public var inputMode: InputMode = .link
    public var linkText = ""
    public var articleText = ""
    /// Optional product name, sent with an article number to help the lookup.
    public var nameText = ""

    public private(set) var phase: Phase = .idle
    /// Why the input was rejected before any request was made.
    public private(set) var inputError: String?
    /// The draft, ready for review, once `phase == .draft` (or after `enterManually()`).
    public private(set) var editor: FurnitureItemEditorViewModel?

    @ObservationIgnored private let furniture: FurnitureServices
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private var fetchTask: Task<IKEAProductDraft, any Error>?
    /// Incremented by every `fetch` and `cancel`; a result with an old number is ignored.
    @ObservationIgnored private var generation = 0
    /// `true` while a fetch waits for the answer in the consent window.
    public private(set) var isAwaitingAIConsent = false
    @ObservationIgnored private let consentGate: AIConsentGate
    /// The fetch that "Allow" starts. Kept so that `cancel()` can stop it before it has
    /// begun: a sheet that goes away right after "Allow" must not send a request.
    @ObservationIgnored private(set) var consentFetchTask: Task<Void, Never>?

    public init(furniture: FurnitureServices, settingsStore: any SettingsStore, locale: Locale = .current) {
        self.furniture = furniture
        self.settingsStore = settingsStore
        self.consentGate = AIConsentGate(settingsStore: settingsStore)
        self.locale = locale
    }

    public var isLoading: Bool { phase == .loading }

    /// `false` while a request runs (no double submit) or the active input is empty.
    public var canFetch: Bool {
        guard !isLoading else { return false }
        switch inputMode {
        case .link: return !linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .article: return !articleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // MARK: Fetching

    /// Validates the input and asks the importer. Invalid input never reaches the importer.
    /// A second call while a request runs is ignored.
    public func fetch() async {
        guard !isLoading else { return }
        inputError = nil
        guard let query = validatedQuery() else { return }
        guard consentGate.isGranted else {
            isAwaitingAIConsent = true
            return
        }

        generation += 1
        let current = generation
        phase = .loading
        editor = nil

        let importer = furniture.productImporter
        let task = Task { try await importer.importProduct(query) }
        fetchTask = task
        let result = await task.result
        // Cancelled (or replaced) while waiting: whatever came back is not wanted.
        guard current == generation else { return }
        fetchTask = nil

        switch result {
        case .success(let draft):
            editor = FurnitureItemEditorViewModel(
                furniture: furniture, settingsStore: settingsStore, draft: draft, locale: locale
            )
            phase = .draft
        case .failure(let error):
            if error is CancellationError {
                phase = .idle
            } else {
                phase = .failed(Self.failure(for: error))
            }
        }
    }

    /// Stops a running request and ignores its result. Call when the sheet goes away.
    public func cancel() {
        isAwaitingAIConsent = false
        consentFetchTask?.cancel()
        consentFetchTask = nil
        generation += 1
        fetchTask?.cancel()
        fetchTask = nil
        if phase == .loading { phase = .idle }
    }

    /// Back to the input form (after a failure, or to discard a draft).
    public func reset() {
        cancel()
        phase = .idle
        editor = nil
        inputError = nil
    }

    // MARK: Consent

    /// "Allow": stores the consent and starts the fetch that asked. The fetch re-checks
    /// its own guards; `cancel()` (also through `reset()` and `enterManually()`) drops it
    /// when it comes before the fetch has begun.
    public func allowAIDataSharing() {
        guard isAwaitingAIConsent else { return }
        consentGate.grant()
        isAwaitingAIConsent = false
        consentFetchTask?.cancel()
        consentFetchTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await self?.fetch()
        }
    }

    /// "Not now": stores "declined" and drops the fetch.
    public func declineAIDataSharing() {
        guard isAwaitingAIConsent else { return }
        consentGate.decline()
        isAwaitingAIConsent = false
    }

    public func clearInputError() {
        inputError = nil
    }

    /// The fallback that is always available: an editor for an IKEA item with whatever was
    /// typed so far and every dimension empty.
    public func enterManually() {
        cancel()
        inputError = nil
        let draft = IKEAProductDraft(
            name: nameText.trimmingCharacters(in: .whitespacesAndNewlines),
            articleNumber: IKEAArticleNumber.normalized(articleText),
            productURL: IKEAProductLink.validated(string: linkText)
        )
        editor = FurnitureItemEditorViewModel(
            furniture: furniture, settingsStore: settingsStore, draft: draft, locale: locale
        )
        phase = .draft
    }

    // MARK: Validation

    private func validatedQuery() -> IKEAProductQuery? {
        switch inputMode {
        case .link:
            guard let url = IKEAProductLink.validated(string: linkText) else {
                inputError = IKEAImportError.invalidLink.errorDescription
                return nil
            }
            return .link(url)
        case .article:
            guard let number = IKEAArticleNumber.normalized(articleText) else {
                inputError = IKEAImportError.invalidArticleNumber.errorDescription
                return nil
            }
            let trimmed = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
            return .article(number: number, name: trimmed.isEmpty ? nil : trimmed)
        }
    }

    private static func failure(for error: any Error) -> Failure {
        let pointsToSettings = (error as? ClaudeError)?.pointsToSettings ?? false
        return Failure(message: CatalogUIMessage.text(for: error), pointsToSettings: pointsToSettings)
    }
}
