import SwiftUI
import simd
import ScanSpaceKit

/// "Rotate upright", the front picker and the measured size, shared by the attach sheet
/// and the "Use as Furniture" sheet. Put it inside a `ScrollView`.
struct ModelOrientationControls: View {
    let orientation: ModelOrientation
    let sizeTitle: String
    let measurement: FurnitureModelMeasurement?
    let lengthUnit: LengthUnit
    let isMeasuring: Bool
    let isEnabled: Bool
    let onRotateUpright: () -> Void
    let onSelectFront: (FurnitureFront) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
            orientationGroup
            measurementGroup
        }
    }

    private var orientationGroup: some View {
        RetroGroupBox("Orientation") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                Button(action: onRotateUpright) {
                    Label("Rotate Upright", systemImage: "rotate.3d")
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .disabled(!isEnabled)
                .accessibilityHint("Turns the model so a different side points up. Repeat until it stands correctly.")

                RetroMenuPicker(
                    "Front side",
                    selection: Binding(get: { orientation.front }, set: { onSelectFront($0) }),
                    options: FurnitureFront.allCases.map { RetroRadioOption($0.displayName, value: $0) }
                )
                .disabled(!isEnabled)

                Text("Choose the side of the standing model that is its front. It faces you in the preview.")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var measurementGroup: some View {
        if isMeasuring {
            ProgressView("Measuring…")
                .progressViewStyle(.retro)
        } else if let measurement {
            RetroGroupBox("Measured size") {
                VStack(alignment: .leading, spacing: RetroMetrics.insetPadding) {
                    RetroValueRow(
                        sizeTitle,
                        value: Self.sizeText(measurement.size, unit: lengthUnit),
                        isMonospaced: true,
                        spokenValue: Self.spokenSize(measurement.size, unit: lengthUnit)
                    )
                    RetroValueRow("Triangles", value: measurement.triangleCount.formatted(), isMonospaced: true)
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
    /// Incremented when `baseMesh` was loaded. The rotation then starts from `onChange`,
    /// which sees the current orientation; `loadBase` only knows the one from its start.
    @State private var loadCount = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static func canPreview(_ url: URL) -> Bool {
        ["usdz", "obj"].contains(url.pathExtension.lowercased())
    }

    var body: some View {
        Group {
            switch shown {
            case .loading:
                ProgressView("Loading preview…")
                    .progressViewStyle(.retro)
                    .padding(RetroMetrics.screenMargin)
            case .unavailable:
                Label("No preview for this file type. The size below is still measured.", systemImage: "eye.slash")
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .padding(RetroMetrics.screenMargin)
            case .loaded(let mesh):
                ModelViewer(source: .mesh(mesh))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 160 : 260)
        .retroSunkenFrame(fill: RetroColor.window)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("3D preview of the model in the chosen orientation")
        .accessibilityAddTraits(.isImage)
        .task(id: sourceURL) { await loadBase() }
        .onChange(of: orientation) { _, _ in
            Task { await applyOrientation() }
        }
        .onChange(of: loadCount) { _, _ in
            Task { await applyOrientation() }
        }
    }

    private func loadBase() async {
        baseMesh = nil
        // Drops a rotation of the previous file that is still running.
        rotationGeneration += 1
        guard Self.canPreview(sourceURL) else {
            shown = .unavailable
            return
        }
        shown = .loading
        let url = sourceURL
        do {
            let mesh = try await BlockingWork.run { try ModelIOMeshLoader().loadMesh(from: url) }
            // Another file was picked meanwhile; its own load decides what is shown.
            guard !Task.isCancelled else { return }
            baseMesh = mesh
            loadCount += 1
        } catch {
            guard !Task.isCancelled else { return }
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
