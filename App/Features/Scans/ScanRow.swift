import SwiftUI
import UIKit
import ScanSpaceKit

struct ScanRow: View {
    let scan: ScanMeta
    let thumbnailURL: URL?

    var body: some View {
        HStack(spacing: 12) {
            ScanThumbnail(url: thumbnailURL, kind: scan.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(scan.name)
                    .font(.headline)
                    .lineLimit(2)
                Text(scan.createdAt, format: .dateTime.day().month().year().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !scan.files.isEmpty {
                    Text("\(scan.files.count) file(s)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Square thumbnail with a symbol placeholder. Loads the image off the main thread.
struct ScanThumbnail: View {
    let url: URL?
    let kind: ScanKind

    @State private var image: UIImage?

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
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 10))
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
