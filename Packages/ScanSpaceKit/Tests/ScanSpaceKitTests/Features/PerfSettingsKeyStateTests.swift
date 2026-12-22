import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// Phase 7: `SettingsViewModel(loadsKeyState: false)` does not touch the Keychain at
/// launch; `loadKeyState()` reads it off the main actor, reports errors, and never
/// overwrites a key the user saved or deleted while it was reading.
@MainActor
@Suite("SettingsViewModel key state")
struct PerfSettingsKeyStateTests {
    let validKey = "sk-ant-api03-abcdefghijklmnopqrstuvwxyz-WXYZ"
    let settings = InMemorySettingsStore()

    @Test func initialiserWithoutKeyStateDoesNotReadTheKeychain() {
        let secrets = PerfCountingSecretStore(values: [.claudeAPIKey: validKey])

        let vm = SettingsViewModel(secrets: secrets, settingsStore: settings, loadsKeyState: false)

        #expect(secrets.reads == 0)
        #expect(!vm.hasAPIKey)
        #expect(vm.status == .none)
    }

    @Test func loadKeyStateShowsTheMaskedKey() async {
        let secrets = PerfCountingSecretStore(values: [.claudeAPIKey: validKey])
        let vm = SettingsViewModel(secrets: secrets, settingsStore: settings, loadsKeyState: false)

        await vm.loadKeyState()

        #expect(vm.maskedAPIKey == "sk-ant-…WXYZ")
        #expect(secrets.readOnMainThread == [false])
    }

    @Test func loadKeyStateWithoutAKeyShowsNone() async {
        let vm = SettingsViewModel(secrets: InMemorySecretStore(), settingsStore: settings, loadsKeyState: false)

        await vm.loadKeyState()

        #expect(!vm.hasAPIKey)
        #expect(vm.status == .none)
    }

    @Test(arguments: [SecretStoreError.unexpectedStatus(-25308), .invalidData])
    func loadKeyStateReportsKeychainErrors(error: SecretStoreError) async {
        let secrets = InMemorySecretStore(values: [.claudeAPIKey: validKey])
        let vm = SettingsViewModel(secrets: secrets, settingsStore: settings, loadsKeyState: false)
        secrets.simulateFailure(error)

        await vm.loadKeyState()

        #expect(!vm.hasAPIKey)
        #expect(vm.status == .error(error.errorDescription ?? ""))
    }

    @Test func failedReadHidesAKeyShownBefore() async {
        let secrets = InMemorySecretStore(values: [.claudeAPIKey: validKey])
        let vm = SettingsViewModel(secrets: secrets, settingsStore: settings, loadsKeyState: false)
        await vm.loadKeyState()
        #expect(vm.hasAPIKey)

        secrets.simulateFailure(.invalidData)
        await vm.loadKeyState()

        #expect(!vm.hasAPIKey)
        #expect(vm.status == .error("The stored secret could not be decoded."))
    }

    @Test func aKeySavedDuringTheReadWins() async {
        let secrets = PerfCountingSecretStore(values: [:])
        secrets.closeGate()
        let vm = SettingsViewModel(secrets: secrets, settingsStore: settings, loadsKeyState: false)
        let read = Task { await vm.loadKeyState() }
        let started = await PerfVMSupport.waitUntil { secrets.reads == 1 }
        #expect(started)

        vm.apiKeyInput = validKey
        vm.saveAPIKey()
        secrets.release()
        await read.value

        #expect(vm.maskedAPIKey == "sk-ant-…WXYZ")
        #expect(vm.status == .info("API key saved to the Keychain."))
    }

    @Test func aKeyDeletedDuringTheReadStaysDeleted() async {
        let secrets = PerfCountingSecretStore(values: [.claudeAPIKey: validKey])
        secrets.closeGate()
        let vm = SettingsViewModel(secrets: secrets, settingsStore: settings, loadsKeyState: false)
        let read = Task { await vm.loadKeyState() }
        let started = await PerfVMSupport.waitUntil { secrets.reads == 1 }
        #expect(started)

        vm.deleteAPIKey()
        secrets.release()
        await read.value

        #expect(!vm.hasAPIKey)
    }
}

/// `SecretStore` that counts reads, records their thread and can hold a read (bounded
/// wait on the GCD thread `BlockingWork` runs it on). The read returns the value stored
/// when it started.
final class PerfCountingSecretStore: SecretStore {
    private struct State {
        var values: [SecretKey: String]
        var reads = 0
        var readOnMainThread: [Bool] = []
        var isGated = false
    }

    private static let gateTimeoutSeconds = 10

    private let state: Mutex<State>
    private let gate = DispatchSemaphore(value: 0)

    init(values: [SecretKey: String]) {
        state = Mutex(State(values: values))
    }

    var reads: Int { state.withLock { $0.reads } }
    var readOnMainThread: [Bool] { state.withLock { $0.readOnMainThread } }

    func closeGate() { state.withLock { $0.isGated = true } }

    func release() {
        state.withLock { $0.isGated = false }
        gate.signal()
    }

    func string(for key: SecretKey) throws -> String? {
        let isMain = Thread.isMainThread
        let (value, isGated) = state.withLock { state -> (String?, Bool) in
            state.reads += 1
            state.readOnMainThread.append(isMain)
            return (state.values[key], state.isGated)
        }
        if isGated {
            _ = gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds))
        }
        return value
    }

    func setString(_ value: String, for key: SecretKey) throws {
        state.withLock { $0.values[key] = value }
    }

    func removeValue(for key: SecretKey) throws {
        _ = state.withLock { $0.values.removeValue(forKey: key) }
    }
}
