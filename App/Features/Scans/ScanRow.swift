import SwiftUI
import UIKit
import ScanSpaceKit

struct ScanRow: View {
    let scan: ScanMeta
    let thumbnailURL: URL?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            ScanThumbnail(url: thumbnailURL, kind: scan.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(scan.name)
                    .font(.headline)
                    // Let long names wrap fully at accessibility sizes instead of truncating.
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(scan.createdAt, format: .dateTime.day().month().year().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !scan.files.isEmpty {
                    Text(fileCountText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var fileCountText: String {
        let count = scan.files.count
        return count == 1 ? "1 file" : "\(count) files"
    }
}

/// Square thumbnail with a symbol placeholder. Loads the image off the main thread.
struct ScanThumbnail: View {
    let url: URL?
    let kind: ScanKind

    @State private var image: UIImage?
    /// Scales with Dynamic Type, relative to the headline the row's text uses.
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 56

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(.quaternary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: kind == .object ? "cube.transparent" : "square.split.bottomrightquarter")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        // Decorative: the row's combined label already names the scan.
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            let data = await Task.detached(priority: .utility) { try? Data(contentsOf: url) }.value
            image = data.flatMap(UIImage.init(data:))
        }
    }
}
