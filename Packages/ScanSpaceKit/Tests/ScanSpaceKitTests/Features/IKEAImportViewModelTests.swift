import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// `IKEAProductImporting` that waits until the test calls `finish(_:)`. Cancellation does not
/// resume it, so a test can deliver a result after `cancel()` and check it is ignored.
final class CatalogUIGatedImporter: IKEAProductImporting {
    private struct State {
        var continuation: CheckedContinuation<IKEAProductDraft, any Error>?
        var callCount = 0
    }

    private static let startTimeout: Duration = .seconds(10)
    private static let pollInterval: Duration = .milliseconds(2)
    private let state = Mutex(State())

    var callCount: Int { state.withLock { $0.callCount } }

    func importProduct(_ query: IKEAProductQuery) async throws -> IKEAProductDraft {
        try await withCheckedThrowingContinuation { continuation in
            state.withLock { state in
                state.callCount += 1
                state.continuation = continuation
            }
        }
    }

    /// `true` once a call is waiting for `finish`.
    func waitUntilCalled() async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: Self.startTimeout)
        while clock.now < deadline {
            if state.withLock({ $0.continuation != nil }) { return true }
            try? await Task.sleep(for: Self.pollInterval)
        }
        return false
    }

    func finish(_ result: Result<IKEAProductDraft, any Error>) {
        let continuation = state.withLock { state -> CheckedContinuation<IKEAProductDraft, any Error>? in
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume(with: result)
    }
}

@MainActor
@Suite("IKEAImportViewModel")
struct IKEAImportViewModelTests {
    static let english = Locale(identifier: "en_US")
    static let validLink = "https://www.ikea.com/pt/pt/p/malm-bed-frame-high-s49175159/"

    let store = FurnitureFakeCatalogStore()
    let settings = InMemorySettingsStore(
        aiDataSharingConsent: .grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000))
    )
    let importer = FurnitureFakeProductImporter()

    static let fullDraft = IKEAProductDraft(
        name: "Malm", articleNumber: "123.456.78", category: .bed, widthCm: 160, depthCm: 209, heightCm: 38,
        price: FurniturePrice(amount: 199, currencyCode: "EUR")
    )

    func makeViewModel(importer: (any IKEAProductImporting)? = nil) -> IKEAImportViewModel {
        let used: any IKEAProductImporting = importer ?? self.importer
        let services = FurnitureTestSupport.services(catalogStore: store, productImporter: used)
        return IKEAImportViewModel(furniture: services, settingsStore: settings, locale: Self.english)
    }

    // MARK: Happy path

    @Test func linkImportProducesAnEditorForReview() async {
        importer.setResult(.success(Self.fullDraft))
        let vm = makeViewModel()
        vm.linkText = "  \(Self.validLink)  "
        await vm.fetch()

        #expect(vm.phase == .draft)
        #expect(importer.queries == [.link(URL(string: Self.validLink)!)])
        #expect(vm.editor?.name == "Malm")
        #expect(vm.editor?.source == .ikea)
        #expect(vm.editor?.brand == "IKEA")
        #expect(store.snapshot.savedItems.isEmpty)

        let saved = await vm.editor?.save()
        #expect(saved?.isVerified == true)
        #expect(saved?.source == .ikea)
    }

    @Test func articleImportNormalisesNumberAndPassesName() async {
        importer.setResult(.success(Self.fullDraft))
        let vm = makeViewModel()
        vm.inputMode = .article
        vm.articleText = "12345678"
        vm.nameText = " Malm "
        await vm.fetch()

        #expect(importer.queries == [.article(number: "123.456.78", name: "Malm")])
    }

    @Test func blankNameIsSentAsNil() async {
        importer.setResult(.success(Self.fullDraft))
        let vm = makeViewModel()
        vm.inputMode = .article
        vm.articleText = "123.456.78"
        vm.nameText = "  "
        await vm.fetch()
        #expect(importer.queries == [.article(number: "123.456.78", name: nil)])
    }

    @Test func missingDimensionsStayEmptyInTheEditor() async {
        importer.setResult(.success(IKEAProductDraft(name: "Billy", category: .bookshelf, widthCm: 80)))
        let vm = makeViewModel()
        vm.linkText = Self.validLink
        await vm.fetch()

        #expect(vm.editor?.depthText.isEmpty == true)
        #expect(vm.editor?.message(for: .depth) != nil)
        let blocked = await vm.editor?.save()
        #expect(blocked == nil)
        #expect(store.snapshot.savedItems.isEmpty)
    }

    // MARK: Invalid input

    @Test(arguments: ["", "not a link", "http://www.ikea.com/p/x", "https://example.com/p/x", "https://ikea.com.evil.com/x"])
    func invalidLinkNeverCallsTheImporter(text: String) async {
        let vm = makeViewModel()
        vm.linkText = text
        await vm.fetch()

        #expect(importer.queries.isEmpty)
        #expect(vm.phase == .idle)
        #expect(vm.inputError == IKEAImportError.invalidLink.errorDescription)
    }

    @Test(arguments: ["", "1234", "abcdefgh", "123.456.789"])
    func invalidArticleNumberNeverCallsTheImporter(text: String) async {
        let vm = makeViewModel()
        vm.inputMode = .article
        vm.articleText = text
        await vm.fetch()

        #expect(importer.queries.isEmpty)
        #expect(vm.inputError == IKEAImportError.invalidArticleNumber.errorDescription)
        vm.clearInputError()
        #expect(vm.inputError == nil)
    }

    @Test func canFetchNeedsInputInTheActiveMode() {
        let vm = makeViewModel()
        #expect(!vm.canFetch)
        vm.linkText = "x"
        #expect(vm.canFetch)
        vm.inputMode = .article
        #expect(!vm.canFetch)
    }

    // MARK: Errors

    @Test func importerErrorShowsItsMessage() async {
        importer.setResult(.failure(IKEAImportError.productNotFound))
        let vm = makeViewModel()
        vm.linkText = Self.validLink
        await vm.fetch()

        #expect(vm.phase == .failed(.init(
            message: IKEAImportError.productNotFound.errorDescription ?? "", pointsToSettings: false
        )))
        #expect(vm.editor == nil)
    }

    @Test(arguments: [
        ClaudeError.missingAPIKey, .authentication, .modelNotFound(model: "x"), .invalidRequest(message: "Retention"),
    ])
    func settingsRelatedClaudeErrorsAddAHint(error: ClaudeError) async {
        importer.setResult(.failure(error))
        let vm = makeViewModel()
        vm.linkText = Self.validLink
        await vm.fetch()

        guard case .failed(let failure) = vm.phase else {
            Issue.record("expected failed, got \(vm.phase)")
            return
        }
        #expect(failure.pointsToSettings)
        #expect(failure.hint?.contains("Settings") == true)
        #expect(failure.message == error.errorDescription)
    }

    @Test func otherClaudeErrorsHaveNoSettingsHint() async {
        importer.setResult(.failure(ClaudeError.overloaded))
        let vm = makeViewModel()
        vm.linkText = Self.validLink
        await vm.fetch()

        guard case .failed(let failure) = vm.phase else {
            Issue.record("expected failed, got \(vm.phase)")
            return
        }
        #expect(!failure.pointsToSettings)
        #expect(failure.hint == nil)
    }

    @Test func manualEntryIsAvailableAfterAFailure() async {
        importer.setResult(.failure(IKEAImportError.pageUnavailable("x")))
        let vm = makeViewModel()
        vm.linkText = Self.validLink
        vm.nameText = "Kallax"
        await vm.fetch()
        vm.enterManually()

        #expect(vm.phase == .draft)
        #expect(vm.editor?.name == "Kallax")
        #expect(vm.editor?.source == .ikea)
        #expect(vm.editor?.widthText.isEmpty == true)
    }

    @Test func resetReturnsToTheInputForm() async {
        importer.setResult(.success(Self.fullDraft))
        let vm = makeViewModel()
        vm.linkText = Self.validLink
        await vm.fetch()
        vm.reset()

        #expect(vm.phase == .idle)
        #expect(vm.editor == nil)
    }

    // MARK: Cancel and double submit

    @Test func cancelIgnoresALateResult() async {
        let gated = CatalogUIGatedImporter()
        let vm = makeViewModel(importer: gated)
        vm.linkText = Self.validLink

        let fetching = Task { await vm.fetch() }
        let called = await gated.waitUntilCalled()
        #expect(called)
        #expect(vm.phase == .loading)

        vm.cancel()
        #expect(vm.phase == .idle)
        gated.finish(.success(Self.fullDraft))
        await fetching.value

        #expect(vm.phase == .idle)
        #expect(vm.editor == nil)
    }

    @Test func secondFetchWhileLoadingIsIgnored() async {
        let gated = CatalogUIGatedImporter()
        let vm = makeViewModel(importer: gated)
        vm.linkText = Self.validLink

        let fetching = Task { await vm.fetch() }
        let called = await gated.waitUntilCalled()
        #expect(called)
        #expect(!vm.canFetch)
        await vm.fetch()
        #expect(gated.callCount == 1)

        gated.finish(.success(Self.fullDraft))
        await fetching.value
        #expect(vm.phase == .draft)
    }

    @Test func cancellationErrorFromTheImporterReturnsToIdle() async {
        importer.setResult(.failure(CancellationError()))
        let vm = makeViewModel()
        vm.linkText = Self.validLink
        await vm.fetch()
        #expect(vm.phase == .idle)
    }
}
