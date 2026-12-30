import Foundation
import ScanSpaceKit

/// The pages of the Settings properties dialog.
enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general
    case backup
    case ai
    case layoutChecks
    case diagnostics
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .backup: "Backup"
        case .ai: "AI"
        case .layoutChecks: "Layout checks"
        case .diagnostics: "Diagnostics"
        case .about: "About"
        }
    }
}

/// Help text of the model field.
enum SettingsModelText {
    static let help =
        "Model id sent to the Messages API. Leave empty to use the default, \(AppSettings.defaultClaudeModel). "
        + "claude-opus-5-6 also works, but needs 30-day data retention in your Anthropic organisation."
}

/// Texts of the Diagnostics page that are worth a test.
enum SettingsDiagnosticsText {
    static let copied = "Performance report copied to the clipboard."
    static let debugNote =
        "Debug builds (run from Xcode with the \"ScanSpace\" scheme) are several times slower than the real app. "
        + "To judge speed, run the \"ScanSpace Release\" scheme."
    static let overlayNote = "The overlay shows the frame rate and the slowest operations over every screen."
}
