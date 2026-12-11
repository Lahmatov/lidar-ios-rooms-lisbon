import SwiftUI
import ScanSpaceKit

/// One catalog entry: thumbnail, name, size in the Settings unit and, for IKEA items,
/// article number, price and an "Unverified" badge. VoiceOver reads it as one element.
///
/// The texts come from `CatalogRowText` (made once per item and unit by the view model),
/// and the row is `Equatable` on (item, unit, texts): put `.equatable()` after it so
/// SwiftUI skips `body` while nothing changed.
struct CatalogItemRow: View, Equatable {
    let item: FurnitureItem
    let unit: LengthUnit
    let catalogStore: any CatalogStoring
    let rowText: CatalogRowText

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// - Parameter rowText: pass `viewModel.rowText(for: item)`; made here when omitted.
    init(item: FurnitureItem, unit: LengthUnit, catalogStore: any CatalogStoring, rowText: CatalogRowText? = nil) {
        self.item = item
        self.unit = unit
        self.catalogStore = catalogStore
        self.rowText = rowText ?? CatalogRowText(item: item, unit: unit)
    }

    nonisolated static func == (lhs: CatalogItemRow, rhs: CatalogItemRow) -> Bool {
        lhs.item == rhs.item && lhs.unit == rhs.unit && lhs.rowText == rhs.rowText
    }

    var body: some View {
        HStack(alignment: .top, spacing: RetroMetrics.spacingLarge) {
            FurnitureThumbnailView(item: item, catalogStore: catalogStore)
            VStack(alignment: .leading, spacing: RetroMetrics.spacingTight) {
                Text(item.name)
                    .font(.retroTitle)
                    // Let long names wrap fully at accessibility sizes instead of truncating.
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(rowText.dimensions)
                    .font(.retroSmall)
                details
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, RetroMetrics.spacingSmall)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rowText.accessibilityLabel)
    }

    @ViewBuilder
    private var details: some View {
        if item.source.isOwnFurniture {
            Text(item.source.displayName)
                .font(.retroSmall)
        }
        if item.source == .ikea {
            if let line = ikeaLine {
                Text(line)
                    .font(.retroSmall)
            }
            if !item.isVerified {
                Label("Unverified", systemImage: "questionmark.circle")
                    .font(.retroSmall.weight(.semibold))
            }
        }
        if item.hasModel {
            Label("3D model", systemImage: "cube")
                .font(.retroSmall)
        }
    }

    /// `123.456.78 · €199.00`
    private var ikeaLine: String? {
        var parts: [String] = []
        if let articleNumber = item.articleNumber { parts.append(articleNumber) }
        if let price = rowText.price { parts.append(price) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
