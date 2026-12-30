import SwiftUI
import UIKit
import ScanSpaceKit

/// The system colour picker (as in the catalog editor) and a few ready-made swatches.
struct FinishColorField: View {
    let color: FurnitureColor
    /// The second argument is `true` while the colour comes from the picker.
    let onChange: (FurnitureColor, Bool) -> Void

    private struct Swatch: Identifiable {
        let name: String
        let color: FurnitureColor
        var id: String { name }
    }

    private static let swatches: [Swatch] = [
        Swatch(name: "White", color: FurnitureColor(red: 0.96, green: 0.96, blue: 0.95)),
        Swatch(name: "Cream", color: FurnitureColor(red: 0.95, green: 0.91, blue: 0.80)),
        Swatch(name: "Grey", color: FurnitureColor(red: 0.66, green: 0.67, blue: 0.68)),
        Swatch(name: "Sage", color: FurnitureColor(red: 0.66, green: 0.73, blue: 0.62)),
        Swatch(name: "Blue", color: FurnitureColor(red: 0.55, green: 0.68, blue: 0.80)),
        Swatch(name: "Terracotta", color: FurnitureColor(red: 0.76, green: 0.45, blue: 0.33)),
        Swatch(name: "Oak", color: FurnitureColor(red: 0.78, green: 0.62, blue: 0.42)),
        Swatch(name: "Walnut", color: FurnitureColor(red: 0.40, green: 0.28, blue: 0.20)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            ColorPicker("Colour", selection: binding, supportsOpacity: false)
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .frame(minHeight: RetroMetrics.minimumHitTarget)
                .accessibilityValue(color.hexString)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: RetroMetrics.minimumHitTarget), spacing: RetroMetrics.spacingSmall)],
                spacing: RetroMetrics.spacingSmall
            ) {
                ForEach(Self.swatches) { swatch in
                    swatchButton(swatch)
                }
            }
        }
    }

    private func swatchButton(_ swatch: Swatch) -> some View {
        let isSelected = swatch.color == color
        return Button {
            onChange(swatch.color, false)
        } label: {
            ZStack {
                Color(furnitureColor: swatch.color)
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(RetroColor.text)
                        .padding(2)
                        .background(RetroColor.window)
                }
            }
            .frame(minWidth: RetroMetrics.minimumHitTarget, minHeight: RetroMetrics.minimumHitTarget)
            .border(RetroColor.darkShadow, width: RetroMetrics.lineWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(swatch.name) colour")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Bridges `FurnitureColor` and `Color` through sRGB components.
    private var binding: Binding<Color> {
        Binding(
            get: { Color(furnitureColor: color) },
            set: { newValue in
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 0
                if UIColor(newValue).getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                    onChange(FurnitureColor(red: Double(red), green: Double(green), blue: Double(blue)), true)
                }
            }
        )
    }
}
