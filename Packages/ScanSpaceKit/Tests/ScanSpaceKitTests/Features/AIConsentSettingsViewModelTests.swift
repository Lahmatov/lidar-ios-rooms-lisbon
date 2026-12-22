import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("SettingsViewModel AI consent")
struct AIConsentSettingsViewModelTests {
    static let grantedConsent = AIDataSharingConsent.grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000))

    func makeViewModel(
        _ store: InMemorySettingsStore
    ) -> SettingsViewModel {
        SettingsViewModel(secrets: InMemorySecretStore(), settingsStore: store, loadsKeyState: false)
    }

    @Test func initialStateComesFromTheStore() {
        let store = InMemorySettingsStore(aiDataSharingConsent: Self.grantedConsent)

        let vm = makeViewModel(store)

        #expect(vm.aiDataSharingConsent == Self.grantedConsent)
        #expect(!vm.isAwaitingAIConsent)
    }

    @Test func reviewThenAllowGrants() {
        let store = InMemorySettingsStore()
        let vm = makeViewModel(store)

        vm.reviewAIDataSharing()
        #expect(vm.isAwaitingAIConsent)
        vm.allowAIDataSharing()

        #expect(vm.aiDataSharingConsent.isGranted)
        #expect(store.loadAIDataSharingConsent().isGranted)
        #expect(!vm.isAwaitingAIConsent)
    }

    @Test func reviewThenDeclineStoresDeclined() {
        let store = InMemorySettingsStore()
        let vm = makeViewModel(store)

        vm.reviewAIDataSharing()
        vm.declineAIDataSharing()

        #expect(vm.aiDataSharingConsent == .declined)
        #expect(store.loadAIDataSharingConsent() == .declined)
    }

    @Test func reviewWhenGrantedDoesNotAsk() {
        let store = InMemorySettingsStore(aiDataSharingConsent: Self.grantedConsent)
        let vm = makeViewModel(store)

        vm.reviewAIDataSharing()

        #expect(!vm.isAwaitingAIConsent)
    }

    @Test func allowAndDeclineWithoutAQuestionChangeNothing() {
        let store = InMemorySettingsStore()
        let vm = makeViewModel(store)

        vm.allowAIDataSharing()
        vm.declineAIDataSharing()

        #expect(store.loadAIDataSharingConsent() == .notAsked)
        #expect(vm.aiDataSharingConsent == .notAsked)
    }

    @Test func withdrawStoresDeclined() {
        let store = InMemorySettingsStore(aiDataSharingConsent: Self.grantedConsent)
        let vm = makeViewModel(store)

        vm.withdrawAIDataSharing()

        #expect(vm.aiDataSharingConsent == .declined)
        #expect(store.loadAIDataSharingConsent() == .declined)
        #expect(!vm.isAwaitingAIConsent)
    }

    @Test func refreshSeesAChangeWrittenByAnotherGate() {
        let store = InMemorySettingsStore()
        let vm = makeViewModel(store)

        AIConsentGate(settingsStore: store).grant()
        #expect(vm.aiDataSharingConsent == .notAsked)
        vm.refreshAIDataSharingConsent()

        #expect(vm.aiDataSharingConsent.isGranted)
    }

    @Test func reviewWithAnOutdatedGrantAsksAgain() {
        let outdated = AIDataSharingConsent.granted(
            version: AIDataSharingConsent.currentTextVersion + 1,
            date: Date(timeIntervalSinceReferenceDate: 800_000_000)
        )
        let store = InMemorySettingsStore(aiDataSharingConsent: outdated)
        let vm = makeViewModel(store)

        vm.reviewAIDataSharing()
        let askedForOutdated = vm.isAwaitingAIConsent && vm.aiDataSharingConsent.isOutdated
        vm.allowAIDataSharing()

        #expect(askedForOutdated)
        #expect(vm.aiDataSharingConsent.isGranted)
        #expect(store.loadAIDataSharingConsent().isGranted)
    }

    /// Against the real store: its `save(_:)` writes every settings key and must leave
    /// the consent key alone (the in-memory store could not fail this).
    @Test func changingTheLengthUnitKeepsTheStoredConsent() throws {
        let suiteName = "ScanSpaceKitTests.AIConsentSettingsVM.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.saveAIDataSharingConsent(Self.grantedConsent)
        let vm = SettingsViewModel(secrets: InMemorySecretStore(), settingsStore: store, loadsKeyState: false)

        vm.lengthUnit = vm.lengthUnit == .mm ? .cm : .mm

        #expect(store.load().lengthUnit == vm.lengthUnit)
        #expect(store.loadAIDataSharingConsent() == Self.grantedConsent)
        #expect(vm.aiDataSharingConsent == Self.grantedConsent)
    }
}
