import SwiftUI
import ScanSpaceKit

/// The surfaces of the selected room; tapping one opens its finish below.
struct FinishSurfaceListView: View {
    let rows: [FinishSurfaceRow]
    let selected: RoomSurface
    let onSelect: (RoomSurface) -> Void

    var body: some View {
        RetroGroupBox("Surfaces") {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    FinishSurfaceRowView(row: row, isSelected: row.surface == selected) {
                        onSelect(row.surface)
                    }
                }
            }
            .retroSunkenFrame(fill: RetroColor.window)
        }
    }
}

private struct FinishSurfaceRowView: View {
    let row: FinishSurfaceRow
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: RetroMetrics.spacing) {
                swatch
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.retroCaption)
                    Text(row.finishText)
                        .font(.retroBody)
                    if let detail = row.detail {
                        Text(detail)
                            .font(.retroSmall)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: RetroMetrics.spacingSmall)
                if isSelected {
                    Image(systemName: "checkmark")
                }
            }
            .foregroundStyle(isSelected ? RetroColor.selectionText : RetroColor.text)
            .padding(.horizontal, RetroMetrics.insetPadding)
            .padding(.vertical, RetroMetrics.spacingSmall)
            .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
            .background(isSelected ? RetroColor.selection : RetroColor.window)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityValue([row.finishText, row.detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var swatch: some View {
        ZStack {
            if let color = row.color {
                Color(furnitureColor: color)
            } else {
                RetroColor.face
            }
        }
        .frame(width: 20, height: 20)
        .border(RetroColor.darkShadow, width: RetroMetrics.lineWidth)
        .accessibilityHidden(true)
    }
}
