import SwiftUI
import ScanSpaceKit

/// The Catalog tab: browse, search and filter furniture, open an item, add a custom item or
/// an IKEA product by link. Owns its `NavigationStack`.
struct CatalogScreen: View {
    private enum Sheet: String, Identifiable {
        case customItem
        case ikeaImport

        var id: String { rawValue }
    }

    let furniture: FurnitureServices
    let settingsStore: any SettingsStore

    // NOTE: `State(initialValue:)` keeps only the first instance, so re-created view structs
    // build throw-away view models that are never loaded.
    @State private var viewModel: CatalogViewModel
    /// Item ids of the pushed detail screens. Looking the item up again keeps the detail
    /// screen current after an edit.
    @State private var path: [UUID] = []
    @State private var sheet: Sheet?

    init(furniture: FurnitureServices, settingsStore: any SettingsStore) {
        self.furniture = furniture
        self.settingsStore = settingsStore
        _viewModel = State(initialValue: CatalogViewModel(furniture: furniture, settingsStore: settingsStore))
    }

    var body: some View {
        NavigationStack(path: $path) {
            CatalogBrowser(viewModel: viewModel) { item in
                NavigationLink(value: item.id) {
                    CatalogItemRow(item: item, unit: viewModel.lengthUnit, catalogStore: furniture.catalogStore)
                }
            }
            .navigationTitle("Catalog")
            .toolbar { addMenu }
            .navigationDestination(for: UUID.self) { id in
                FurnitureItemDetailScreen(
                    itemID: id,
                    viewModel: viewModel,
                    furniture: furniture,
                    settingsStore: settingsStore
                )
            }
            .sheet(item: $sheet) { sheet in
                sheetContent(sheet)
            }
        }
    }

    @ToolbarContentBuilder
    private var addMenu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Custom item", systemImage: "square.and.pencil") { sheet = .customItem }
                Button("Add IKEA product by link", systemImage: "link") { sheet = .ikeaImport }
            } label: {
                Label("Add furniture", systemImage: "plus")
            }
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .customItem:
            FurnitureItemEditorSheet(
                viewModel: FurnitureItemEditorViewModel(furniture: furniture, settingsStore: settingsStore),
                onSaved: { _ in reload() }
            )
        case .ikeaImport:
            IKEAImportSheet(
                furniture: furniture,
                settingsStore: settingsStore,
                onSaved: { _ in reload() }
            )
        }
    }

    private func reload() {
        Task { await viewModel.load() }
    }
}

/// The searchable, filterable, sectioned list shared by the Catalog tab and the picker.
/// `row` builds the content of one row (a `NavigationLink` or a `Button`).
struct CatalogBrowser<Row: View>: View {
    @Bindable var viewModel: CatalogViewModel
    let row: (FurnitureItem) -> Row

    @Environment(\.scenePhase) private var scenePhase

    init(viewModel: CatalogViewModel, @ViewBuilder row: @escaping (FurnitureItem) -> Row) {
        self.viewModel = viewModel
        self.row = row
    }

    var body: some View {
        content
            .searchable(text: $viewModel.query.searchText, prompt: "Search furniture")
            .toolbar { filterMenu }
            .task { await viewModel.load() }
            // Files may have changed while the app was in the background.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await viewModel.load() } }
            }
            .alert("Something went wrong", isPresented: errorBinding) {
                Button("OK", role: .cancel) { viewModel.dismissError() }
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView("Loading catalog…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            ContentUnavailableView {
                Label("Can't open the catalog", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await viewModel.load() } }
                    .buttonStyle(.bordered)
            }

        case .loaded:
            loadedList
        }
    }

    private var loadedList: some View {
        List {
            if viewModel.hasActiveFilter {
                Section { filterSummary }
            }
            ForEach(viewModel.sections) { section in
                Section {
                    ForEach(section.items) { item in
                        row(item)
                    }
                } header: {
                    Text(section.title)
                } footer: {
                    if section.kind == .ikea {
                        Text(IKEAStarterCatalog.disclaimer)
                    }
                }
            }
        }
        .overlay {
            if viewModel.catalog.isEmpty {
                ContentUnavailableView(
                    "No furniture yet",
                    systemImage: "sofa",
                    description: Text("Add a custom item or an IKEA product with the plus button.")
                )
            } else if viewModel.hasNoMatches {
                ContentUnavailableView {
                    Label("No matches", systemImage: "magnifyingglass")
                } description: {
                    Text("Nothing in the catalog fits the search and filters.")
                } actions: {
                    Button("Clear search and filters") { viewModel.clearFilters() }
                        .buttonStyle(.bordered)
                }
            }
        }
        .refreshable { await viewModel.load() }
    }

    // MARK: Filters

    private var filterSummary: some View {
        HStack {
            Label(filterDescription, systemImage: "line.3.horizontal.decrease.circle.fill")
                .font(.subheadline)
            Spacer()
            Button("Clear") { viewModel.clearFilters() }
                .font(.subheadline)
                .buttonStyle(.borderless)
        }
        .accessibilityElement(children: .combine)
    }

    private var filterDescription: String {
        var parts: [String] = []
        if let category = viewModel.query.category { parts.append(category.displayName) }
        if let source = viewModel.query.source { parts.append(source.displayName) }
        if !viewModel.query.searchText.isEmpty { parts.append("“\(viewModel.query.searchText)”") }
        return "Showing: " + parts.joined(separator: ", ")
    }

    @ToolbarContentBuilder
    private var filterMenu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Category", selection: $viewModel.query.category) {
                    Text("All categories").tag(FurnitureCategory?.none)
                    ForEach(FurnitureCategory.allCases, id: \.self) { category in
                        Text(category.displayName).tag(FurnitureCategory?.some(category))
                    }
                }
                Picker("Source", selection: $viewModel.query.source) {
                    Text("All sources").tag(FurnitureSource?.none)
                    ForEach(FurnitureSource.allCases, id: \.self) { source in
                        Text(source.displayName).tag(FurnitureSource?.some(source))
                    }
                }
                if viewModel.hasActiveFilter {
                    Button("Clear search and filters", systemImage: "xmark.circle") { viewModel.clearFilters() }
                }
            } label: {
                Label(
                    "Filter",
                    systemImage: viewModel.hasActiveFilter
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle"
                )
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.dismissError() } }
        )
    }
}

#Preview {
    let dependencies = AppDependencies.preview()
    CatalogScreen(furniture: dependencies.furniture, settingsStore: dependencies.settingsStore)
}
