import SwiftUI
import ScanSpaceKit

/// Details of one catalog item: preview, every field, a link to the product page and the
/// actions Edit, Attach or Remove 3D model, and Delete or Reset to default.
///
/// Pushed inside the Catalog tab's `NavigationStack`. The item is looked up by id in the
/// view model on every update, so the screen shows edits as soon as the catalog reloads.
struct FurnitureItemDetailScreen: View {
    /// The message boxes of this screen share one dialog slot.
    private enum Confirmation: String, Identifiable {
        case removal
        case modelRemoval

        var id: String { rawValue }
    }

    let itemID: UUID
    let viewModel: CatalogViewModel
    let furniture: FurnitureServices
    let settingsStore: any SettingsStore

    @State private var showingEditor = false
    @State private var showingAttach = false
    @State private var confirmation: Confirmation?
    /// Raised when the model file changes: a replacement keeps its path, so the URL alone
    /// would leave the old model (or its load error) in the preview.
    @State private var modelRevision = 0

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let item = viewModel.catalog.item(id: itemID) {
            content(item)
        } else {
            RetroEmptyState("Item not found")
                .retroScreen(.desktop)
        }
    }

    private func content(_ item: FurnitureItem) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                FurnitureItemPreview(item: item, modelURL: modelURL(for: item))
                    .id(modelRevision)
                detailsGroup(item)
                if let link = productLink(for: item) {
                    Link(destination: link) {
                        Label(item.source == .ikea ? "Open on IKEA" : "Open Product Page", systemImage: "safari")
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                }
                actionsGroup(item)
            }
            .padding(RetroMetrics.windowPadding)
        }
        .retroScreen()
        .navigationTitle(item.name)
        .sheet(isPresented: $showingEditor) {
            FurnitureItemEditorSheet(
                viewModel: FurnitureItemEditorViewModel(
                    furniture: furniture,
                    settingsStore: settingsStore,
                    editing: item,
                    origin: viewModel.origin(of: item)
                ),
                onSaved: { _ in reload() }
            )
            .retroSheet()
        }
        .sheet(isPresented: $showingAttach) {
            FurnitureModelAttachSheet(
                item: item,
                furniture: furniture,
                settingsStore: settingsStore,
                onSaved: { saved in
                    // The model's thumbnail was replaced under the same path.
                    CatalogThumbnailRevisions.invalidate(saved, catalogStore: furniture.catalogStore)
                    modelRevision += 1
                    reload()
                }
            )
            .retroSheet()
        }
        .retroDialog(item: $confirmation) { kind in
            confirmationBox(kind, item: item)
        }
    }

    private func confirmationBox(_ kind: Confirmation, item: FurnitureItem) -> some View {
        switch kind {
        case .removal:
            RetroMessageBox(
                title: viewModel.removalTitle(for: item),
                message: viewModel.removalMessage(for: item),
                kind: .warning,
                actions: [
                    RetroMessageBoxAction(viewModel.removalTitle(for: item), role: .destructive) { remove(item) },
                    RetroMessageBoxAction("Cancel", role: .cancel),
                ],
                onDismiss: { confirmation = nil }
            )
        case .modelRemoval:
            RetroMessageBox(
                title: "Remove the 3D model?",
                message: "The item goes back to its approximate shape. Its size stays the same.",
                kind: .warning,
                actions: [
                    RetroMessageBoxAction("Remove 3D Model", role: .destructive) { removeModel(item) },
                    RetroMessageBoxAction("Cancel", role: .cancel),
                ],
                onDismiss: { confirmation = nil }
            )
        }
    }

    // MARK: Groups

    private func detailsGroup(_ item: FurnitureItem) -> some View {
        RetroGroupBox("Details") {
            VStack(alignment: .leading, spacing: RetroMetrics.insetPadding) {
                RetroValueRow("Category", value: item.category.displayName)
                RetroValueRow("Size", value: CatalogItemFormat.dimensions(of: item, unit: viewModel.lengthUnit))
                RetroValueRow("Front side", value: item.front.displayName)
                RetroValueRow("Source", value: item.source.displayName)
                if let brand = item.brand { RetroValueRow("Brand", value: brand) }
                if let number = item.articleNumber { RetroValueRow("Article number", value: number) }
                if let price = item.price { RetroValueRow("Price", value: CatalogItemFormat.price(price)) }
                RetroValueRow("Sizes", value: item.isVerified ? "Checked" : "Unverified")
                colourRow(item)
                RetroValueRow("3D model", value: item.hasModel ? "Attached" : "None")
            }
        }
    }

    private func colourRow(_ item: FurnitureItem) -> some View {
        HStack(spacing: RetroMetrics.spacing) {
            Text("Colour").font(.retroBody).foregroundStyle(RetroColor.text)
            Spacer(minLength: RetroMetrics.spacing)
            Color(furnitureColor: item.color)
                .frame(width: 18, height: 18)
                .retroSunkenFrame(fill: RetroColor.window)
                .accessibilityHidden(true)
            Text(item.color.hexString).font(.retroMono).foregroundStyle(RetroColor.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Colour")
        .accessibilityValue(item.color.hexString)
    }

    private func actionsGroup(_ item: FurnitureItem) -> some View {
        RetroGroupBox("Actions") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                Button("Edit", systemImage: "pencil") { showingEditor = true }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                Button(
                    item.hasModel ? "Replace 3D Model" : "Attach 3D Model",
                    systemImage: "cube"
                ) { showingAttach = true }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                if item.hasModel {
                    Button("Remove 3D Model", systemImage: "cube.transparent") {
                        confirmation = .modelRemoval
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                }
                if viewModel.canRemove(item) {
                    Button(
                        viewModel.removalTitle(for: item),
                        systemImage: viewModel.origin(of: item) == .userOverride ? "arrow.uturn.backward" : "trash"
                    ) { confirmation = .removal }
                        .buttonStyle(.retro(.normal, fillsWidth: true))
                }
            }
        }
    }

    // MARK: Actions

    private func remove(_ item: FurnitureItem) {
        Task {
            await viewModel.remove(item)
            // Resetting keeps the built-in item; deleting makes it vanish.
            if viewModel.catalog.item(id: item.id) == nil { dismiss() }
        }
    }

    private func removeModel(_ item: FurnitureItem) {
        Task {
            _ = await viewModel.removeModel(from: item)
            CatalogThumbnailRevisions.invalidate(item, catalogStore: furniture.catalogStore)
            modelRevision += 1
        }
    }

    private func reload() {
        Task { await viewModel.load() }
    }

    // MARK: Helpers

    /// The model file, or `nil` for a box. A path that does not resolve is treated as none.
    private func modelURL(for item: FurnitureItem) -> URL? {
        furniture.catalogStore.modelURL(for: item)
    }

    /// The product page, for http(s) links only.
    private func productLink(for item: FurnitureItem) -> URL? {
        guard let url = item.productURL, let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

/// The attached 3D model when there is one, otherwise the item's procedural model
/// (approximate shape for its category) in an orbitable view, or, without Metal, a
/// drawing of the coloured box. Always inside a sunken frame.
struct FurnitureItemPreview: View {
    let item: FurnitureItem
    let modelURL: URL?

    @State private var modelFailed = false
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 260

    var body: some View {
        VStack(spacing: RetroMetrics.spacingSmall) {
            preview
                .retroSunkenFrame(fill: RetroColor.window)
            if modelURL == nil || modelFailed, ParametricModelPreview.isSupported {
                caption("Approximate shape for this category. Attach a 3D model for the real one.", symbol: "info.circle")
            }
            if modelFailed {
                caption("The 3D model could not be opened. Showing an approximate shape instead.", symbol: "exclamationmark.triangle")
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var preview: some View {
        if let modelURL, !modelFailed {
            ModelViewer(source: .usdz(modelURL), onLoadFailed: { _ in modelFailed = true })
                .frame(height: height)
                .accessibilityLabel("3D model of \(item.name)")
        } else if ParametricModelPreview.isSupported {
            ParametricModelPreview(request: ParametricModelRequest(item: item))
                .frame(height: height)
                .accessibilityElement()
                .accessibilityLabel("Approximate 3D shape of \(item.name)")
                .accessibilityHint("Drag to turn the model. Pinch to zoom.")
                .accessibilityAddTraits(.isImage)
        } else {
            FurnitureBoxDrawing(item: item)
                .frame(height: height)
                .accessibilityElement()
                .accessibilityLabel("Box the size of \(item.name)")
        }
    }

    private func caption(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An isometric drawing of the item's box in its colour, proportional to its size.
struct FurnitureBoxDrawing: View {
    let item: FurnitureItem

    var body: some View {
        Canvas { context, size in
            let width = item.widthCm
            let depth = item.depthCm
            let height = item.heightCm
            // x: width, z: depth, y: up. Larger x + z is nearer to the viewer.
            func project(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
                let horizontal = (x - z) * 0.866
                let vertical = (x + z) * 0.5 - y
                return CGPoint(x: horizontal, y: vertical)
            }
            let corners = [
                project(0, 0, 0), project(width, 0, 0), project(0, 0, depth), project(width, 0, depth),
                project(0, height, 0), project(width, height, 0), project(0, height, depth),
                project(width, height, depth),
            ]
            let minX = corners.map(\.x).min() ?? 0
            let maxX = corners.map(\.x).max() ?? 1
            let minY = corners.map(\.y).min() ?? 0
            let maxY = corners.map(\.y).max() ?? 1
            let boundsWidth = Swift.max(maxX - minX, 1)
            let boundsHeight = Swift.max(maxY - minY, 1)
            let margin = 0.8
            let scale = Swift.min(size.width * margin / boundsWidth, size.height * margin / boundsHeight)

            func point(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
                let p = project(x, y, z)
                let centredX = (p.x - (minX + maxX) / 2) * scale + size.width / 2
                let centredY = (p.y - (minY + maxY) / 2) * scale + size.height / 2
                return CGPoint(x: centredX, y: centredY)
            }
            func face(_ points: [CGPoint]) -> Path {
                var path = Path()
                guard let first = points.first else { return path }
                path.move(to: first)
                for next in points.dropFirst() { path.addLine(to: next) }
                path.closeSubpath()
                return path
            }

            let base = item.color
            let top = face([point(0, height, 0), point(width, height, 0), point(width, height, depth), point(0, height, depth)])
            let right = face([point(width, 0, 0), point(width, 0, depth), point(width, height, depth), point(width, height, 0)])
            let left = face([point(0, 0, depth), point(width, 0, depth), point(width, height, depth), point(0, height, depth)])
            context.fill(top, with: .color(Self.shaded(base, factor: 1.2)))
            context.fill(right, with: .color(Self.shaded(base, factor: 1.0)))
            context.fill(left, with: .color(Self.shaded(base, factor: 0.78)))
            for path in [top, right, left] {
                context.stroke(path, with: .color(RetroColor.darkShadow), lineWidth: 1)
            }
        }
        .padding(RetroMetrics.screenMargin)
    }

    /// `color` with each component scaled by `factor`, clamped to 0...1.
    private static func shaded(_ color: FurnitureColor, factor: Double) -> Color {
        Color(
            red: Swift.min(color.red * factor, 1),
            green: Swift.min(color.green * factor, 1),
            blue: Swift.min(color.blue * factor, 1)
        )
    }
}

#Preview {
    NavigationStack {
        let dependencies = AppDependencies.preview()
        let viewModel = CatalogViewModel(furniture: dependencies.furniture, settingsStore: dependencies.settingsStore)
        FurnitureItemDetailScreen(
            itemID: UUID(),
            viewModel: viewModel,
            furniture: dependencies.furniture,
            settingsStore: dependencies.settingsStore
        )
    }
    .retroNavigationContainer()
}
