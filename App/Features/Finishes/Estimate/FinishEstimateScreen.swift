import SwiftUI
import ScanSpaceKit

/// The material estimate of a room scan (Phase 8): rows by room and the consolidated
/// shopping list, with prices, assumptions and the export buttons. Pushed on the room
/// screen's navigation stack.
struct FinishEstimateScreen: View {
    @State private var viewModel: FinishEstimateViewModel

    /// - Parameters:
    ///   - scanName: the room scan's name (title of the exports).
    ///   - plan: the plan the finishes belong to.
    ///   - scannedPlan: the scan when `plan` is changed from it, for the wall works.
    ///   - document: the finishes as they are now (unsaved edits included).
    ///   - furniture: the selected layout's items (`FinishEstimator.furnitureInputs`);
    ///     empty when there is no layout. The screen offers to include them.
    ///   - settingsStore: for the length unit.
    init(
        scanName: String,
        plan: FloorPlan,
        scannedPlan: FloorPlan? = nil,
        document: FinishesDocument,
        furniture: [FurnitureCostInput],
        settingsStore: any SettingsStore
    ) {
        _viewModel = State(initialValue: FinishEstimateViewModel(
            scanName: scanName,
            plan: plan,
            scannedPlan: scannedPlan,
            document: document,
            furniture: furniture,
            settingsStore: settingsStore
        ))
    }

    var body: some View {
        Group {
            switch viewModel.state {
            case .loading:
                RetroBusyView("Calculating the estimate…")
            case .ready:
                FinishEstimatePage(viewModel: viewModel)
            }
        }
        .retroScreen()
        .navigationTitle("Estimate")
        // Runs for the first build and again when the furniture switch changes.
        .task(id: viewModel.includesFurniture) { await viewModel.build() }
    }
}

/// The scrolling content of a calculated estimate.
private struct FinishEstimatePage: View {
    @Bindable var viewModel: FinishEstimateViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                if viewModel.offersFurniture {
                    Toggle("Include furniture from the layout", isOn: $viewModel.includesFurniture)
                        .toggleStyle(.retroCheckbox)
                }
                if viewModel.content.isEmpty {
                    FinishEstimateEmptyView()
                    // Walls can be changed before any finish is chosen.
                    if !viewModel.content.wallWorks.isEmpty {
                        wallWorksAndExport
                    }
                } else {
                    estimate
                }
            }
            .padding(RetroMetrics.screenMargin)
        }
    }

    @ViewBuilder
    private var estimate: some View {
        let content = viewModel.content
        VStack(alignment: .leading, spacing: 0) {
            RetroTabStrip(
                "Estimate view",
                selection: $viewModel.tab,
                tabs: [
                    RetroTabItem("By Room", value: FinishEstimateViewModel.Tab.byRoom),
                    RetroTabItem("Shopping List", value: FinishEstimateViewModel.Tab.shoppingList),
                ]
            )
            Group {
                switch viewModel.tab {
                case .byRoom:
                    FinishEstimateRoomsView(rooms: content.rooms)
                case .shoppingList:
                    FinishEstimateShoppingView(rows: content.shopping)
                }
            }
            .retroTabPage()
        }
        FinishEstimateSummaryView(content: content)
        wallWorksAndExport
    }

    @ViewBuilder
    private var wallWorksAndExport: some View {
        if !viewModel.content.wallWorks.isEmpty {
            FinishEstimateWallWorksView(rows: viewModel.content.wallWorks)
        }
        if let input = viewModel.exportInput {
            EstimateExportSection(input: input)
        }
    }
}

private struct FinishEstimateEmptyView: View {
    var body: some View {
        RetroGroupBox("Nothing to estimate yet") {
            Text("Choose finishes for your rooms to see quantities and costs.")
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
