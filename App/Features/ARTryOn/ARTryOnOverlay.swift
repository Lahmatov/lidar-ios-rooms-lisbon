import SwiftUI
import ScanSpaceKit

/// The camera picture with the controls on top. Every text sits on an opaque retro panel,
/// never on the picture, so its contrast does not depend on the room.
struct ARTryOnCameraScreen: View {
    let session: any ARTryOnSessionControlling
    let model: ARTryOnViewModel
    let editor: LayoutEditorViewModel?
    let unit: LengthUnit
    let furniture: FurnitureServices
    let settingsStore: any SettingsStore
    let onClose: () -> Void

    @State private var showingCatalog = false

    var body: some View {
        let model = self.model
        ZStack {
            ARTryOnCameraLayer(session: session, model: model)
            ARTryOnOverlay(
                model: model,
                editor: editor,
                unit: unit,
                onOpenCatalog: { showingCatalog = true },
                onClose: onClose
            )
            // VoiceOver reaches the guidance and the controls before the camera view.
            .accessibilitySortPriority(1)
        }
        .accessibilityElement(children: .contain)
        .background { ARTryOnAnnouncer(model: model, unit: unit) }
        .sheet(isPresented: $showingCatalog) {
            CatalogPickerSheet(
                furniture: furniture, settingsStore: settingsStore, pickHint: ARTryOnTexts.catalogPickHint
            ) { model.choose(item: $0) }
        }
        .background { ARTryOnPhotoPresenter(model: model) }
    }
}

// MARK: - Camera

/// The camera view, one VoiceOver element, with the reticle in its exact middle: that is
/// the point `floorHitAtScreenCenter()` uses.
private struct ARTryOnCameraLayer: View {
    let session: any ARTryOnSessionControlling
    let model: ARTryOnViewModel

    var body: some View {
        ARTryOnCameraView(session: session)
            .accessibilityLabel(ARTryOnTexts.cameraLabel)
            .accessibilityValue(model.cameraAccessibilityValue)
            .overlay {
                if model.showsReticle { ARTryOnReticle() }
            }
            .ignoresSafeArea()
    }
}

/// A cross in a square, drawn black with a white core so it shows on any picture.
private struct ARTryOnReticle: View {
    private static let side: CGFloat = 44
    private static let squareInset: CGFloat = 10
    private static let outerLine: CGFloat = 5
    private static let innerLine: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            var path = Path()
            path.addRect(bounds.insetBy(dx: Self.squareInset, dy: Self.squareInset))
            path.move(to: CGPoint(x: bounds.midX, y: bounds.minY))
            path.addLine(to: CGPoint(x: bounds.midX, y: bounds.maxY))
            path.move(to: CGPoint(x: bounds.minX, y: bounds.midY))
            path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.midY))
            context.stroke(path, with: .color(RetroColor.darkShadow), lineWidth: Self.outerLine)
            context.stroke(path, with: .color(RetroColor.highlight), lineWidth: Self.innerLine)
        }
        .frame(width: Self.side, height: Self.side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Announcements

/// Posts the VoiceOver announcements. Zero size, so it only observes. The view model
/// decides what is said, so one change never gives two announcements.
private struct ARTryOnAnnouncer: View {
    let model: ARTryOnViewModel
    let unit: LengthUnit

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: model.coachingText ?? model.stepText(unit: unit), initial: true) { _, _ in
                guard let text = model.nextAnnouncement(unit: unit) else { return }
                AccessibilityNotification.Announcement(text).post()
            }
            .onChange(of: model.notice) { _, notice in
                guard let notice else { return }
                AccessibilityNotification.Announcement(notice.text).post()
            }
    }
}

// MARK: - Panels

/// The title bar with the modes at the top and the panel of the current step at the bottom.
private struct ARTryOnOverlay: View {
    let model: ARTryOnViewModel
    let editor: LayoutEditorViewModel?
    let unit: LengthUnit
    let onOpenCatalog: () -> Void
    let onClose: () -> Void

    @State private var panelState = ARTryOnPanelState()

    /// The bottom panel scrolls instead of growing further, so the reticle in the middle
    /// of the screen stays free.
    private static let maximumPanelShare: CGFloat = 0.42

    var body: some View {
        GeometryReader { proxy in
            ARTryOnTopBar(model: model, onClose: onClose)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .bottom) {
                    CaptureBottomPanel {
                        ARTryOnPanelContent(
                            model: model,
                            panelState: panelState,
                            editor: editor,
                            unit: unit,
                            onOpenCatalog: onOpenCatalog
                        )
                    }
                    .frame(maxHeight: proxy.size.height * Self.maximumPanelShare, alignment: .bottom)
                }
        }
        // Inside the safe area: clear of the Dynamic Island and the home indicator.
        .padding(RetroMetrics.windowPadding)
        .onChange(of: model.alignmentStep) { _, step in
            // A tap on the small plan changes the corner that is marked next.
            panelState.cornerSlot = step == .markSecond ? .second : .first
        }
        .modifier(ARTryOnApplyDialog(model: model, editor: editor, panelState: panelState))
    }
}

private struct ARTryOnTopBar: View {
    let model: ARTryOnViewModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: RetroMetrics.spacingTight) {
            RetroTitleBar(title: ARTryOnTexts.screenTitle, onClose: onClose)
            // NOTE: verify on a device with the largest text sizes that the second layout
            // is chosen when the tabs and the button do not fit side by side.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: RetroMetrics.spacing) {
                    modeTabs
                    photoButton
                        .fixedSize()
                }
                // Large text: the button goes below the tabs instead of taking their width.
                VStack(alignment: .trailing, spacing: RetroMetrics.spacingTight) {
                    modeTabs
                    photoButton
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(retroBorderWidth(.raised) + RetroMetrics.spacingTight)
        .retroBevel(.raised, fill: RetroColor.face)
    }

    private var modeTabs: some View {
        let model = self.model
        return RetroTabStrip(
            ARTryOnTexts.modesTitle,
            selection: Binding(get: { model.mode }, set: { model.setMode($0) }),
            tabs: ARTryOnMode.allCases.map { RetroTabItem($0.title, value: $0) }
        )
    }

    private var photoButton: some View {
        let model = self.model
        return Button(ARTryOnTexts.photoButton) {
            Task { await model.takePhoto() }
        }
        .buttonStyle(.retro)
        .disabled(!model.canTakePhoto)
        .accessibilityLabel(ARTryOnTexts.photoAccessibilityLabel)
    }
}

/// What the bottom panel shows: advice, the current step, the last message and, when
/// ready, the controls of the mode.
private struct ARTryOnPanelContent: View {
    let model: ARTryOnViewModel
    let panelState: ARTryOnPanelState
    let editor: LayoutEditorViewModel?
    let unit: LengthUnit
    let onOpenCatalog: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            if let coaching = model.coachingText {
                RetroHint(coaching)
            }
            if let note = model.thermalNote {
                RetroHint(note)
            }
            if let step = model.stepText(unit: unit) {
                ARTryOnStepText(text: step, isWarning: needsWarning)
            }
            if let notice = model.notice {
                ARTryOnStepText(text: notice.text, isWarning: true)
            }
            if model.phase == .ready {
                switch model.mode {
                case .placeItem:
                    ARTryOnPlaceControls(model: model, editor: editor, unit: unit, onOpenCatalog: onOpenCatalog)
                case .wholeLayout:
                    if model.hasLayoutItems {
                        ARTryOnAlignmentPanel(
                            model: model, panelState: panelState, canApply: editor != nil, unit: unit
                        )
                    }
                }
                ARTryOnOcclusionSwitch(model: model)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var needsWarning: Bool {
        guard model.mode == .wholeLayout else { return false }
        switch model.alignmentStep {
        case .aligned(let solution): return solution.needsWarning
        case .failed: return true
        case .notStarted, .markFirst, .markSecond: return false
        }
    }
}

/// A line of the panel; a warning also has the triangle, so it is not shown by colour or
/// wording alone.
struct ARTryOnStepText: View {
    let text: String
    var isWarning = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RetroMetrics.spacing) {
            if isWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .accessibilityLabel("Warning")
            }
            Text(text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.retroBody)
        .foregroundStyle(RetroColor.text)
        .accessibilityElement(children: .combine)
    }
}

/// The occlusion switch, with the reason when it cannot be used.
private struct ARTryOnOcclusionSwitch: View {
    let model: ARTryOnViewModel

    var body: some View {
        let model = self.model
        let reason = model.occlusionUnavailableReason
        VStack(alignment: .leading, spacing: 0) {
            Toggle(
                ARTryOnTexts.occlusionTitle,
                isOn: Binding(get: { model.isOcclusionOn }, set: { model.setOcclusion($0) })
            )
            .toggleStyle(.retroCheckbox)
            .disabled(reason != nil)
            if let reason {
                RoomListFootnote(text: reason)
            }
        }
    }
}
