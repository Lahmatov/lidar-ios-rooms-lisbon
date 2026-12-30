import Foundation
import ScanSpaceKit

/// Composition of the AI layout assistant. The API key is read from the Keychain for each
/// request inside `ClaudeLayoutAssistant`; nothing here touches it.
extension ClaudeLayoutAssistant {
    static func live(secretStore: any SecretStore, settingsStore: any SettingsStore) -> ClaudeLayoutAssistant {
        ClaudeLayoutAssistant(secrets: secretStore, settingsStore: settingsStore)
    }
}
