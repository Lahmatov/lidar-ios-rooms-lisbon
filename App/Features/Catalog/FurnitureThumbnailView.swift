import SwiftUI
import ScanSpaceKit

extension Color {
    /// The colour of a catalog item's stand-in box.
    init(furnitureColor color: FurnitureColor) {
        self.init(red: color.red, green: color.green, blue: color.blue)
    }
}

extension FurnitureCategory {
    /// SF Symbol that stands for the category where no photo exists.
    // NOTE: "table.furniture", "cabinet" and "shower" need SF Symbols 4 (iOS 16+), which is fine for iOS 18.
    var symbolName: String {
        switch self {
        case .sofa, .armchair: "sofa"
        case .chair: "chair"
        case .bed, .crib: "bed.double"
        case .table, .desk: "table.furniture"
        case .wardrobe: "cabinet"
        case .storage: "archivebox"
        case .bookshelf: "books.vertical"
        case .tvUnit, .television: "tv"
        case .appliance: "washer"
        case .bathroom: "shower"
        case .lighting: "lightbulb"
        case .other: "cube"
        }
    }
}

/// Square preview of a catalog item in a sunken frame: its `thumbnail.jpg` when there is
/// one, otherwise a render of its procedural model. Both come from `ThumbnailPipeline`
/// (decoded or rendered off the main actor, cached by `ThumbnailCacheKey`). Until the
/// image is ready it shows a swatch in the item's colour with the category symbol (so
/// colour is never the only cue).
struct FurnitureThumbnailView: View {
    let item: FurnitureItem
    let catalogStore: any CatalogStoring

    @State private var image: CGImage?
    /// Side at the default text size (points).
    private nonisolated static let baseSide: CGFloat = 56
    /// Scales with Dynamic Type, relative to the headline the row's text uses.
    @ScaledMetric(relativeTo: .headline) private var side: CGFloat = FurnitureThumbnailView.baseSide
    @Environment(\.displayScale) private var displayScale

    /// What `.task(id:)` watches: the keys change with the item value, the thumbnail file's
    /// revision and the pixel-size bucket.
    private struct Keys: Hashable {
        var file: ThumbnailCacheKey?
        var parametric: ThumbnailCacheKey
    }

    private var keys: Keys {
        let url = catalogStore.thumbnailURL(for: item)
        let revision = url.map { CatalogThumbnailRevisions.shared.revision(forPath: $0.path) } ?? 0
        return Keys(
            file: CatalogThumbnailKey.fileKey(
                for: item, fileURL: url, revision: revision, points: Double(side), displayScale: Double(displayScale)
            ),
            parametric: CatalogThumbnailKey.parametricKey(
                for: item, points: Double(side), displayScale: Double(displayScale)
            )
        )
    }

    var body: some View {
        ZStack {
            Color(furnitureColor: item.color)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: item.category.symbolName)
                    .font(.title3)
                    .foregroundStyle(RetroColor.text)
                    .padding(RetroMetrics.spacingSmall)
                    .background(RetroColor.face)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .retroSunkenFrame(fill: RetroColor.window)
        // Decorative: the row's label already names the item.
        .accessibilityHidden(true)
        .task(id: keys) {
            await load(keys)
        }
    }

    /// The item's own file first, else (also when the file is missing or unreadable) the
    /// procedural render; the swatch stays visible meanwhile.
    private func load(_ keys: Keys) async {
        let pipeline = ThumbnailPipeline.shared
        if let fileKey = keys.file {
            if let cached = pipeline.cachedImage(for: fileKey) {
                image = cached
                return
            }
            image = nil
            if let loaded = await pipeline.image(for: fileKey) {
                image = loaded
                return
            }
        }
        guard !Task.isCancelled else { return }
        if let cached = pipeline.cachedImage(for: keys.parametric) {
            image = cached
            return
        }
        image = nil
        let rendered = await pipeline.image(for: keys.parametric)
        guard !Task.isCancelled else { return }
        image = rendered
    }
}
