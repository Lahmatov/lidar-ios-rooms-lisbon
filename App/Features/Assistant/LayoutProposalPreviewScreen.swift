import SwiftUI
import ScanSpaceKit

/// Review of the assistant's proposal before anything is stored: the layout on the plan
/// (2D with problems marked, or 3D), the summary, the reasons per item, the problems that
/// remain, the IKEA total and the four decisions. Pushed inside the sheet's `NavigationStack`.
struct LayoutProposalPreviewScreen: View {
    @Bindable var model: LayoutAssistantViewModel
    let plan: FloorPlan
    let unit: LengthUnit
    let catalogDirectory: URL?
    let scanName: String

    private enum ViewMode: String, CaseIterable, Identifiable {
        case plan2D = "2D"
        case model3D = "3D"
        var id: String { rawValue }
    }

    @State private var viewMode: ViewMode = .plan2D
    @State private var viewerRequest: ViewerCommandRequest?
    @State private var showingSaveAsNew = false
    @State private var newLayoutName = ""
    @State private var showingConfirmation = false
    @State private var confirmTapped = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    var body: some View {
        Group {
            if let preview = model.preview {
                content(preview)
            } else {
                // The proposal was accepted or rejected; the screen closes itself.
                ProgressView()
            }
        }
        .navigationTitle("Proposal")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.preview == nil) { _, isGone in
            if isGone { dismiss() }
        }
        .onChange(of: model.confirmation) { _, confirmation in
            if confirmation != nil { confirmTapped = false }
            showingConfirmation = confirmation != nil
        }
        .onChange(of: showingConfirmation) { wasShowing, isShowing in
            // Dismissed by tapping outside: treat as Cancel. After a button the model
            // is already being updated, so leave it alone.
            if wasShowing, !isShowing, !confirmTapped, model.confirmation != nil {
                model.cancelConfirmation()
            }
        }
        .confirmationDialog(
            model.confirmation?.title ?? "",
            isPresented: $showingConfirmation,
            titleVisibility: .visible,
            presenting: model.confirmation
        ) { confirmation in
            Button(confirmation.confirmTitle, role: .destructive) {
                confirmTapped = true
                Task { await model.confirm() }
            }
            Button("Cancel", role: .cancel) { model.cancelConfirmation() }
        } message: { confirmation in
            Text(verbatim: confirmation.message)
        }
        .alert("Save as new layout", isPresented: $showingSaveAsNew) {
            TextField("Name", text: $newLayoutName)
            Button("Save") {
                let name = newLayoutName
                Task { await model.acceptAsNewLayout(named: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current layout stays as it is.")
        }
    }

    // MARK: Content

    private func content(_ preview: LayoutAssistantPreview) -> some View {
        VStack(spacing: 0) {
            Picker("View", selection: $viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Text(verbatim: mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            viewer(preview)
            if viewMode == .model3D {
                ViewerControlBar { send($0) }
            }

            Form {
                summarySection(preview)
                problemsSection(preview)
                reasonsSection(preview)
                priceSection(preview)
                actionsSection
            }
            .disabled(model.isApplying)
        }
    }

    @ViewBuilder
    private func viewer(_ preview: LayoutAssistantPreview) -> some View {
        switch viewMode {
        case .plan2D:
            FloorPlan2DView(
                plan: plan,
                unit: unit,
                showsObjects: false,
                planAccessibilityLabel: "2D plan of the proposed layout for \(scanName)",
                planAccessibilityValue: Self.planSummary(preview)
            )
            .planOverlay { transform in
                ProposalPlanOverlayView(preview: preview, transform: transform)
            }
            .containerRelativeFrame(.vertical) { length, _ in
                length * (dynamicTypeSize.isAccessibilitySize ? 0.3 : 0.4)
            }
        case .model3D:
            FloorPlan3DView(
                plan: plan,
                showsObjects: false,
                commandRequest: viewerRequest,
                placedFurniture: preview.highlightedSolids,
                catalogDirectory: catalogDirectory,
                // The scene is one VoiceOver element; the camera and wall buttons drawn on
                // top of it stay separate elements.
                sceneAccessibility: FloorPlanSceneAccessibility(
                    label: "3D view of the proposed layout for \(scanName)",
                    value: Self.planSummary(preview),
                    onAdjust: { direction in
                        switch direction {
                        case .increment: send(.rotateRight)
                        case .decrement: send(.rotateLeft)
                        @unknown default: break
                        }
                    }
                )
            )
            .containerRelativeFrame(.vertical) { length, _ in
                length * (dynamicTypeSize.isAccessibilitySize ? 0.3 : 0.4)
            }
            .accessibilityElement(children: .contain)
        }
    }

    /// Count of items and problems: the plan's accessibility value.
    static func planSummary(_ preview: LayoutAssistantPreview) -> String {
        let items = preview.resolved.count
        let problems = preview.report.count
        let itemText = items == 1 ? "1 item" : "\(items) items"
        let problemText = problems == 0 ? "no problems" : (problems == 1 ? "1 problem" : "\(problems) problems")
        return "\(itemText), \(problemText). The list of problems is below."
    }

    private func send(_ command: ViewerCommand) {
        viewerRequest = ViewerCommandRequest(id: (viewerRequest?.id ?? 0) + 1, command: command)
    }

    // MARK: Sections

    @ViewBuilder
    private func summarySection(_ preview: LayoutAssistantPreview) -> some View {
        let summary = preview.proposal.summary
        if !summary.isEmpty {
            Section("Summary") {
                Text(verbatim: summary)
            }
        }
    }

    private func problemsSection(_ preview: LayoutAssistantPreview) -> some View {
        Section {
            LayoutViolationList(outcome: preview.outcome)
        } header: {
            Text("Checks")
        } footer: {
            Text("Items with problems are outlined with a dashed line and a warning sign on the plan.")
        }
    }

    @ViewBuilder
    private func reasonsSection(_ preview: LayoutAssistantPreview) -> some View {
        let rows = preview.resolved.compactMap { resolved -> (UUID, String, String)? in
            guard let reason = preview.proposal.reasons[resolved.id], !reason.isEmpty else { return nil }
            return (resolved.id, resolved.item.name, reason)
        }
        if !rows.isEmpty {
            Section("Why here") {
                ForEach(rows, id: \.0) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.1).font(.subheadline.weight(.semibold))
                        Text(verbatim: row.2).font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.1). \(row.2)")
                }
            }
        }
    }

    @ViewBuilder
    private func priceSection(_ preview: LayoutAssistantPreview) -> some View {
        let summary = preview.priceSummary
        if !summary.isEmpty {
            Section {
                ForEach(summary.totals) { total in
                    let count = total.itemCount == 1 ? "1 item" : "\(total.itemCount) items"
                    LabeledContent(count, value: total.formatted(locale: locale))
                        .fontWeight(.semibold)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("IKEA total, \(count)")
                        .accessibilityValue(total.formatted(locale: locale))
                }
                if summary.unpricedCount > 0 {
                    let noun = summary.unpricedCount == 1 ? "item has" : "items have"
                    Text("\(summary.unpricedCount) \(noun) no price.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("IKEA total")
            } footer: {
                Text("Prices as saved in the catalog. Different currencies are listed separately, never converted.")
            }
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                Task { await model.accept() }
            } label: {
                Label("Accept", systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint("Uses this layout in the room.")

            Button {
                newLayoutName = model.suggestedNewLayoutName
                showingSaveAsNew = true
            } label: {
                Label("Save as new…", systemImage: "plus.square.on.square")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Keeps the current layout and adds this one next to it.")

            Button {
                Task { await model.tweakManually() }
            } label: {
                Label("Tweak manually", systemImage: "hand.draw")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Opens this proposal as an unsaved draft you can move around.")

            Button(role: .destructive) {
                model.reject()
            } label: {
                Label("Reject", systemImage: "xmark.circle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        } footer: {
            if model.isApplying {
                Text("Saving…")
            }
        }
    }
}
