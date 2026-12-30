import SwiftUI
import ScanSpaceKit

/// The app's shell: the four sections in a `TabView` whose system tab bar is hidden, and
/// the retro taskbar in the bottom safe area in its place. Each section owns its
/// `NavigationStack` and state. A section is built when it is first shown; sections that
/// were never shown do not exist, so the Catalog and Settings view models are created on
/// demand, not at launch.
struct RootTabView: View {
    let model: AppModel

    @State private var selection = AppSection.initial
    @State private var builtSections: Set<AppSection> = [AppSection.initial]

    @Environment(\.scenePhase) private var scenePhase

    /// Distance from the top safe area to below an inline navigation bar, so the overlay
    /// never covers a screen's toolbar buttons.
    private static let navigationBarClearance: CGFloat = 52

    var body: some View {
        shell
            .overlay(alignment: .topTrailing) { performanceOverlay }
            .retroPreferredAppearance()
            .environment(\.graphicsQuality, model.settings.graphicsQuality)
            .onAppear {
                PerformanceProbe.shared.isFrameRateSamplingEnabled = model.settings.showsPerformanceOverlay
            }
            .task {
                // NOTE: The root's first `.task` runs right after the first frame was
                // committed (approximately); close enough for a launch time.
                await Task.yield()
                PerformanceProbe.shared.markFirstFrame()
            }
            .onChange(of: model.settings.showsPerformanceOverlay) { _, isShown in
                PerformanceProbe.shared.isFrameRateSamplingEnabled = isShown
            }
            .onChange(of: scenePhase) { _, phase in
                PerformanceProbe.shared.setSceneActive(phase == .active)
            }
            .onChange(of: selection) { _, newValue in
                builtSections = AppSection.built(builtSections, selected: newValue)
            }
    }

    // MARK: Shell

    private var shell: some View {
        TabView(selection: $selection) {
            sectionTab(.objects)
            sectionTab(.rooms)
            sectionTab(.catalog)
            sectionTab(.settings)
        }
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            RetroTaskbar(items: taskbarItems, selection: $selection)
        }
    }

    private func sectionTab(_ section: AppSection) -> some TabContent<AppSection> {
        Tab(section.title, systemImage: section.systemImage, value: section) {
            sectionContent(section)
                // The preference flows up from a tab's content to the `TabView`, so it is
                // set here; on the `TabView` itself it would not reach its own bar.
                .toolbar(.hidden, for: .tabBar)
        }
    }

    private var taskbarItems: [RetroTaskbarItem<AppSection>] {
        AppSection.allCases.map {
            RetroTaskbarItem($0.title, pixelIcon: $0.pixelIcon, systemImage: $0.systemImage, value: $0)
        }
    }

    /// Nothing for a section that was never shown. While an import is prepared and
    /// committed, the sections that show data are replaced, so their editors are gone
    /// before the commit; afterwards `dataEpoch` rebuilds them from disk.
    // NOTE: verify on a device that a hidden tab's screens are really torn down while the
    // import runs on the Settings tab.
    @ViewBuilder
    private func sectionContent(_ section: AppSection) -> some View {
        if builtSections.contains(section) || selection == section {
            if section == .settings {
                SettingsScreen(
                    viewModel: model.settings,
                    backup: model.backup,
                    scanCounts: { model.loadedScanCounts }
                )
            } else if model.backup.isRestoring || model.backup.needsRestart {
                RestoreInProgressScreen(title: section.title, needsRestart: model.backup.needsRestart)
            } else {
                dataSection(section)
                    .id(model.dataEpoch)
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func dataSection(_ section: AppSection) -> some View {
        switch section {
        case .objects:
            ScanListScreen(viewModel: model.objects, dependencies: model.dependencies, backup: model.backup)
        case .rooms:
            ScanListScreen(viewModel: model.rooms, dependencies: model.dependencies, backup: model.backup)
        case .catalog:
            CatalogScreen(
                furniture: model.dependencies.furniture,
                settingsStore: model.dependencies.settingsStore
            )
        case .settings:
            EmptyView()
        }
    }

    // MARK: Overlay

    @ViewBuilder
    private var performanceOverlay: some View {
        if model.settings.showsPerformanceOverlay {
            PerformanceOverlayWindow { model.settings.showsPerformanceOverlay = false }
                .padding(.horizontal, RetroMetrics.spacing)
                .padding(.top, Self.navigationBarClearance)
        }
    }
}

#Preview {
    RootTabView(model: AppModel(dependencies: .preview(scans: [.object: ["Mug", "Vase"]])))
}
