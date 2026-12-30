import SwiftUI
import ScanSpaceKit

/// Opens the Edit Plan mode from the 2D pane. Disabled while the edit file cannot be used;
/// `PlanEditBlockedNote` says why.
struct PlanEditStartButton: View {
    let model: PlanEditorViewModel
    /// Runs before the mode starts (the room drops its furniture selection).
    let onStart: () -> Void

    var body: some View {
        let blockedReason = model.canEdit ? nil : model.notice?.message
        Button {
            onStart()
            model.showsScannedPlan = false
            model.beginEditing()
            AccessibilityNotification.Announcement(PlanEditScreenText.modeStarted(toolHint: model.tool.hint)).post()
        } label: {
            Label(PlanEditScreenText.editPlan, systemImage: "pencil")
        }
        .buttonStyle(.retro)
        .disabled(!model.canEdit)
        .accessibilityHint(blockedReason ?? "Correct walls, doors and windows, or plan new ones.")
    }
}

/// The head of the Edit Plan mode: a navy title bar with Undo, Redo, Reset and Done, and
/// the tools under it. Reads the tool and the undo state, never the live preview.
struct PlanEditToolbar: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingTight) {
            PlanEditModeBar(model: model, typing: typing)
            PlanEditToolStrip(model: model, typing: typing)
        }
    }
}

/// The banner that shows the mode is on.
private struct PlanEditModeBar: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: RetroMetrics.spacingTight))
        layout {
            Text(PlanEditScreenText.editingTitle)
                .font(.retroTitle)
                .foregroundStyle(RetroColor.titleText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            ViewThatFits(in: .horizontal) {
                buttons
                ScrollView(.horizontal, showsIndicators: false) { buttons }
            }
            // The buttons get their width first; the title wraps if it has to.
            .layoutPriority(1)
        }
        .padding(.leading, RetroMetrics.insetPadding)
        .padding(.trailing, RetroMetrics.spacingTight)
        .background(RetroColor.titleBarGradient(isActive: true))
    }

    private var buttons: some View {
        // Nobody should undo an edit they cannot see.
        let isShowingScan = model.isShowingScan
        return HStack(spacing: RetroMetrics.spacingTight) {
            Button { run { model.undo() } } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndo || isShowingScan)
                .accessibilityLabel("Undo")
            Button { run { model.redo() } } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedo || isShowingScan)
                .accessibilityLabel("Redo")
            Button { run { model.requestReset() } } label: { Text(PlanEditScreenText.reset).lineLimit(1) }
                .disabled(!model.isChangedFromScan)
                .accessibilityLabel(PlanEditScreenText.resetSpoken)
            Button { run { model.endEditing() } } label: {
                Text(PlanEditScreenText.done).fontWeight(.bold).lineLimit(1)
            }
            .accessibilityHint("Leaves Edit Plan. Your changes are kept.")
        }
        .buttonStyle(.retro(.titleBar))
    }

    private func run(_ command: () -> Void) {
        typing.run(in: model, command)
    }
}

/// The six tools. The active one is pressed in and marked as selected for VoiceOver.
private struct PlanEditToolStrip: View {
    let model: PlanEditorViewModel
    let typing: PlanEditTypingSession

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip
            // Large text: the tools scroll sideways instead of being cut off.
            ScrollView(.horizontal, showsIndicators: false) { strip }
        }
        .disabled(model.isShowingScan)
    }

    private var strip: some View {
        let selected = model.tool
        return RetroToolbar {
            ForEach(PlanEditTool.allCases) { tool in
                Button {
                    typing.run(in: model) { model.setTool(tool) }
                } label: {
                    VStack(spacing: RetroMetrics.spacingTight) {
                        Image(systemName: tool.systemImage)
                            .font(.body)
                        Text(tool.title)
                            .font(.caption2)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .buttonStyle(.retro(.toolbar, isOn: tool == selected))
                .accessibilityLabel(tool.accessibilityLabel)
                .accessibilityHint(tool.hint)
                .accessibilityAddTraits(tool == selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Plan tools")
    }
}

extension PlanEditTool {
    var systemImage: String {
        switch self {
        case .select: "cursorarrow"
        case .addWall: "line.diagonal"
        case .addDoor: "door.left.hand.open"
        case .addWindow: "window.vertical.closed"
        case .addOpening: "rectangle.dashed"
        case .delete: "trash"
        }
    }
}

/// The status line under the plan: what to do with the active tool.
struct PlanEditHintLine: View {
    let model: PlanEditorViewModel

    var body: some View {
        RetroStatusCell(PlanEditScreenText.hint(toolHint: model.tool.hint, showsScan: model.isShowingScan))
    }
}

// MARK: - Status bar

/// The bar at the bottom of the screen in the Edit Plan mode: why the last edit was
/// refused, else what the last edit did. Under the panel, so a message never moves the
/// plan under the finger. The only view that shows these texts.
struct PlanEditStatusBar: View {
    let model: PlanEditorViewModel

    var body: some View {
        if let error = model.errorMessage {
            RetroStatusBar { errorCell(error) }
        } else if let status = model.statusMessage {
            RetroStatusBar { RetroStatusCell(status) }
        }
    }

    private func errorCell(_ text: String) -> some View {
        Button {
            model.dismissError()
        } label: {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.errorText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, RetroMetrics.insetPadding)
                .padding(.vertical, RetroMetrics.spacingSmall)
                .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
                .retroBevel(.thinSunken, fill: RetroColor.face)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Problem: \(text)")
        .accessibilityHint("Dismisses the message.")
    }
}
