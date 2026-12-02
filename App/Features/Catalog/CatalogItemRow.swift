import SwiftUI
import ScanSpaceKit

/// One catalog entry: thumbnail, name, size in the Settings unit and, for IKEA items,
/// article number, price and an "Unverified" badge. VoiceOver reads it as one element.
struct CatalogItemRow: View {
    let item: FurnitureItem
    let unit: LengthUnit
    let catalogStore: any CatalogStoring

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            FurnitureThumbnailView(item: item, catalogStore: catalogStore)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.headline)
                    // Let long names wrap fully at accessibility sizes instead of truncating.
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(CatalogItemFormat.dimensions(of: item, unit: unit))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                details
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(CatalogItemFormat.accessibilityLabel(for: item, unit: unit))
    }

    @ViewBuilder
    private var details: some View {
        if item.source.isOwnFurniture {
            Text(item.source.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if item.source == .ikea {
            if let line = ikeaLine {
                Text(line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !item.isVerified {
                Label("Unverified", systemImage: "questionmark.circle")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
            }
        }
        if item.hasModel {
            Label("3D model", systemImage: "cube")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// `123.456.78 · €199.00`
    private var ikeaLine: String? {
        var parts: [String] = []
        if let articleNumber = item.articleNumber { parts.append(articleNumber) }
        if let price = item.price { parts.append(CatalogItemFormat.price(price)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
