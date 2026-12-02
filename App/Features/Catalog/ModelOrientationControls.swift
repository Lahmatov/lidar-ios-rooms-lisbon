import SwiftUI
import simd
import ScanSpaceKit

/// "Rotate upright", the front picker and the measured size, shared by the attach sheet
/// and the "Use as furniture" sheet. Put it inside a `Form`.
struct ModelOrientationControls: View {
    let orientation: ModelOrientation
    let sizeTitle: LocalizedStringKey
    let measurement: FurnitureModelMeasurement?
    let lengthUnit: LengthUnit
    let isMeasuring: Bool
    let isEnabled: Bool
    let onRotateUpright: () -> Void
    let onSelectFront: (FurnitureFront) -> Void

    var body: some View {
        Section {
            Button(action: onRotateUpright) {
                Label("Rotate upright", systemImage: "rotate.3d")
            }
            .disabled(!isEnabled)
            .accessibilityHint("Turns the model so a different side points up. Repeat until it stands correctly.")

            Picker("Front side", selection: Binding(get: { orientation.front }, set: { onSelectFront($0) })) {
                ForEach(FurnitureFront.allCases, id: \.self) { front in
                    Text(front.displayName).tag(front)
                }
            }
            .disabled(!isEnabled)
        } header: {
            Text("Orientation")
        } footer: {
            Text("Choose the side of the standing model that is its front. It faces you in the preview.")
        }

        Section {
            if isMeasuring {
                HStack {
                    ProgressView()
                    Text("Measuring…")
                }
                .accessibilityElement(children: .combine)
            } else if let measurement {
                LabeledContent(sizeTitle) {
                    Text(Self.sizeText(measurement.size, unit: lengthUnit))
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(sizeTitle))
                .accessibilityValue(Self.spokenSize(measurement.size, unit: lengthUnit))

                LabeledContent("Triangles") {
                    Text(measurement.triangleCount.formatted()).monospacedDigit()
                }
            }
        }
    }

    static func sizeText(_ size: FurnitureSize, unit: LengthUnit) -> String {
        let parts = lengths(size, unit: unit)
        return "\(parts.width) × \(parts.depth) × \(parts.height)"
    }

    static func spokenSize(_ size: FurnitureSize, unit: LengthUnit) -> String {
        let parts = lengths(size, unit: unit)
        return "Width \(parts.width), depth \(parts.depth), height \(parts.height)"
    }

    private static func lengths(_ size: FurnitureSize, unit: LengthUnit) -> (width: String, depth: String, height: String) {
        let perMetre = FurnitureItem.centimetresPerMetre
        return (
            unit.format(meters: size.widthCm / perMetre),
            unit.format(meters: size.depthCm / perMetre),
            unit.format(meters: size.heightCm / perMetre)
        )
    }
}

/// A 3D preview of a model turned by the chosen orientation (front towards the camera).
/// Only formats ModelIO reads (USDZ, OBJ) can be previewed.
struct OrientedModelPreview: View {
    let sourceURL: URL
    let orientation: ModelOrientation

    private enum LoadState {
        case loading
        case unavailable
        case loaded(Mesh)
    }

    @State private var baseMesh: Mesh?
    @State private var shown: LoadState = .loading
    /// Incremented by every rotation request; a result from an older one is dropped.
    @State private var rotationGeneration = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static func canPreview(_ url: URL) -> Bool {
        ["usdz", "obj"].contains(url.pathExtension.lowercased())
    }

    var body: some View {
        Group {
            switch shown {
            case .loading:
                ProgressView("Loading preview…")
            case .unavailable:
                Label("No preview for this file type. The size below is still measured.", systemImage: "eye.slash")
                    .foregroundStyle(.secondary)
                    .padding()
            case .loaded(let mesh):
                ModelViewer(source: .mesh(mesh))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 160 : 260)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("3D preview of the model in the chosen orientation")
        .accessibilityAddTraits(.isImage)
        .task(id: sourceURL) { await loadBase() }
        .onChange(of: orientation) { _, _ in
            Task { await applyOrientation() }
        }
    }

    private func loadBase() async {
        baseMesh = nil
        guard Self.canPreview(sourceURL) else {
            shown = .unavailable
            return
        }
        shown = .loading
        let url = sourceURL
        do {
            baseMesh = try await BlockingWork.run { try ModelIOMeshLoader().loadMesh(from: url) }
            await applyOrientation()
        } catch {
            shown = .unavailable
        }
    }

    private func applyOrientation() async {
        guard let baseMesh else { return }
        rotationGeneration += 1
        let generation = rotationGeneration
        let matrix = orientation.rotationMatrix(targetFront: .positiveZ)
        let rotated = try? await BlockingWork.run {
            baseMesh.transformed { matrix * $0 }
        }
        // A newer orientation may have been chosen while this one was rotating.
        if let rotated, generation == rotationGeneration { shown = .loaded(rotated) }
    }
}
