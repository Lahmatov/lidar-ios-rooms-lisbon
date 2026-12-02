import SwiftUI
import ImageIO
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

/// Square preview of a catalog item: its `thumbnail.jpg` when there is one, otherwise a
/// render of its procedural model (`ParametricThumbnailCache`, made lazily, one at a
/// time). Until either is ready it shows a swatch in the item's colour with the category
/// symbol (so colour is never the only cue). The JPEG is read and downsampled off the
/// main actor.
struct FurnitureThumbnailView: View {
    let item: FurnitureItem
    let catalogStore: any CatalogStoring

    @State private var image: CGImage?
    /// Scales with Dynamic Type, relative to the headline the row's text uses.
    @ScaledMetric(relativeTo: .headline) private var side: CGFloat = 56
    @Environment(\.displayScale) private var displayScale

    /// Reloads when the thumbnail file, anything the procedural model depends on, or the
    /// pixel size changes.
    private struct LoadKey: Hashable {
        var thumbnailPath: String?
        var request: ParametricModelRequest
        var pixelSize: Int
    }

    private var pixelSize: Int {
        Int((side * displayScale).rounded(.up))
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(furnitureColor: item.color))
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: item.category.symbolName)
                    .font(.title2)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 1)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.separator, lineWidth: 1))
        // Decorative: the row's label already names the item.
        .accessibilityHidden(true)
        .task(id: LoadKey(
            thumbnailPath: item.thumbnailPath, request: ParametricModelRequest(item: item), pixelSize: pixelSize
        )) {
            await load(pixels: pixelSize)
        }
    }

    /// File thumbnail first; else the cached procedural render; else render it (the
    /// swatch stays visible meanwhile).
    private func load(pixels: Int) async {
        if let url = catalogStore.thumbnailURL(for: item),
           let loaded = await Self.loadImage(at: url, maxPixelSize: pixels) {
            image = loaded
            return
        }
        guard !Task.isCancelled else { return }
        let request = ParametricModelRequest(item: item)
        let cache = ParametricThumbnailCache.shared
        if let cached = cache.cachedImage(for: request, pixelSize: pixels) {
            image = cached
            return
        }
        image = nil
        let rendered = await cache.image(for: request, pixelSize: pixels)
        guard !Task.isCancelled else { return }
        image = rendered
    }

    /// `CGImage` is immutable and thread-safe, so handing it across isolation is fine.
    private struct LoadedImage: @unchecked Sendable {
        let image: CGImage
    }

    private static func loadImage(at url: URL, maxPixelSize: Int) async -> CGImage? {
        let loaded = try? await BlockingWork.run(qos: .utility) { () -> LoadedImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(LoadedImage.init)
        }
        return loaded?.image
    }
}
