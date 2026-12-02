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
/// 44 pt button with a VoiceOver label. The selected preset is marked by a filled
/// background and the selected trait, not by colour alone.
struct FloorPlanSceneControls: View {
    let preset: Scene3DCameraPreset
    let wallMode: Scene3DWallDisplayMode
    let onSelectPreset: (Scene3DCameraPreset) -> Void
    let onSelectWallMode: (Scene3DWallDisplayMode) -> Void

    /// Apple's minimum touch target.
    private static let target: CGFloat = 44

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Scene3DCameraPreset.allCases, id: \.self) { candidate in
                presetButton(candidate)
            }
            Divider()
                .frame(height: 28)
                .padding(.horizontal, 4)
            Button {
                onSelectWallMode(wallMode.next)
            } label: {
                Image(systemName: wallMode.symbolName)
                    .frame(width: Self.target, height: Self.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Walls")
            .accessibilityValue(Text(wallMode.title))
            .accessibilityHint("Switches between cut-away, see-through and solid walls.")
        }
        .buttonStyle(.plain)
        .font(.body.weight(.semibold))
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(8)
    }

    private func presetButton(_ candidate: Scene3DCameraPreset) -> some View {
        let isSelected = candidate == preset
        return Button {
            onSelectPreset(candidate)
        } label: {
            Image(systemName: candidate.symbolName)
                .frame(width: Self.target, height: Self.target)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(candidate.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview {
    FloorPlanSceneControls(preset: .perspective, wallMode: .cutAway, onSelectPreset: { _ in }, onSelectWallMode: { _ in })
}
