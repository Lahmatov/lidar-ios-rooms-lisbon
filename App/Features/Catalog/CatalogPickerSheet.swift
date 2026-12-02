import SwiftUI
import ScanSpaceKit

/// The catalog in a sheet, for choosing a piece of furniture to place in a layout.
/// Tapping an item calls `onPick` and dismisses the sheet.
struct CatalogPickerSheet: View {
    let furniture: FurnitureServices
    let onPick: @MainActor (FurnitureItem) -> Void

    @State private var viewModel: CatalogViewModel
    @Environment(\.dismiss) private var dismiss

    init(
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        onPick: @escaping @MainActor (FurnitureItem) -> Void
    ) {
        self.furniture = furniture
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
                    CatalogItemRow(item: item, unit: viewModel.lengthUnit, catalogStore: furniture.catalogStore)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Adds it to the layout")
            }
            .navigationTitle("Choose furniture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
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
