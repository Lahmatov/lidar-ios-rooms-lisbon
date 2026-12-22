import SwiftUI
import ScanSpaceKit

/// Review of the assistant's proposal before anything is stored: the layout on the plan
/// (2D with problems marked, or 3D), the summary, the reasons per item, the problems that
/// remain, the IKEA total and the four decisions. Pushed inside the sheet's `NavigationStack`.
///
/// Phase 7: retro tabs for 2D / 3D, group boxes, the problems in a list box, decision
/// buttons in a row that stacks at large text sizes, message boxes for the confirmation
/// and a name dialog for "Save as new". The texts are made once per proposal
/// (`ProposalReview`), the plan overlay draws once per proposal and plan size.
struct LayoutProposalPreviewScreen: View {
    @Bindable var model: LayoutAssistantViewModel
    let plan: FloorPlan
    let unit: LengthUnit
    let catalogDirectory: URL?
    let scanName: String

    @State private var viewMode: ProposalViewMode = .plan2D
    @State private var showingSaveAsNew = false
    @State private var newLayoutName = ""
    /// The question on screen, kept while the box goes away (the model clears it first).
    @State private var presentedConfirmation: LayoutAssistantConfirmation?
    @State private var showingConfirmation = false
    @State private var confirmTapped = false
    @State private var reviewMemo = ProposalReviewMemo()

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        Group {
            if let preview = model.preview {
                content(preview)
            } else {
                // The proposal was accepted or rejected; the screen closes itself.
                ProgressView()
                    .progressViewStyle(.retro)
                    .frame(maxWidth: RetroMetrics.dialogMaxWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .retroScreen()
        .navigationTitle("Proposal")
        .onChange(of: model.preview == nil) { _, isGone in
            if isGone { dismiss() }
        }
        .onChange(of: model.confirmation) { _, confirmation in
            if let confirmation {
                confirmTapped = false
                presentedConfirmation = confirmation
            }
            showingConfirmation = confirmation != nil
        }
        .onChange(of: showingConfirmation) { wasShowing, isShowing in
            // Closed without a choice (the close button runs Cancel too): treat as Cancel.
            // After the confirm button the model is already being updated, so leave it alone.
            if wasShowing, !isShowing, !confirmTapped, model.confirmation != nil {
                model.cancelConfirmation()
            }
        }
        .retroMessageBox(
            presentedConfirmation?.title ?? "",
            isPresented: $showingConfirmation,
            kind: .warning,
            message: presentedConfirmation?.message,
            actions: confirmationActions
        )
        .retroDialog(isPresented: $showingSaveAsNew) {
            LayoutNameEntryWindow(
                title: "Save As New Layout",
                message: "The current layout stays as it is.",
                name: $newLayoutName,
                onSave: {
                    let name = newLayoutName
                    Task { await model.acceptAsNewLayout(named: name) }
                },
                onDismiss: { showingSaveAsNew = false }
            )
        }
    }

    private var confirmationActions: [RetroMessageBoxAction] {
        guard let confirmation = presentedConfirmation else { return [] }
        return [
            RetroMessageBoxAction(confirmation.confirmTitle, role: .destructive) {
                confirmTapped = true
                Task { await model.confirm() }
            },
            RetroMessageBoxAction("Cancel", role: .cancel) { model.cancelConfirmation() },
        ]
    }

    // MARK: Content

    private func content(_ preview: LayoutAssistantPreview) -> some View {
        let review = reviewMemo.review(for: preview, locale: locale)
        return VStack(spacing: 0) {
            RetroTabStrip(
                "View",
                selection: $viewMode,
                tabs: ProposalViewMode.allCases.map { RetroTabItem($0.rawValue, value: $0) }
            )
            .padding(.horizontal, RetroMetrics.windowPadding)
            .padding(.top, RetroMetrics.windowPadding)
            ProposalViewerPage(
                mode: viewMode,
                preview: preview,
                plan: plan,
                unit: unit,
                catalogDirectory: catalogDirectory,
                scanName: scanName,
                planSummary: review.planSummary
            )
            .padding(.horizontal, RetroMetrics.windowPadding)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                    ProposalReviewGroups(review: review)
                    ProposalDecisionButtons(model: model) {
                        newLayoutName = model.suggestedNewLayoutName
                        showingSaveAsNew = true
                    }
                }
                .padding(RetroMetrics.windowPadding)
            }
            .disabled(model.isApplying)
        }
    }
}

/// The preview's 2D / 3D tabs.
enum ProposalViewMode: String, CaseIterable, Identifiable, Sendable {
    case plan2D = "2D"
    case model3D = "3D"

    var id: String { rawValue }
}

// MARK: - Viewer

/// The page under the tabs: the plan with the proposal on it, or the 3D view.
private struct ProposalViewerPage: View {
    let mode: ProposalViewMode
    let preview: LayoutAssistantPreview
    let plan: FloorPlan
    let unit: LengthUnit
    let catalogDirectory: URL?
    let scanName: String
    let planSummary: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let share: CGFloat = dynamicTypeSize.isAccessibilitySize ? 0.3 : 0.4
        Group {
            switch mode {
            case .plan2D:
                FloorPlan2DView(
                    plan: plan,
                    unit: unit,
                    showsObjects: false,
                    planAccessibilityLabel: "2D plan of the proposed layout for \(scanName)",
                    planAccessibilityValue: planSummary
                )
                .planOverlay { transform in
                    ProposalPlanOverlayView(preview: preview, transform: transform)
                        .equatable()
                }
                .retroSunkenFrame(fill: RetroColor.window)
                .containerRelativeFrame(.vertical) { length, _ in length * share }
            case .model3D:
                ProposalScene3DPane(
                    plan: plan,
                    solids: preview.highlightedSolids,
                    catalogDirectory: catalogDirectory,
                    scanName: scanName,
                    planSummary: planSummary,
                    share: share
                )
            }
        }
        .padding(RetroMetrics.windowPadding + retroBorderWidth(.raised))
        .frame(maxWidth: .infinity)
        .retroBevel(.raised, fill: RetroColor.face)
    }
}

/// The proposal in 3D (problems as red boxes) with its control bar.
private struct ProposalScene3DPane: View {
    let plan: FloorPlan
    let solids: [PlacedFurnitureSolid]
    let catalogDirectory: URL?
    let scanName: String
    let planSummary: String
    let share: CGFloat

    @State private var viewerRequest: ViewerCommandRequest?

    var body: some View {
        VStack(spacing: RetroMetrics.spacing) {
            FloorPlan3DView(
                plan: plan,
                showsObjects: false,
                commandRequest: viewerRequest,
                placedFurniture: solids,
                catalogDirectory: catalogDirectory,
                // The scene is one VoiceOver element; the camera and wall buttons drawn on
                // top of it stay separate elements.
                sceneAccessibility: FloorPlanSceneAccessibility(
                    label: "3D view of the proposed layout for \(scanName)",
                    value: planSummary,
                    onAdjust: { direction in
                        switch direction {
                        case .increment: send(.rotateRight)
                        case .decrement: send(.rotateLeft)
                        @unknown default: break
                        }
                    }
                )
            )
            .retroSunkenFrame(fill: RetroColor.desktop)
            .containerRelativeFrame(.vertical) { length, _ in length * share }
            .accessibilityElement(children: .contain)
            ViewerControlBar { send($0) }
        }
    }

    private func send(_ command: ViewerCommand) {
        viewerRequest = ViewerCommandRequest(id: (viewerRequest?.id ?? 0) + 1, command: command)
    }
}

// MARK: - Groups

/// Summary, checks, reasons and the IKEA total, from the prepared review.
private struct ProposalReviewGroups: View {
    let review: ProposalReview

    var body: some View {
        if !review.summary.isEmpty {
            RetroGroupBox("Summary") {
                Text(verbatim: review.summary)
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        RetroGroupBox("Checks") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                LayoutViolationList(checks: review.checks)
                RoomListFootnote(text: "Items with problems are outlined with a dashed line and a warning sign on the plan.")
            }
        }
        if !review.reasons.isEmpty {
            RetroGroupBox("Why here") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    ForEach(review.reasons) { row in
                        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                            Text(verbatim: row.name).font(.retroCaption)
                            Text(verbatim: row.reason).font(.retroSmall)
                        }
                        .foregroundStyle(RetroColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.accessibilityLabel)
                    }
                }
            }
        }
        if let price = review.price {
            RetroGroupBox("IKEA total") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                    ForEach(price.lines) { line in
                        RoomValueLine(title: line.countText, value: line.amountText, isEmphasized: true)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("IKEA total, \(line.countText)")
                            .accessibilityValue(line.amountText)
                    }
                    if let unpriced = price.unpricedText {
                        Text(unpriced)
                            .font(.retroBody)
                            .foregroundStyle(RetroColor.text)
                    }
                    RoomListFootnote(
                        text: "Prices as saved in the catalog. Different currencies are listed separately, never converted."
                    )
                }
            }
        }
    }
}

// MARK: - Decisions

/// Accept, Save as new, Tweak manually and Reject: one row when it fits, two rows of two,
/// or a column at large text sizes.
private struct ProposalDecisionButtons: View {
    let model: LayoutAssistantViewModel
    let onSaveAsNew: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RetroMetrics.spacing) {
                    accept
                    saveAsNew
                    tweak
                    reject
                }
                VStack(spacing: RetroMetrics.spacing) {
                    HStack(spacing: RetroMetrics.spacing) {
                        accept
                        saveAsNew
                    }
                    HStack(spacing: RetroMetrics.spacing) {
                        tweak
                        reject
                    }
                }
                VStack(spacing: RetroMetrics.spacing) {
                    accept
                    saveAsNew
                    tweak
                    reject
                }
            }
            if model.isApplying {
                RoomListFootnote(text: "Saving…")
            }
        }
    }

    private var accept: some View {
        Button {
            Task { await model.accept() }
        } label: {
            Label("Accept", systemImage: "checkmark.circle.fill")
        }
        .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        .accessibilityHint("Uses this layout in the room.")
    }

    private var saveAsNew: some View {
        Button(action: onSaveAsNew) {
            Label("Save As…", systemImage: "plus.square.on.square")
        }
        .buttonStyle(.retro(.normal, fillsWidth: true))
        .accessibilityHint("Keeps the current layout and adds this one next to it.")
    }

    private var tweak: some View {
        Button {
            Task { await model.tweakManually() }
        } label: {
            Label("Tweak Manually", systemImage: "hand.draw")
        }
        .buttonStyle(.retro(.normal, fillsWidth: true))
        .accessibilityHint("Opens this proposal as an unsaved draft you can move around.")
    }

    private var reject: some View {
        Button {
            model.reject()
        } label: {
            Label("Discard", systemImage: "xmark.circle")
        }
        .buttonStyle(.retro(.normal, fillsWidth: true))
    }
}
