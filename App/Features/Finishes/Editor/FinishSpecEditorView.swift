import SwiftUI
import ScanSpaceKit

/// The finish of the selected surface: kind, name, colour, parameters and price.
struct FinishSpecEditorView: View {
    let model: FinishesEditorViewModel
    let surface: RoomSurface
    let title: String

    var body: some View {
        RetroGroupBox(title) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                if case .wallFace(let face) = surface {
                    wallFace(face)
                } else {
                    editor
                }
            }
        }
    }

    @ViewBuilder
    private func wallFace(_ face: WallFaceRef) -> some View {
        if model.finish(for: surface) == nil {
            RetroHint("This wall follows the finish of all walls.")
            Button("Use a Different Finish Here") { model.overrideWall(face) }
                .buttonStyle(.retro(.normal, fillsWidth: true))
        } else {
            editor
            Button("Follow All Walls Again") { model.clearOverride(face) }
                .buttonStyle(.retro(.normal, fillsWidth: true))
        }
    }

    @ViewBuilder
    private var editor: some View {
        let spec = model.finish(for: surface)
        kindPicker(spec)
        if let spec, spec.kind != .noFinish {
            FinishNameField(
                name: spec.name,
                onChange: { model.setName($0, for: surface) },
                onEndEditing: { model.endEditingStep() }
            )
            FinishColorField(color: spec.color) { color, isContinuous in
                model.setColor(color, for: surface, isContinuous: isContinuous)
            }
            FinishParameterFields(model: model, surface: surface, product: spec.product)
            FinishPriceFields(
                title: "Price \(spec.kind.priceUnitLabel ?? "")",
                price: spec.unitPrice,
                defaultCurrencyCode: model.defaultCurrencyCode,
                onEndEditing: { model.endEditingStep() },
                onChange: { model.setPrice($0, for: surface) }
            )
        }
    }

    private func kindPicker(_ spec: FinishSpec?) -> some View {
        var options: [RetroRadioOption<FinishKind?>] = []
        // A wall with its own finish goes back to "all walls" with its button instead.
        if surface.surfaceKind != .wall || surface == .wallDefault {
            options.append(RetroRadioOption("Not chosen", value: nil))
        }
        options += surface.surfaceKind.allowedKinds.map { RetroRadioOption($0.displayName, value: Optional($0)) }
        return RetroMenuPicker(
            "Finish",
            selection: Binding(get: { spec?.kind }, set: { model.setKind($0, for: surface) }),
            options: options
        )
    }
}

/// The product name. Keeps the typed text (the stored name is trimmed).
private struct FinishNameField: View {
    let name: String
    let onChange: (String) -> Void
    let onEndEditing: () -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Text("Product name")
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .accessibilityHidden(true)
            TextField("Name", text: $text)
                .focused($isFocused)
                .accessibilityLabel("Product name")
                .retroTextField()
        }
        .onAppear { text = name }
        .onChange(of: text) { _, newText in
            if FinishSpec.normalizedName(newText) != name { onChange(newText) }
        }
        .onChange(of: name) { _, newName in
            // A blank field is stored as the kind's name; leave it blank while typing.
            if !isFocused, FinishSpec.normalizedName(text) != newName { text = newName }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                text = name
                onEndEditing()
            }
        }
    }
}

/// Amount and currency of one unit. An empty amount means the price is unknown.
struct FinishPriceFields: View {
    let title: String
    let price: FurniturePrice?
    let defaultCurrencyCode: String
    let onEndEditing: () -> Void
    let onChange: (FurniturePrice?) -> Void

    @State private var amount = ""
    @State private var currency = ""
    @FocusState private var isFocused: Bool
    @Environment(\.locale) private var locale

    init(
        title: String,
        price: FurniturePrice?,
        defaultCurrencyCode: String,
        onEndEditing: @escaping () -> Void,
        onChange: @escaping (FurniturePrice?) -> Void
    ) {
        self.title = title
        self.price = price
        self.defaultCurrencyCode = defaultCurrencyCode
        self.onEndEditing = onEndEditing
        self.onChange = onChange
    }

    private var input: FinishPriceInput {
        FinishFieldValues.price(amountText: amount, currencyCode: currency, locale: locale)
    }

    private var problem: String? {
        switch input {
        case .empty, .price: nil
        case .invalidAmount: "Enter a price, for example 19.99."
        case .invalidCurrency: "Use a three-letter currency code, like EUR."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Text(title)
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RetroMetrics.spacing) {
                    amountField
                    currencyField.frame(maxWidth: 110)
                }
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    amountField
                    currencyField
                }
            }
            if let problem {
                FinishProblemLabel(text: problem)
            }
        }
        .onAppear { showStored() }
        .onChange(of: amount) { _, _ in commit() }
        .onChange(of: currency) { _, _ in commit() }
        .onChange(of: price) { _, _ in
            if !isFocused { showStored() }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { onEndEditing() }
        }
    }

    private var amountField: some View {
        TextField("Unknown", text: $amount)
            .keyboardType(.decimalPad)
            .focused($isFocused)
            .accessibilityLabel(title)
            .accessibilityHint(problem.map { "Problem: " + $0 } ?? "")
            .retroTextField()
    }

    private var currencyField: some View {
        TextField("Currency", text: $currency)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .focused($isFocused)
            .accessibilityLabel("Currency of \(title)")
            .retroTextField()
    }

    private func showStored() {
        amount = FinishFieldValues.amountText(price, locale: locale)
        currency = price?.currencyCode ?? (currency.isEmpty ? defaultCurrencyCode : currency)
    }

    private func commit() {
        // Showing the stored price is not an edit.
        if let price, amount == FinishFieldValues.amountText(price, locale: locale), currency == price.currencyCode { return }
        switch input {
        case .empty:
            if price != nil { onChange(nil) }
        case .price(let typed):
            if typed != price { onChange(typed) }
        case .invalidAmount, .invalidCurrency:
            break
        }
    }
}
