import Observation
import SwiftUI
import ScanSpaceKit

/// What the user is typing into the property panel, until it is applied.
///
/// The number fields do not own their text: they show the model's value unless something
/// else was typed (`text(for:shown:)`). So an applied value, undo and a new unit show up
/// at once, and a refused value stays in its field with the reason under it.
///
/// A typed value belongs to the selection it was typed for. Whatever else the user does
/// next (tap the plan, press Undo, Done or a panel button) calls `finish` first, so the
/// value is applied before the selection or the plan changes, never to another element.
@MainActor
@Observable
final class PlanEditTypingSession {
    /// The field with the keyboard.
    private(set) var focusedField: PlanEditField?
    /// Typed texts that are not applied (yet).
    private var typedTexts: [PlanEditField: String] = [:]
    /// Why the last typed value of a field was refused.
    private var refusals: [PlanEditField: String] = [:]
    /// What the typed texts belong to.
    @ObservationIgnored private var owner: PlanEditSelection?
    /// Texts that were already refused, so leaving the field after Return does not ask twice.
    @ObservationIgnored private var refusedTexts: [PlanEditField: String] = [:]

    init() {}

    /// The keyboard is up: the screen makes room for it.
    var isActive: Bool { focusedField != nil }

    /// What the field shows: the typed text, else the model's.
    func text(for field: PlanEditField, shown: String) -> String {
        typedTexts[field] ?? shown
    }

    func refusal(for field: PlanEditField) -> String? {
        refusals[field]
    }

    // MARK: Typing

    /// The keyboard moved to `field` (`nil`: it went away).
    func focus(_ field: PlanEditField?) {
        if focusedField != field { focusedField = field }
        // Coming back to a refused value and leaving it again asks once more: the reason
        // (a lock, a neighbouring wall) may be gone.
        if let field { refusedTexts[field] = nil }
    }

    /// The text of `field` changed to `text`; `shown` is the model's text.
    func type(_ text: String, for field: PlanEditField, shown: String, selection: PlanEditSelection?) {
        if owner != selection { forgetTexts() }
        owner = selection
        if refusals[field] != nil { refusals[field] = nil }
        refusedTexts[field] = nil
        let typed: String? = text == shown ? nil : text
        if typedTexts[field] != typed { typedTexts[field] = typed }
    }

    // MARK: Applying

    /// Applies what was typed into `field`, once. An emptied field goes back to the model's
    /// value. A refused text stays in the field.
    /// - Parameters:
    ///   - selection: what is selected now; a text typed for something else is dropped.
    ///   - apply: hands the text to the model and returns why it was refused, or `nil`.
    /// - Returns: `false` when the text was refused.
    @discardableResult
    func commit(_ field: PlanEditField, selection: PlanEditSelection?, apply: (String) -> String?) -> Bool {
        guard let text = typedTexts[field] else { return true }
        let isBlank = text.allSatisfy { $0.isWhitespace }
        guard owner == selection, !isBlank else {
            typedTexts[field] = nil
            refusals[field] = nil
            return true
        }
        guard refusedTexts[field] != text else { return false }
        if let reason = apply(text) {
            refusals[field] = reason
            refusedTexts[field] = text
            return false
        }
        typedTexts[field] = nil
        refusals[field] = nil
        return true
    }

    /// Forgets everything typed (another element was selected, the panel closed).
    func reset() {
        forgetTexts()
        if focusedField != nil { focusedField = nil }
    }

    /// Forgets the texts of another selection; keeps the keyboard's field.
    func selectionDidChange(to selection: PlanEditSelection?) {
        guard owner != selection else { return }
        forgetTexts()
    }

    private func forgetTexts() {
        owner = nil
        refusedTexts = [:]
        if !typedTexts.isEmpty { typedTexts = [:] }
        if !refusals.isEmpty { refusals = [:] }
    }
}

extension PlanEditTypingSession {
    /// Applies the text of `field` to the model's selection.
    /// - Returns: `false` when it was refused.
    @discardableResult
    func commit(_ field: PlanEditField, in model: PlanEditorViewModel) -> Bool {
        commit(field, selection: model.selection) { text in
            if model.setValue(text, for: field) { return nil }
            return model.errorMessage ?? PlanEditScreenText.valueRefused
        }
    }

    /// Applies what is being typed and puts the keyboard away. Call it before anything
    /// that is not typing. Does nothing when no field has the keyboard.
    /// - Returns: `false` when the typed value was refused; it stays in its field.
    @discardableResult
    func finish(in model: PlanEditorViewModel) -> Bool {
        guard let field = focusedField else { return true }
        let isApplied = commit(field, in: model)
        focusedField = nil
        KeyboardDismissal.dismiss()
        return isApplied
    }

    /// Runs a button's or a VoiceOver action's command after applying what is being typed.
    /// A refused value stops it, so the user sees the reason first; the next try goes on.
    ///
    /// Refusals are announced by `PlanEditFeedback` when the message changes. The same
    /// refusal twice in a row (another press against a locked wall) changes nothing, so it
    /// is announced here.
    func run(in model: PlanEditorViewModel, _ command: () -> Void) {
        let earlierError = model.errorMessage
        if earlierError != nil { model.dismissError() }
        if finish(in: model) { command() }
        if let error = model.errorMessage, error == earlierError {
            AccessibilityNotification.Announcement(error).post()
        }
    }
}
