import SwiftUI
import ScanSpaceKit

/// Details of one catalog item: preview, every field, a link to the product page and the
/// actions Edit, Attach or Remove 3D model, and Delete or Reset to default.
///
/// Pushed inside the Catalog tab's `NavigationStack`. The item is looked up by id in the
/// view model on every update, so the screen shows edits as soon as the catalog reloads.
struct FurnitureItemDetailScreen: View {
    let itemID: UUID
    let viewModel: CatalogViewModel
    let furniture: FurnitureServices
    let settingsStore: any SettingsStore

    @State private var showingEditor = false
    @State private var showingAttach = false
    @State private var confirmingRemoval = false
    @State private var confirmingModelRemoval = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let item = viewModel.catalog.item(id: itemID) {
            content(item)
        } else {
            ContentUnavailableView("Item not found", systemImage: "sofa")
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func content(_ item: FurnitureItem) -> some View {
        List {
            Section {
                FurnitureItemPreview(item: item, modelURL: modelURL(for: item))
                    .listRowInsets(EdgeInsets())
            }
            detailsSection(item)
            if let link = productLink(for: item) {
                Section {
                    Link(destination: link) {
                        Label(item.source == .ikea ? "Open on IKEA" : "Open product page", systemImage: "safari")
                    }
                }
            }
            actionsSection(item)
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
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
        }
        .sheet(isPresented: $showingAttach) {
            FurnitureModelAttachSheet(
                item: item,
                furniture: furniture,
                settingsStore: settingsStore,
                onSaved: { _ in reload() }
            )
        }
        .confirmationDialog(
            viewModel.removalTitle(for: item),
            isPresented: $confirmingRemoval,
            titleVisibility: .visible
        ) {
            Button(viewModel.removalTitle(for: item), role: .destructive) { remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(viewModel.removalMessage(for: item))
        }
        .confirmationDialog("Remove the 3D model?", isPresented: $confirmingModelRemoval, titleVisibility: .visible) {
            Button("Remove 3D model", role: .destructive) { removeModel(item) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The item goes back to its approximate shape. Its size stays the same.")
        }
    }

    // MARK: Sections

    private func detailsSection(_ item: FurnitureItem) -> some View {
        Section("Details") {
            LabeledContent("Category", value: item.category.displayName)
            LabeledContent("Size", value: CatalogItemFormat.dimensions(of: item, unit: viewModel.lengthUnit))
            LabeledContent("Front side", value: item.front.displayName)
            LabeledContent("Source", value: item.source.displayName)
            if let brand = item.brand { LabeledContent("Brand", value: brand) }
            if let number = item.articleNumber { LabeledContent("Article number", value: number) }
            if let price = item.price { LabeledContent("Price", value: CatalogItemFormat.price(price)) }
            LabeledContent("Sizes") {
                Label(
                    item.isVerified ? "Checked" : "Unverified",
                    systemImage: item.isVerified ? "checkmark.seal" : "questionmark.circle"
                )
            }
            LabeledContent("Colour") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(furnitureColor: item.color))
                        .overlay(Circle().stroke(.separator, lineWidth: 1))
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    Text(item.color.hexString)
                }
            }
            LabeledContent("3D model", value: item.hasModel ? "Attached" : "None")
        }
    }

    private func actionsSection(_ item: FurnitureItem) -> some View {
        Section {
            Button("Edit", systemImage: "pencil") { showingEditor = true }
            Button(
                item.hasModel ? "Replace 3D model" : "Attach 3D model",
                systemImage: "cube"
            ) { showingAttach = true }
            if item.hasModel {
                Button("Remove 3D model", systemImage: "cube.transparent", role: .destructive) {
                    confirmingModelRemoval = true
                }
            }
            if viewModel.canRemove(item) {
                Button(
                    viewModel.removalTitle(for: item),
                    systemImage: viewModel.origin(of: item) == .userOverride ? "arrow.uturn.backward" : "trash",
                    role: .destructive
                ) { confirmingRemoval = true }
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
        Task { _ = await viewModel.removeModel(from: item) }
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
/// drawing of the coloured box.
struct FurnitureItemPreview: View {
    let item: FurnitureItem
    let modelURL: URL?

    @State private var modelFailed = false
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 260

    var body: some View {
        VStack(spacing: 0) {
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
                caption("Approximate shape for this category. Attach a 3D model for the real one.", symbol: "info.circle")
            } else {
                FurnitureBoxDrawing(item: item)
                    .frame(height: height)
                    .accessibilityElement()
                    .accessibilityLabel("Box the size of \(item.name)")
            }
            if modelFailed {
                caption("The 3D model could not be opened. Showing an approximate shape instead.", symbol: "exclamationmark.triangle")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func caption(_ text: LocalizedStringKey, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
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
                context.stroke(path, with: .color(.primary.opacity(0.5)), lineWidth: 1)
            }
        }
        .padding()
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
}
