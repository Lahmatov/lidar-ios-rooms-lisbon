import SwiftUI
import ScanSpaceKit

/// The catalog in a sheet, for choosing a piece of furniture to place in a layout.
/// Tapping an item calls `onPick` and dismisses the sheet.
struct CatalogPickerSheet: View {
    let furniture: FurnitureServices
    /// What VoiceOver says a row does; the AR try-on picks an item without changing a layout.
    let pickHint: String
    let onPick: @MainActor (FurnitureItem) -> Void

    @State private var viewModel: CatalogViewModel
    @Environment(\.dismiss) private var dismiss

    init(
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        pickHint: String = "Adds it to the layout",
        onPick: @escaping @MainActor (FurnitureItem) -> Void
    ) {
        self.furniture = furniture
        self.pickHint = pickHint
        self.onPick = onPick
        _viewModel = State(initialValue: CatalogViewModel(furniture: furniture, settingsStore: settingsStore))
    }

    var body: some View {
        NavigationStack {
            CatalogBrowser(viewModel: viewModel) { item in
                Button {
                    onPick(item)
                    dismiss()
                } label: {
                    CatalogItemRow(
                        item: item,
                        unit: viewModel.lengthUnit,
                        catalogStore: furniture.catalogStore,
                        rowText: viewModel.rowText(for: item)
                    )
                    .equatable()
                }
                .buttonStyle(.plain)
                .accessibilityHint(pickHint)
            }
            .retroScreen()
            .navigationTitle("Choose Furniture")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RetroBarButton("Cancel") { dismiss() }
                }
            }
        }
        .retroNavigationContainer()
        .retroSheet()
    }
}

#Preview {
    let dependencies = AppDependencies.preview()
    CatalogPickerSheet(
        furniture: dependencies.furniture,
        settingsStore: dependencies.settingsStore,
        onPick: { _ in }
    )
}
