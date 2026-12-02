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
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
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
        Form {
            if let note = viewModel.overrideNote {
                Section { Text(note).font(.callout) }
            }
            basicsSection
            sizeSection
            appearanceSection
            productSection
        }
        .navigationTitle(viewModel.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if viewModel.isSaving {
                    ProgressView()
                } else {
                    Button(viewModel.saveTitle) { save() }
                }
            }
        }
        .alert("Can't save", isPresented: saveErrorBinding) {
            Button("OK", role: .cancel) { viewModel.dismissSaveError() }
        } message: {
            Text(viewModel.saveError ?? "")
        }
    }

    private func save() {
        Task {
            if let saved = await viewModel.save() {
                onSaved(saved)
                dismiss()
            }
        }
    }

    // MARK: Sections

    private var basicsSection: some View {
        Section("Item") {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Name", text: $viewModel.name)
                    .textInputAutocapitalization(.sentences)
                message(for: .name)
            }
            Picker("Category", selection: Binding(
                get: { viewModel.category },
                set: { viewModel.selectCategory($0) }
            )) {
                ForEach(FurnitureCategory.allCases, id: \.self) { category in
                    Text(category.displayName).tag(category)
                }
            }
        }
    }

    private var sizeSection: some View {
        let symbol = viewModel.lengthUnit.symbol
        return Section {
            numberField("Width (\(symbol))", text: $viewModel.widthText, field: .width)
            numberField("Depth (\(symbol))", text: $viewModel.depthText, field: .depth)
            numberField("Height (\(symbol))", text: $viewModel.heightText, field: .height)
            Picker("Front side", selection: $viewModel.front) {
                ForEach(FurnitureFront.allCases, id: \.self) { front in
                    Text(front.displayName).tag(front)
                }
            }
            .disabled(!viewModel.canEditFront)
        } header: {
            Text("Size")
        } footer: {
            Text(viewModel.canEditFront
                ? "Width runs left to right, depth front to back. The front is the side you sit on or open."
                : "The front is fixed because a 3D model is attached. Remove the model to change it.")
        }
    }

    private var appearanceSection: some View {
        Section {
            ColorPicker("Colour", selection: colorBinding, supportsOpacity: false)
            LabeledContent("Colour code", value: viewModel.colorHex)
            message(for: .color)
        } header: {
            Text("Appearance")
        } footer: {
            Text("The colour is used for the box that stands in for the item until it has a 3D model.")
        }
    }

    private var productSection: some View {
        Section {
            TextField("Brand", text: $viewModel.brand)
            message(for: .brand)
            TextField("Article number", text: $viewModel.articleNumber)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            message(for: .articleNumber)
            TextField("Product link", text: $viewModel.productLink)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            message(for: .productLink)
            HStack {
                TextField("Price", text: $viewModel.priceText)
                    .keyboardType(.decimalPad)
                TextField("Currency", text: $viewModel.currencyCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .frame(maxWidth: 90)
                    .multilineTextAlignment(.trailing)
            }
            message(for: .price)
            message(for: .currency)
            Toggle("Sizes checked", isOn: $viewModel.isVerified)
        } header: {
            Text("Product")
        } footer: {
            Text("Turn on “Sizes checked” once the dimensions match the product page or a tape measure.")
        }
    }

    // MARK: Helpers

    private func numberField(_ title: String, text: Binding<String>, field: FurnitureItemEditorViewModel.Field) -> some View {
        // The problem is also read when VoiceOver focuses the field itself, not only when
        // the user swipes on to the message below it.
        let problemHint: String = viewModel.message(for: field).map { "Problem: " + $0 } ?? ""
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                TextField("0", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                    .accessibilityHint(problemHint)
            }
            message(for: field)
        }
    }

    @ViewBuilder
    private func message(for field: FurnitureItemEditorViewModel.Field) -> some View {
        if let text = viewModel.message(for: field) {
            // An icon next to the text: the problem is not signalled by colour alone.
            Label(text, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.red)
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
