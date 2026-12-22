import SwiftUI
import ScanSpaceKit

extension Scene3DCameraPreset {
    var title: LocalizedStringKey {
        switch self {
        case .top: "Top view"
        case .perspective: "Perspective view"
        case .walkthrough: "Walk-through view"
        }
    }

    // NOTE: "view.2d" and "view.3d" need SF Symbols 3 (iOS 15+), fine for iOS 18.
    var symbolName: String {
        switch self {
        case .top: "view.2d"
        case .perspective: "view.3d"
        case .walkthrough: "figure.walk"
        }
    }
}

extension Scene3DWallDisplayMode {
    var title: LocalizedStringKey {
        switch self {
        case .cutAway: "Cut away"
        case .seeThrough: "See-through"
        case .solid: "Solid"
        }
    }

    var symbolName: String {
        switch self {
        case .cutAway: "cube.transparent"
        case .seeThrough: "circle.lefthalf.filled"
        case .solid: "cube.fill"
        }
    }
}

/// The 3D view's own overlay: three camera presets and the wall display toggle, each a
/// 44 pt button with a VoiceOver label, on an opaque raised panel (Phase 7: no blur over
/// the live 3D view, which would cost a pass on every rendered frame). The selected
/// preset is drawn pressed in and carries the selected trait, not shown by colour alone.
struct FloorPlanSceneControls: View {
    let preset: Scene3DCameraPreset
    let wallMode: Scene3DWallDisplayMode
    let onSelectPreset: (Scene3DCameraPreset) -> Void
    let onSelectWallMode: (Scene3DWallDisplayMode) -> Void

    var body: some View {
        HStack(spacing: RetroMetrics.spacingTight) {
            ForEach(Scene3DCameraPreset.allCases, id: \.self) { candidate in
                presetButton(candidate)
            }
            Rectangle()
                .fill(RetroColor.shadow)
                .frame(width: RetroMetrics.lineWidth, height: Self.separatorHeight)
                .padding(.horizontal, RetroMetrics.spacingSmall)
                .accessibilityHidden(true)
            Button {
                onSelectWallMode(wallMode.next)
            } label: {
                Image(systemName: wallMode.symbolName)
            }
            .buttonStyle(.retro(.toolbar))
            .accessibilityLabel("Walls")
            .accessibilityValue(Text(wallMode.title))
            .accessibilityHint("Switches between cut-away, see-through and solid walls.")
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(RetroColor.text)
        .retroRaisedPanel(padding: RetroMetrics.spacingTight)
        .padding(RetroMetrics.windowPadding)
    }

    /// The etched separator between the presets and the wall button: a bar button's side
    /// plus its padding on both ends.
    private static let separatorHeight: CGFloat = RetroMetrics.barButtonSide + 2 * RetroMetrics.barButtonPadding

    private func presetButton(_ candidate: Scene3DCameraPreset) -> some View {
        let isSelected = candidate == preset
        return Button {
            onSelectPreset(candidate)
        } label: {
            Image(systemName: candidate.symbolName)
        }
        .buttonStyle(.retro(.toolbar, isOn: isSelected))
        .accessibilityLabel(Text(candidate.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview {
    FloorPlanSceneControls(preset: .perspective, wallMode: .cutAway, onSelectPreset: { _ in }, onSelectWallMode: { _ in })
}
