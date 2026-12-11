import CoreGraphics
import SwiftUI
import ScanSpaceKit

/// One row of the Objects / Rooms list box.
///
/// Equatable on what the row shows (the scan and its thumbnail file), so the list can skip
/// the body when a refresh returned the same data. The date and file-count texts are
/// made once in `init`.
struct ScanRow: View, Equatable {
    let scan: ScanMeta
    let thumbnailURL: URL?

    private let dateText: String
    private let fileCountText: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    /// Scales with Dynamic Type, relative to the headline the row's text uses.
    @ScaledMetric(relativeTo: .headline) private var thumbnailSide: CGFloat = 56

    init(scan: ScanMeta, thumbnailURL: URL?) {
        self.scan = scan
        self.thumbnailURL = thumbnailURL
        dateText = scan.createdAt.formatted(.dateTime.day().month().year().hour().minute())
        fileCountText = Self.fileCountText(fileCount: scan.files.count)
    }

    nonisolated static func == (lhs: ScanRow, rhs: ScanRow) -> Bool {
        lhs.scan == rhs.scan && lhs.thumbnailURL == rhs.thumbnailURL
    }

    nonisolated static func fileCountText(fileCount: Int) -> String? {
        switch fileCount {
        case ..<1: nil
        case 1: "1 file"
        default: "\(fileCount) files"
        }
    }

    var body: some View {
        HStack(spacing: RetroMetrics.spacingLarge) {
            ScanThumbnail(key: thumbnailKey, kind: scan.kind, side: thumbnailSide)
            VStack(alignment: .leading, spacing: RetroMetrics.spacingTight) {
                Text(scan.name)
                    .font(.retroCaption)
                    // Let long names wrap fully at accessibility sizes instead of truncating.
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(dateText)
                    .font(.retroBody)
                if let fileCountText {
                    Text(fileCountText)
                        .font(.retroSmall)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: RetroMetrics.minimumHitTarget)
        .accessibilityElement(children: .combine)
    }

    /// `nil` without a thumbnail. The stamp comes from `modifiedAt`, which is already in
    /// memory, so building the key never touches the disk.
    private var thumbnailKey: ThumbnailCacheKey? {
        guard let thumbnailURL else { return nil }
        return ThumbnailCacheKey(
            source: .file(
                path: thumbnailURL.path(percentEncoded: false),
                stamp: Int64(scan.modifiedAt.timeIntervalSince1970)
            ),
            points: Double(thumbnailSide),
            displayScale: Double(displayScale)
        )
    }
}

/// Square thumbnail with a symbol placeholder. The image comes from `ThumbnailPipeline`
/// (decoded at display size off the main actor, cached); no full-size decode happens here.
struct ScanThumbnail: View {
    let key: ThumbnailCacheKey?
    let kind: ScanKind
    let side: CGFloat

    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            RetroColor.face
            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: kind == .object ? "cube.transparent" : "square.split.bottomrightquarter")
                    .font(.title2)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .retroSunkenFrame(fill: RetroColor.face)
        // Decorative: the row's combined label already names the scan.
        .accessibilityHidden(true)
        // Cancelled when the row disappears, so scrolling past rows costs nothing.
        .task(id: key) {
            guard let key else {
                image = nil
                return
            }
            if let cached = ThumbnailPipeline.shared.cachedImage(for: key) {
                image = cached
                return
            }
            image = await ThumbnailPipeline.shared.image(for: key)
        }
    }
}
