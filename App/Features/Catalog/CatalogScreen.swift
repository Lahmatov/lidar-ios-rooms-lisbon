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
                    CatalogItemRow(
                        item: item,
                        unit: viewModel.lengthUnit,
                        catalogStore: furniture.catalogStore,
                        rowText: viewModel.rowText(for: item)
                    )
                    .equatable()
                }
            }
            .retroScreen()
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
                    .retroSheet()
            }
        }
        // White tint for the bar's own controls (Phase 7.1).
        .retroNavigationContainer()
    }

    @ToolbarContentBuilder
    private var addMenu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Custom Item", systemImage: "square.and.pencil") { sheet = .customItem }
                Button("Add IKEA Product by Link", systemImage: "link") { sheet = .ikeaImport }
            } label: {
                RetroBarLabel(systemImage: "plus", label: "Add Furniture")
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
///
/// The search field is bound to `viewModel.searchInput` (debounced by the view model, applied
/// at once on submit). Rows are plain `List` rows with stable ids; section titles are
/// header rows, so the list has no system header chrome.
struct CatalogBrowser<Row: View>: View {
    @Bindable var viewModel: CatalogViewModel
    let row: (FurnitureItem) -> Row

    @Environment(\.scenePhase) private var scenePhase

    init(viewModel: CatalogViewModel, @ViewBuilder row: @escaping (FurnitureItem) -> Row) {
        self.viewModel = viewModel
        self.row = row
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            if viewModel.hasActiveFilter {
                filterSummary
            }
            content
            statusBar
        }
        .toolbar { filterMenu }
        .task { await viewModel.load() }
        // Files may have changed while the app was in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await viewModel.load() } }
        }
        .retroMessageBox(
            "Something went wrong",
            isPresented: errorBinding,
            kind: .error,
            message: viewModel.errorMessage ?? "",
            actions: [RetroMessageBoxAction("OK", role: .defaultAction) { viewModel.dismissError() }]
        )
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: RetroMetrics.insetPadding) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(RetroColor.text)
                .accessibilityHidden(true)
            TextField("Search furniture", text: $viewModel.searchInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { viewModel.commitSearch() }
            if !viewModel.searchInput.isEmpty {
                Button {
                    viewModel.searchInput = ""
                    viewModel.commitSearch()
                } label: {
                    Image(systemName: "xmark.square")
                        .frame(minWidth: RetroMetrics.minimumHitTarget, minHeight: RetroMetrics.minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(RetroColor.text)
                .accessibilityLabel("Clear search text")
            }
        }
        .retroTextField()
        .padding(RetroMetrics.windowPadding)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            RetroBusyView("Loading catalog…")
                .frame(maxHeight: .infinity)

        case .failed(let message):
            RetroEmptyState("Can't open the catalog", message: message, kind: .warning) {
                Button("Try Again") { Task { await viewModel.load() } }
                    .buttonStyle(.retro)
            }

        case .loaded:
            loadedList
        }
    }

    private var loadedList: some View {
        List {
            ForEach(viewModel.sections) { section in
                sectionHeader(section.title)
                ForEach(section.items) { item in
                    row(item)
                        .retroListRow()
                }
                if section.kind == .ikea {
                    sectionNote(IKEAStarterCatalog.disclaimer)
                }
            }
        }
        .retroListBox()
        .scrollDismissesKeyboard(.interactively)
        .padding(.horizontal, RetroMetrics.windowPadding)
        .overlay { emptyOverlay }
        .refreshable { await viewModel.load() }
    }

    @ViewBuilder
    private var emptyOverlay: some View {
        if viewModel.catalog.isEmpty {
            RetroEmptyState(
                "No furniture yet",
                message: "Add a custom item or an IKEA product with the plus button."
            )
        } else if viewModel.hasNoMatches {
            RetroEmptyState("No matches", message: "Nothing in the catalog fits the search and filters.") {
                Button("Clear search and filters") { viewModel.clearFilters() }
                    .buttonStyle(.retro)
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.retroCaption)
            .foregroundStyle(RetroColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, RetroMetrics.spacingSmall)
            .accessibilityAddTraits(.isHeader)
            .listRowBackground(RetroColor.light)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: RetroMetrics.windowPadding, bottom: 0, trailing: RetroMetrics.windowPadding))
    }

    private func sectionNote(_ text: String) -> some View {
        Text(text)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(RetroColor.window)
            .listRowSeparator(.hidden)
    }

    // MARK: Status bar

    private var statusBar: some View {
        let shown = viewModel.sections.reduce(0) { $0 + $1.items.count }
        return RetroStatusBar {
            RetroStatusCell(CatalogStatusText.itemCount(shown: shown, total: viewModel.catalog.items.count))
            RetroStatusCell(viewModel.lengthUnit.symbol, expands: false)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Filters

    private var filterSummary: some View {
        HStack {
            Label(filterDescription, systemImage: "line.3.horizontal.decrease.circle.fill")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
            Spacer()
            Button("Clear") { viewModel.clearFilters() }
                .buttonStyle(.retro)
        }
        .padding(.horizontal, RetroMetrics.windowPadding)
        .padding(.bottom, RetroMetrics.spacingSmall)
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
                RetroBarLabel(
                    systemImage: viewModel.hasActiveFilter
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle",
                    label: "Filter"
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
