import SwiftUI
import UIKit
import ScanSpaceKit

/// "Custom item" and "Edit" as a sheet with its own `NavigationStack`.
struct FurnitureItemEditorSheet: View {
    private let onSaved: @MainActor (FurnitureItem) -> Void

    @State private var viewModel: FurnitureItemEditorViewModel
    @Environment(\.dismiss) private var dismiss

    init(viewModel: FurnitureItemEditorViewModel, onSaved: @escaping @MainActor (FurnitureItem) -> Void) {
        self.onSaved = onSaved
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            FurnitureItemEditorContent(viewModel: viewModel, onSaved: onSaved)
                .retroScreen()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        RetroBarButton("Cancel") { dismiss() }
                    }
                }
        }
        .retroNavigationContainer()
        .retroSheet()
        .interactiveDismissDisabled(viewModel.isSaving)
    }
}

/// The form and the Save button, without a navigation stack, so the IKEA import can show it
/// in its own stack. Saving dismisses the enclosing sheet.
struct FurnitureItemEditorContent: View {
    @Bindable var viewModel: FurnitureItemEditorViewModel
    let onSaved: @MainActor (FurnitureItem) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                if let note = viewModel.overrideNote {
                    RetroHint(note)
                }
                basicsGroup
                sizeGroup
                appearanceGroup
                productGroup
            }
            .padding(RetroMetrics.windowPadding)
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .background(RetroColor.face.ignoresSafeArea())
        .navigationTitle(viewModel.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if viewModel.isSaving {
                    // NOTE: the busy bar is the retro one; a fixed width keeps the bar's
                    // title area from growing. Check it on a device.
                    ProgressView()
                        .progressViewStyle(.retro)
                        .frame(width: 72)
                        .accessibilityLabel("Saving")
                } else {
                    RetroBarButton(viewModel.saveTitle) { save() }
                }
            }
        }
        .retroMessageBox(
            "Can't save",
            isPresented: saveErrorBinding,
            kind: .error,
            message: viewModel.saveError ?? "",
            actions: [RetroMessageBoxAction("OK", role: .defaultAction) { viewModel.dismissSaveError() }]
        )
    }

    private func save() {
        Task {
            if let saved = await viewModel.save() {
                onSaved(saved)
                dismiss()
            }
        }
    }

    // MARK: Groups

    private var basicsGroup: some View {
        RetroGroupBox("Item") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                TextField("Name", text: $viewModel.name)
                    .textInputAutocapitalization(.sentences)
                    .retroTextField()
                message(for: .name)
                RetroMenuPicker(
                    "Category",
                    selection: Binding(
                        get: { viewModel.category },
                        set: { viewModel.selectCategory($0) }
                    ),
                    options: FurnitureCategory.allCases.map { RetroRadioOption($0.displayName, value: $0) }
                )
            }
        }
    }

    private var sizeGroup: some View {
        let symbol = viewModel.lengthUnit.symbol
        return RetroGroupBox("Size") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                numberField("Width (\(symbol))", text: $viewModel.widthText, field: .width)
                numberField("Depth (\(symbol))", text: $viewModel.depthText, field: .depth)
                numberField("Height (\(symbol))", text: $viewModel.heightText, field: .height)
                RetroMenuPicker(
                    "Front side",
                    selection: $viewModel.front,
                    options: FurnitureFront.allCases.map { RetroRadioOption($0.displayName, value: $0) }
                )
                .disabled(!viewModel.canEditFront)
                footnote(
                    viewModel.canEditFront
                        ? "Width runs left to right, depth front to back. The front is the side you sit on or open."
                        : "The front is fixed because a 3D model is attached. Remove the model to change it."
                )
            }
        }
    }

    private var appearanceGroup: some View {
        RetroGroupBox("Appearance") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                // NOTE: no retro colour picker exists; the system colour picker opens as its own
                // system sheet, so it stays.
                ColorPicker("Colour", selection: colorBinding, supportsOpacity: false)
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .frame(minHeight: RetroMetrics.minimumHitTarget)
                RetroValueRow("Colour code", value: viewModel.colorHex)
                message(for: .color)
                footnote("The colour is used for the box that stands in for the item until it has a 3D model.")
            }
        }
    }

    private var productGroup: some View {
        RetroGroupBox("Product") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                TextField("Brand", text: $viewModel.brand)
                    .retroTextField()
                message(for: .brand)
                TextField("Article number", text: $viewModel.articleNumber)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .retroTextField()
                message(for: .articleNumber)
                TextField("Product link", text: $viewModel.productLink)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .retroTextField()
                message(for: .productLink)
                priceFields
                message(for: .price)
                message(for: .currency)
                Toggle("Sizes checked", isOn: $viewModel.isVerified)
                    .toggleStyle(.retroCheckbox)
                footnote("Turn on “Sizes checked” once the dimensions match the product page or a tape measure.")
            }
        }
    }

    private var priceFields: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RetroMetrics.spacing) {
                priceField
                currencyField.frame(maxWidth: 110)
            }
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                priceField
                currencyField
            }
        }
    }

    private var priceField: some View {
        TextField("Price", text: $viewModel.priceText)
            .keyboardType(.decimalPad)
            .retroTextField()
    }

    private var currencyField: some View {
        TextField("Currency", text: $viewModel.currencyCode)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .retroTextField()
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Helpers

    private func numberField(_ title: String, text: Binding<String>, field: FurnitureItemEditorViewModel.Field) -> some View {
        // The problem is also read when VoiceOver focuses the field itself, not only when
        // the user swipes on to the message below it.
        let problemHint: String = viewModel.message(for: field).map { "Problem: " + $0 } ?? ""
        return VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Text(title)
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .accessibilityHidden(true)
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
                .accessibilityHint(problemHint)
                .retroTextField()
            message(for: field)
        }
    }

    @ViewBuilder
    private func message(for field: FurnitureItemEditorViewModel.Field) -> some View {
        if let text = viewModel.message(for: field) {
            // An icon next to the text: the problem is not signalled by colour alone.
            Label(text, systemImage: "exclamationmark.circle")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.errorText)
                .accessibilityLabel("Problem: \(text)")
        }
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.saveError != nil },
            set: { if !$0 { viewModel.dismissSaveError() } }
        )
    }

    /// Bridges `FurnitureColor` and `Color` through sRGB components.
    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(furnitureColor: viewModel.color) },
            set: { newValue in
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 0
                if UIColor(newValue).getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                    viewModel.color = FurnitureColor(red: Double(red), green: Double(green), blue: Double(blue))
                }
            }
        )
    }
}

#Preview {
    let dependencies = AppDependencies.preview()
    FurnitureItemEditorSheet(
        viewModel: FurnitureItemEditorViewModel(
            furniture: dependencies.furniture, settingsStore: dependencies.settingsStore
        ),
        onSaved: { _ in }
    )
}
