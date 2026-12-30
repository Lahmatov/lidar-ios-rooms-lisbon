import SwiftUI
import ScanSpaceKit

/// The parameters of the edited finish's kind.
struct FinishParameterFields: View {
    let model: FinishesEditorViewModel
    let surface: RoomSurface
    let product: FinishProduct

    var body: some View {
        let context = FinishFieldContext(model: model, surface: surface)
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            switch product {
            case .noFinish: EmptyView()
            case .paint(let parameters): PaintFields(context: context, parameters: parameters)
            case .wallpaper(let parameters): WallpaperFields(context: context, parameters: parameters)
            case .tile(let parameters): TileFields(context: context, parameters: parameters)
            case .plank(let parameters): PlankFields(context: context, parameters: parameters)
            case .skirting(let parameters): SkirtingFields(context: context, parameters: parameters)
            }
        }
    }
}

/// Where the fields write to.
@MainActor
private struct FinishFieldContext {
    let model: FinishesEditorViewModel
    let surface: RoomSurface

    var smallLength: FinishFieldUnit { .length(model.lengthUnit) }

    func set(_ product: FinishProduct, field: String? = nil) {
        model.setProduct(product, for: surface, field: field)
    }

    /// A number field over one property of a parameter struct.
    func number<Parameters>(
        _ title: String,
        _ keyPath: WritableKeyPath<Parameters, Double>,
        of parameters: Parameters,
        unit: FinishFieldUnit,
        range: ClosedRange<Double>,
        isEstimate: Bool = false,
        wrap: @escaping (Parameters) -> FinishProduct
    ) -> FinishNumberField {
        FinishNumberField(
            title: title,
            stored: parameters[keyPath: keyPath],
            unit: unit,
            range: range,
            isEstimate: isEstimate,
            onCommit: { value in
                var copy = parameters
                copy[keyPath: keyPath] = value
                set(wrap(copy), field: title)
            },
            onEndEditing: { model.endEditingStep() }
        )
    }
}

private struct PaintFields: View {
    let context: FinishFieldContext
    let parameters: PaintParameters

    private static let offeredSizes: [Double] = [0.75, 1, 2.5, 5, 10, 15]

    var body: some View {
        context.number("Coverage per coat", \.coverage, of: parameters, unit: .plain("m² per litre"),
                       range: PaintParameters.coverageRange, wrap: FinishProduct.paint)
        RetroStepper(
            "Coats",
            valueText: "\(parameters.coats)",
            canDecrement: parameters.coats > PaintParameters.coatsRange.lowerBound,
            canIncrement: parameters.coats < PaintParameters.coatsRange.upperBound,
            onDecrement: { setCoats(parameters.coats - 1) },
            onIncrement: { setCoats(parameters.coats + 1) }
        )
        context.number("Waste", \.wasteFraction, of: parameters, unit: .percent,
                       range: FinishBounds.wasteRange, isEstimate: true, wrap: FinishProduct.paint)
        canSizes
        FinishOpeningsFields(policy: parameters.openings, onEndEditing: { context.model.endEditingStep() }) { policy in
            var copy = parameters
            copy.openings = policy
            context.set(.paint(copy), field: "openings")
        }
    }

    private var canSizes: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Can sizes on sale (estimate)")
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(Set(Self.offeredSizes + parameters.canSizes)).sorted(), id: \.self) { size in
                Toggle(
                    FinishNumberFormat.quantity(size, unit: .litre),
                    isOn: Binding(
                        get: { parameters.canSizes.contains(size) },
                        set: { _ in toggle(size) }
                    )
                )
                .toggleStyle(.retroCheckbox)
            }
        }
    }

    private func setCoats(_ coats: Int) {
        var copy = parameters
        copy.coats = coats
        context.set(.paint(copy))
    }

    private func toggle(_ size: Double) {
        var copy = parameters
        copy.canSizes = FinishFieldValues.togglingCanSize(size, in: parameters.canSizes)
        context.set(.paint(copy))
    }
}

private struct WallpaperFields: View {
    let context: FinishFieldContext
    let parameters: WallpaperParameters

    var body: some View {
        context.number("Roll width", \.rollWidth, of: parameters, unit: context.smallLength,
                       range: WallpaperParameters.rollWidthRange, wrap: FinishProduct.wallpaper)
        context.number("Roll length", \.rollLength, of: parameters, unit: .metres,
                       range: WallpaperParameters.rollLengthRange, wrap: FinishProduct.wallpaper)
        context.number("Trim per strip", \.trimAllowance, of: parameters, unit: context.smallLength,
                       range: WallpaperParameters.trimRange, isEstimate: true, wrap: FinishProduct.wallpaper)
        context.number("Pattern repeat", \.patternRepeat, of: parameters, unit: context.smallLength,
                       range: WallpaperParameters.repeatRange, wrap: FinishProduct.wallpaper)
        RetroMenuPicker(
            "Pattern match",
            selection: Binding(
                get: { parameters.match },
                set: { match in
                    var copy = parameters
                    copy.match = match
                    context.set(.wallpaper(copy))
                }
            ),
            options: [
                RetroRadioOption("Free", value: WallpaperMatch.free),
                RetroRadioOption("Straight", value: WallpaperMatch.straight),
                RetroRadioOption("Offset (estimate)", value: WallpaperMatch.offset),
            ]
        )
        RetroStepper(
            "Spare rolls",
            valueText: "\(parameters.reserveRolls)",
            canDecrement: parameters.reserveRolls > WallpaperParameters.reserveRange.lowerBound,
            canIncrement: parameters.reserveRolls < WallpaperParameters.reserveRange.upperBound,
            onDecrement: { setReserve(parameters.reserveRolls - 1) },
            onIncrement: { setReserve(parameters.reserveRolls + 1) }
        )
        FinishOpeningsFields(policy: parameters.openings, onEndEditing: { context.model.endEditingStep() }) { policy in
            var copy = parameters
            copy.openings = policy
            context.set(.wallpaper(copy), field: "openings")
        }
    }

    private func setReserve(_ rolls: Int) {
        var copy = parameters
        copy.reserveRolls = rolls
        context.set(.wallpaper(copy))
    }
}

private struct TileFields: View {
    let context: FinishFieldContext
    let parameters: TileParameters

    var body: some View {
        context.number("Tile width", \.pieceWidth, of: parameters, unit: context.smallLength,
                       range: TileParameters.pieceSideRange, wrap: FinishProduct.tile)
        context.number("Tile length", \.pieceLength, of: parameters, unit: context.smallLength,
                       range: TileParameters.pieceSideRange, wrap: FinishProduct.tile)
        RetroMenuPicker(
            "Pattern",
            selection: Binding(
                get: { parameters.pattern },
                set: { context.set(.tile(FinishFieldValues.changingPattern(of: parameters, to: $0))) }
            ),
            options: TilePattern.allCases.map { RetroRadioOption($0.rawValue.capitalized, value: $0) }
        )
        context.number("Waste", \.wasteFraction, of: parameters, unit: .percent,
                       range: FinishBounds.wasteRange, wrap: FinishProduct.tile)
        piecesPerBox
        FinishOpeningsFields(policy: parameters.openings, onEndEditing: { context.model.endEditingStep() }) { policy in
            var copy = parameters
            copy.openings = policy
            context.set(.tile(copy), field: "openings")
        }
        Toggle(
            "Include grout",
            isOn: Binding(
                get: { parameters.grout != nil },
                set: { isOn in
                    var copy = parameters
                    copy.grout = isOn ? GroutParameters() : nil
                    context.set(.tile(copy))
                }
            )
        )
        .toggleStyle(.retroCheckbox)
        if let grout = parameters.grout {
            GroutFields(context: context, tile: parameters, grout: grout)
        }
    }

    private var piecesPerBox: some View {
        let range = TileParameters.piecesPerBoxRange
        return FinishNumberField(
            title: "Tiles per box",
            stored: Double(parameters.piecesPerBox),
            unit: .count,
            range: Double(range.lowerBound)...Double(range.upperBound),
            isEstimate: true,
            onCommit: { value in
                var copy = parameters
                copy.piecesPerBox = Int(value.rounded())
                context.set(.tile(copy), field: "piecesPerBox")
            },
            onEndEditing: { context.model.endEditingStep() }
        )
    }
}

private struct GroutFields: View {
    let context: FinishFieldContext
    let tile: TileParameters
    let grout: GroutParameters

    var body: some View {
        let tile = self.tile
        let wrap: (GroutParameters) -> FinishProduct = { changed in
            var copy = tile
            copy.grout = changed
            return .tile(copy)
        }
        context.number("Joint width", \.jointWidth, of: grout, unit: context.smallLength,
                       range: GroutParameters.jointWidthRange, wrap: wrap)
        context.number("Tile thickness", \.tileThickness, of: grout, unit: context.smallLength,
                       range: GroutParameters.tileThicknessRange, wrap: wrap)
        context.number("Grout density", \.density, of: grout, unit: .plain("kg per litre"),
                       range: GroutParameters.densityRange, isEstimate: true, wrap: wrap)
        context.number("Grout waste", \.wasteFraction, of: grout, unit: .percent,
                       range: FinishBounds.wasteRange, wrap: wrap)
        FinishPriceFields(
            title: "Grout price per kg",
            price: grout.pricePerKilogram,
            defaultCurrencyCode: context.model.defaultCurrencyCode,
            onEndEditing: { context.model.endEditingStep() }
        ) { price in
            var changed = grout
            changed.pricePerKilogram = price
            context.set(wrap(changed), field: "groutPrice")
        }
    }
}

private struct PlankFields: View {
    let context: FinishFieldContext
    let parameters: PlankParameters

    var body: some View {
        context.number("Area per pack", \.areaPerPack, of: parameters, unit: .plain("m²"),
                       range: PlankParameters.areaPerPackRange, isEstimate: true, wrap: FinishProduct.plank)
        RetroMenuPicker(
            "Pattern",
            selection: Binding(
                get: { parameters.pattern },
                set: { context.set(.plank(FinishFieldValues.changingPattern(of: parameters, to: $0))) }
            ),
            options: PlankPattern.allCases.map { RetroRadioOption($0.rawValue.capitalized, value: $0) }
        )
        context.number("Waste", \.wasteFraction, of: parameters, unit: .percent,
                       range: FinishBounds.wasteRange, wrap: FinishProduct.plank)
    }
}

private struct SkirtingFields: View {
    let context: FinishFieldContext
    let parameters: SkirtingParameters

    var body: some View {
        context.number("Board length", \.boardLength, of: parameters, unit: .metres,
                       range: SkirtingParameters.boardLengthRange, isEstimate: true, wrap: FinishProduct.skirting)
        context.number("Waste", \.wasteFraction, of: parameters, unit: .percent,
                       range: FinishBounds.wasteRange, isEstimate: true, wrap: FinishProduct.skirting)
    }
}

/// How doors and windows are taken off the area.
private struct FinishOpeningsFields: View {
    let policy: OpeningsPolicy
    let onEndEditing: () -> Void
    let onChange: (OpeningsPolicy) -> Void

    var body: some View {
        RetroMenuPicker(
            "Doors and windows",
            selection: Binding(
                get: { policy.mode },
                set: { onChange(OpeningsPolicy(mode: $0, smallOpeningArea: policy.smallOpeningArea)) }
            ),
            options: [
                RetroRadioOption("Deduct all", value: OpeningsPolicy.Mode.deductAll),
                RetroRadioOption("Keep small ones", value: OpeningsPolicy.Mode.ignoreSmall),
                RetroRadioOption("Deduct none", value: OpeningsPolicy.Mode.doNotDeduct),
            ]
        )
        if policy.mode == .ignoreSmall {
            FinishNumberField(
                title: "Small means under",
                stored: policy.smallOpeningArea,
                unit: .plain("m²"),
                range: OpeningsPolicy.thresholdRange,
                isEstimate: true,
                onCommit: { onChange(OpeningsPolicy(mode: policy.mode, smallOpeningArea: $0)) },
                onEndEditing: onEndEditing
            )
        }
    }
}
