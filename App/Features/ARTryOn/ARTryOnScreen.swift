import SwiftUI
import UIKit
import ScanSpaceKit

/// The AR furniture try-on (Phase 10, docs/adr/0008), shown as a full-screen cover over
/// the room screen: one item on the real floor, or the whole open layout laid over the room.
///
/// Changes the layout only through "Apply to layout". In the Simulator and on devices
/// without world tracking it explains why AR is not available.
struct ARTryOnScreen: View {
    let plan: FloorPlan
    let editor: LayoutEditorViewModel?
    let unit: LengthUnit
    let furniture: FurnitureServices
    let settingsStore: any SettingsStore

    /// Made once, when the screen appears: a session owns the camera view, so it must not
    /// be built again with every re-created view struct.
    @State private var flow: ARTryOnFlow?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let flow {
                ARTryOnFlowView(
                    flow: flow, editor: editor, unit: unit, furniture: furniture, settingsStore: settingsStore
                )
            }
        }
        .statusBarHidden()
        .onAppear { makeFlowIfNeeded() }
    }

    private func makeFlowIfNeeded() {
        guard flow == nil else { return }
        flow = ARTryOnFlow(plan: plan, editor: editor, catalogDirectory: furniture.catalogStore.catalogDirectory)
    }
}

/// The session and the view model that drives it.
@MainActor
struct ARTryOnFlow {
    let session: (any ARTryOnSessionControlling)?
    let model: ARTryOnViewModel

    init(plan: FloorPlan, editor: LayoutEditorViewModel?, catalogDirectory: URL?) {
        let session = ARTryOnPlatform.makeSession(
            catalogDirectory: catalogDirectory, performance: PerformanceMonitor.shared
        )
        let placements = editor?.resolution.placements ?? []
        var names: [UUID: String] = [:]
        for resolved in placements { names[resolved.id] = resolved.item.name }
        let locked = placements.filter { $0.placement.isLocked }.map(\.id)
        self.session = session
        self.model = ARTryOnViewModel(
            session: session,
            cameraAuthorizer: DeviceCameraAuthorizer(),
            plan: plan,
            solids: editor?.solids ?? [],
            placementNames: names,
            lockedPlacementIDs: Set(locked)
        )
    }
}

/// The try-on once its model exists: starts and closes the session and shows the view of
/// the current phase.
private struct ARTryOnFlowView: View {
    let flow: ARTryOnFlow
    let editor: LayoutEditorViewModel?
    let unit: LengthUnit
    let furniture: FurnitureServices
    let settingsStore: any SettingsStore

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let model = flow.model
        // A container of its own: a phase change swaps what is inside it and must not count
        // as the screen disappearing, which closes the session.
        ZStack { phaseContent }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task { await model.start() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    model.sceneBecameActive()
                } else {
                    model.sceneBecameInactive()
                }
            }
            .onDisappear { model.close() }
            .keepsScreenAwake(while: { model.keepsScreenAwake })
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch flow.model.phase {
        case .checking:
            CaptureBusyScreen(caption: ARTryOnTexts.starting)
        case .unsupported:
            ARTryOnMessageScreen(
                title: ARTryOnSupport.unsupportedTitle,
                message: ARTryOnSupport.unsupportedMessage,
                kind: .info,
                onClose: { dismiss() }
            )
        case .cameraDenied:
            ARTryOnMessageScreen(
                title: CameraAccessViewModel.deniedTitle,
                message: ARTryOnTexts.cameraDeniedMessage,
                kind: .warning,
                offersSettings: true,
                onClose: { dismiss() }
            )
        case .failed(let message):
            ARTryOnMessageScreen(
                title: ARTryOnTexts.failedTitle, message: message, kind: .error, onClose: { dismiss() }
            )
        case .findingFloor, .ready, .interrupted:
            if let session = flow.session {
                ARTryOnCameraScreen(
                    session: session,
                    model: flow.model,
                    editor: editor,
                    unit: unit,
                    furniture: furniture,
                    settingsStore: settingsStore,
                    onClose: { dismiss() }
                )
            }
        }
    }
}

/// Why the try-on cannot be shown, with a way out. No camera view exists behind it.
private struct ARTryOnMessageScreen: View {
    let title: String
    let message: String
    let kind: RetroMessageKind
    var offersSettings = false
    let onClose: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        // Scrolls when the text does not fit (accessibility sizes).
        ViewThatFits(in: .vertical) {
            window
            ScrollView { window }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { RetroColor.desktop.ignoresSafeArea() }
    }

    private var window: some View {
        RetroEmptyState(title, message: message, kind: kind) {
            VStack(spacing: RetroMetrics.spacing) {
                if offersSettings {
                    Button("Open Settings") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        openURL(url)
                    }
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                }
                Button("Close", action: onClose)
                    .buttonStyle(.retro(offersSettings ? .normal : .defaultAction, fillsWidth: true))
            }
        }
    }
}

#Preview("Unsupported (Simulator)") {
    let dependencies = AppDependencies.preview()
    ARTryOnScreen(
        plan: .empty,
        editor: nil,
        unit: .cm,
        furniture: dependencies.furniture,
        settingsStore: dependencies.settingsStore
    )
}
