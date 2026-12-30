import SwiftUI
import ScanSpaceKit

/// The layout editor's commands whose result VoiceOver should confirm: duplicate,
/// lock/unlock and remove. Shared by the toolbar above the plan, the controls under it
/// and the plan's VoiceOver actions, so a command says the same thing wherever it is
/// triggered, and says nothing when it did not happen (e.g. during a layout operation).
@MainActor
enum LayoutEditAnnouncer {
    static func duplicateSelected(in viewModel: LayoutEditorViewModel) {
        guard viewModel.duplicateSelected() != nil else { return }
        post("Duplicated. The copy is selected.")
    }

    static func toggleLockSelected(in viewModel: LayoutEditorViewModel) {
        let wasLocked = viewModel.isSelectedLocked
        viewModel.toggleLockSelected()
        let isLocked = viewModel.isSelectedLocked
        guard isLocked != wasLocked else { return }
        post(isLocked ? "Locked" : "Unlocked")
    }

    static func remove(placementID id: UUID, in viewModel: LayoutEditorViewModel) {
        guard viewModel.layout?.placement(id: id) != nil else { return }
        let name = viewModel.resolution.placements.first(where: { $0.id == id })?.item.name ?? "Item"
        viewModel.removePlacement(id: id)
        // Nothing is removed while a layout operation is running or when the item is locked.
        guard viewModel.layout?.placement(id: id) == nil else { return }
        post("\(name) removed from the layout")
    }

    static func removeSelected(in viewModel: LayoutEditorViewModel) {
        guard let id = viewModel.selectedPlacementID else { return }
        remove(placementID: id, in: viewModel)
    }

    private static func post(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }
}
