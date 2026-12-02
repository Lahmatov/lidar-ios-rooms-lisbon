import Foundation
import Observation

/// Parses numbers typed by the user. Accepts the locale's decimal separator and, for
/// convenience, the other one when it is unambiguous ("62,5" and "62.5" both work).
public enum CatalogNumberParser {
    /// `nil` for empty text, signs, letters or a layout that cannot be a number.
    ///
    /// A single separator followed by exactly three digits is a thousands separator only
    /// when it is the locale's grouping separator ("1.500" is 1500 in German and 1.5 in
    /// English); otherwise it is the decimal separator.
    public static func decimal(from text: String, locale: Locale = .current) -> Decimal? {
        let compact = text.filter { !$0.isWhitespace }
        guard !compact.isEmpty,
              compact.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) else { return nil }
        guard let normalized = normalized(compact, locale: locale) else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// `Double` form of `decimal(from:locale:)`.
    public static func double(from text: String, locale: Locale = .current) -> Double? {
        guard let value = decimal(from: text, locale: locale) else { return nil }
        return NSDecimalNumber(decimal: value).doubleValue
    }

    private static func normalized(_ text: String, locale: Locale) -> String? {
        let separators: Set<Character> = [".", ","]
        let separatorCount = text.filter { separators.contains($0) }.count
        if separatorCount == 0 { return text }

        if text.contains(".") && text.contains(",") {
            // The last separator is the decimal one, the other kind groups thousands.
            guard let lastIndex = text.lastIndex(where: { separators.contains($0) }) else { return nil }
            let decimalSeparator = text[lastIndex]
            guard text.filter({ $0 == decimalSeparator }).count == 1 else { return nil }
            let groupSeparator: Character = decimalSeparator == "." ? "," : "."
            let integer = text[..<lastIndex].filter { $0 != groupSeparator }
            let fraction = text[text.index(after: lastIndex)...]
            return assemble(integer: String(integer), fraction: String(fraction))
        }

        let separator: Character = text.contains(".") ? "." : ","
        let pieces = text.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        if pieces.count == 2 {
            let isGrouping = String(separator) == locale.groupingSeparator
                && pieces[1].count == 3
                && (1...3).contains(pieces[0].count)
                && pieces[0] != "0"
            return isGrouping ? pieces[0] + pieces[1] : assemble(integer: pieces[0], fraction: pieces[1])
        }
        // "1.234.567": only valid as thousands grouping.
        let head = pieces[0]
        let tail = pieces.dropFirst()
        guard (1...3).contains(head.count), tail.allSatisfy({ $0.count == 3 }) else { return nil }
        return pieces.joined()
    }

    private static func assemble(integer: String, fraction: String) -> String? {
        guard !integer.isEmpty || !fraction.isEmpty else { return nil }
        let whole = integer.isEmpty ? "0" : integer
        return fraction.isEmpty ? whole : "\(whole).\(fraction)"
    }
}

/// The form behind "Custom item", "Edit" and the IKEA confirmation: text fields for every
/// `FurnitureItem` field, per-field messages, and `save()`.
///
/// Dimensions are typed in the Settings length unit and stored in centimetres. Editing a
/// built-in item stores a user item with the same id (an override).
@MainActor
@Observable
public final class FurnitureItemEditorViewModel {
    public enum Mode: Equatable, Sendable {
        /// A new generic item.
        case newCustom
        /// An existing item (the user's own or a built-in one).
        case edit
        /// A product read from an IKEA page, to be reviewed before it is saved.
        case ikeaDraft
    }

    public enum Field: Hashable, Sendable, CaseIterable {
        case name, width, depth, height, color, brand, articleNumber, productLink, price, currency
    }

    /// What is wrong with a field; `isMissing` problems stay hidden until the first save attempt.
    private struct Problem {
        var text: String
        var isMissing: Bool
    }

    public let mode: Mode
    public let lengthUnit: LengthUnit
    /// `true` when the item is a built-in one without a user copy yet: saving creates the override.
    public let isEditingBuiltIn: Bool

    public var name: String
    public private(set) var category: FurnitureCategory
    public var widthText: String
    public var depthText: String
    public var heightText: String
    public var front: FurnitureFront
    /// `#RRGGBB`.
    public var colorHex: String
    public var brand: String
    public var articleNumber: String
    public var productLink: String
    public var priceText: String
    public var currencyCode: String
    public var isVerified: Bool

    public private(set) var isSaving = false
    /// Why the last `save()` failed (store error); the form stays as it is.
    public private(set) var saveError: String?
    /// Becomes `true` at the first `save()`; then missing required values are flagged too.
    public private(set) var showsAllMessages: Bool

    @ObservationIgnored private let furniture: FurnitureServices
    @ObservationIgnored private let base: FurnitureItem
    @ObservationIgnored private let locale: Locale
    /// Dimensions that were not found on the IKEA page.
    @ObservationIgnored private let flaggedFields: Set<Field>

    public init(
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        mode: Mode,
        item: FurnitureItem,
        origin: FurnitureCatalog.Origin? = nil,
        blankFields: Set<Field> = [],
        locale: Locale = .current
    ) {
        self.furniture = furniture
        self.mode = mode
        self.base = item
        self.locale = locale
        let unit = settingsStore.load().lengthUnit
        self.lengthUnit = unit
        self.isEditingBuiltIn = origin == .builtIn
        self.flaggedFields = blankFields
        self.showsAllMessages = !blankFields.isEmpty

        func text(_ field: Field, _ cm: Double) -> String {
            blankFields.contains(field) ? "" : FurnitureItemEditorViewModel.fieldNumber(cm: cm, unit: unit, locale: locale)
        }
        name = item.name
        category = item.category
        widthText = text(.width, item.widthCm)
        depthText = text(.depth, item.depthCm)
        heightText = text(.height, item.heightCm)
        front = item.front
        colorHex = item.color.hexString
        brand = item.brand ?? ""
        articleNumber = item.articleNumber ?? ""
        productLink = item.productURL?.absoluteString ?? ""
        priceText = item.price.map { FurnitureItemEditorViewModel.fieldAmount($0.amount, locale: locale) } ?? ""
        currencyCode = item.price?.currencyCode ?? locale.currency?.identifier ?? "EUR"
        isVerified = item.isVerified
    }

    /// A new custom item; the dimension fields start empty.
    public convenience init(
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        locale: Locale = .current
    ) {
        let start = GenericFurnitureCatalog.customItem(
            name: "",
            category: .other,
            size: FurnitureSize(widthCm: 50, depthCm: 50, heightCm: 50)
        )
        self.init(
            furniture: furniture, settingsStore: settingsStore, mode: .newCustom, item: start,
            blankFields: [], locale: locale
        )
        widthText = ""
        depthText = ""
        heightText = ""
    }

    /// Edits `item`; pass its `origin` so a built-in item is saved as an override.
    public convenience init(
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        editing item: FurnitureItem,
        origin: FurnitureCatalog.Origin?,
        locale: Locale = .current
    ) {
        self.init(
            furniture: furniture, settingsStore: settingsStore, mode: .edit, item: item,
            origin: origin, locale: locale
        )
    }

    /// Reviews an IKEA product. Missing dimensions stay empty and are flagged; saving is
    /// blocked until they are filled in. The result counts as verified (the user reviewed it).
    public convenience init(
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        draft: IKEAProductDraft,
        locale: Locale = .current
    ) {
        var item = GenericFurnitureCatalog.customItem(
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            category: draft.category,
            size: FurnitureSize(
                widthCm: draft.widthCm ?? 0, depthCm: draft.depthCm ?? 0, heightCm: draft.heightCm ?? 0
            )
        )
        item.source = .ikea
        item.brand = "IKEA"
        item.articleNumber = draft.articleNumber
        item.productURL = draft.productURL
        item.price = draft.price
        item.isVerified = true

        var blank: Set<Field> = []
        if draft.widthCm == nil { blank.insert(.width) }
        if draft.depthCm == nil { blank.insert(.depth) }
        if draft.heightCm == nil { blank.insert(.height) }
        self.init(
            furniture: furniture, settingsStore: settingsStore, mode: .ikeaDraft, item: item,
            blankFields: blank, locale: locale
        )
    }

    // MARK: Presentation

    public var title: String {
        switch mode {
        case .newCustom: "Custom item"
        case .edit: "Edit item"
        case .ikeaDraft: "Check IKEA product"
        }
    }

    public var saveTitle: String {
        mode == .edit ? "Save" : "Add to catalog"
    }

    /// Explains what saving does to a built-in item.
    public var overrideNote: String? {
        isEditingBuiltIn
            ? "This item comes with the app. Saving keeps your changes as your own copy; you can reset it later."
            : nil
    }

    public var source: FurnitureSource { base.source }

    /// A model is built for one front side, so the front cannot change once a model is attached.
    public var canEditFront: Bool { base.modelPath == nil }

    /// Changes the category; the colour follows when it still is the previous category's default.
    public func selectCategory(_ newCategory: FurnitureCategory) {
        if mode == .newCustom, colorHex == GenericFurnitureCatalog.defaultColor(for: category).hexString {
            colorHex = GenericFurnitureCatalog.defaultColor(for: newCategory).hexString
        }
        category = newCategory
    }

    public var color: FurnitureColor {
        get { FurnitureColor(hex: colorHex) ?? .neutral }
        set { colorHex = newValue.hexString }
    }

    // MARK: Validation

    /// The message for `field`, or `nil` when it is fine or not worth showing yet.
    public func message(for field: Field) -> String? {
        guard let problem = problems()[field] else { return nil }
        if problem.isMissing, !showsAllMessages, !flaggedFields.contains(field) { return nil }
        return problem.text
    }

    /// `true` when every field passes validation.
    public var isValid: Bool { problems().isEmpty }

    private func problems() -> [Field: Problem] {
        var found: [Field: Problem] = [:]
        if let problem = nameProblem() { found[.name] = problem }
        let dimensions: [(Field, String, String)] = [
            (.width, widthText, "width"), (.depth, depthText, "depth"), (.height, heightText, "height"),
        ]
        for (field, text, label) in dimensions {
            if let problem = dimensionProblem(text, label: label, field: field) { found[field] = problem }
        }
        if FurnitureColor(hex: colorHex) == nil {
            found[.color] = Problem(text: "Use a colour like #B8AFA3.", isMissing: false)
        }
        if let problem = articleProblem() { found[.articleNumber] = problem }
        if parsedLink() == nil, !isBlank(productLink) {
            found[.productLink] = Problem(text: "Enter a web address starting with https://.", isMissing: false)
        }
        for (field, problem) in priceProblems() { found[field] = problem }
        let trimmedBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBrand.count > FurnitureItem.maxBrandLength {
            found[.brand] = Problem(
                text: "Use at most \(FurnitureItem.maxBrandLength) characters.", isMissing: false
            )
        }
        return found
    }

    private func nameProblem() -> Problem? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return Problem(text: "Enter a name.", isMissing: true) }
        if trimmed.count > FurnitureItem.maxNameLength {
            return Problem(text: "Use at most \(FurnitureItem.maxNameLength) characters.", isMissing: false)
        }
        return nil
    }

    private func dimensionProblem(_ text: String, label: String, field: Field) -> Problem? {
        if isBlank(text) {
            let prefix = flaggedFields.contains(field) ? "Not found on the page. " : ""
            return Problem(text: "\(prefix)Enter the \(label) in \(lengthUnit.symbol).", isMissing: true)
        }
        guard let cm = lengthCm(from: text) else {
            return Problem(text: "Enter a number, for example 62.5.", isMissing: false)
        }
        guard FurnitureItem.sizeRangeCm.contains(cm) else {
            let low = CatalogItemFormat.number(cm: FurnitureItem.sizeRangeCm.lowerBound, unit: lengthUnit, locale: locale)
            let high = CatalogItemFormat.number(cm: FurnitureItem.sizeRangeCm.upperBound, unit: lengthUnit, locale: locale)
            return Problem(text: "Use a value between \(low) and \(high) \(lengthUnit.symbol).", isMissing: false)
        }
        return nil
    }

    private func articleProblem() -> Problem? {
        guard !isBlank(articleNumber) else { return nil }
        if base.source == .ikea {
            return IKEAArticleNumber.normalized(articleNumber) == nil
                ? Problem(text: "IKEA article numbers have eight digits, like 123.456.78.", isMissing: false)
                : nil
        }
        let trimmed = articleNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > FurnitureItem.maxArticleNumberLength
            ? Problem(text: "Use at most \(FurnitureItem.maxArticleNumberLength) characters.", isMissing: false)
            : nil
    }

    private func priceProblems() -> [Field: Problem] {
        guard !isBlank(priceText) else { return [:] }
        var found: [Field: Problem] = [:]
        if CatalogNumberParser.decimal(from: priceText, locale: locale) == nil {
            found[.price] = Problem(text: "Enter a price, for example 199.99.", isMissing: false)
        }
        if FurniturePrice.normalizedCurrencyCode(currencyCode) == nil {
            found[.currency] = Problem(text: "Use a three-letter currency code, like EUR.", isMissing: false)
        }
        return found
    }

    // MARK: Saving

    /// Validates, stores the item and returns it. On a store error the form is kept and
    /// `saveError` says why. Returns `nil` when the form is invalid or a save is running.
    public func save() async -> FurnitureItem? {
        guard !isSaving else { return nil }
        showsAllMessages = true
        saveError = nil
        guard let candidate = buildItem() else { return nil }

        isSaving = true
        defer { isSaving = false }
        let store = furniture.catalogStore
        do {
            return try await BlockingWork.run { try store.save(candidate.validated()) }
        } catch {
            saveError = CatalogUIMessage.text(for: error)
            return nil
        }
    }

    public func dismissSaveError() {
        saveError = nil
    }

    /// The item the form describes, or `nil` while a field is invalid.
    private func buildItem() -> FurnitureItem? {
        guard problems().isEmpty,
              let width = lengthCm(from: widthText),
              let depth = lengthCm(from: depthText),
              let height = lengthCm(from: heightText) else { return nil }
        var item = base
        item.name = name
        item.category = category
        item.size = FurnitureSize(widthCm: width, depthCm: depth, heightCm: height)
        item.front = canEditFront ? front : base.front
        item.color = color
        item.brand = isBlank(brand) ? nil : brand
        item.articleNumber = tidiedArticleNumber()
        item.productURL = parsedLink()
        item.price = parsedPrice()
        item.isVerified = isVerified
        return item
    }

    private func tidiedArticleNumber() -> String? {
        guard !isBlank(articleNumber) else { return nil }
        if base.source == .ikea { return IKEAArticleNumber.normalized(articleNumber) }
        return articleNumber
    }

    private func parsedPrice() -> FurniturePrice? {
        guard !isBlank(priceText), let amount = CatalogNumberParser.decimal(from: priceText, locale: locale) else {
            return nil
        }
        return FurniturePrice(amount: amount, currencyCode: currencyCode)
    }

    private func parsedLink() -> URL? {
        let trimmed = productLink.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return nil }
        let scheme = url.scheme?.lowercased()
        guard scheme == "https" || scheme == "http", url.host() != nil else { return nil }
        return url
    }

    // MARK: Numbers

    /// The typed length in centimetres. Multiplies before dividing so 1200 mm is exactly 120 cm.
    private func lengthCm(from text: String) -> Double? {
        guard let value = CatalogNumberParser.double(from: text, locale: locale), value.isFinite else { return nil }
        return value * FurnitureItem.centimetresPerMetre / lengthUnit.unitsPerMeter
    }

    private func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A length for an input field: full precision up to two decimals, no grouping.
    private static func fieldNumber(cm: Double, unit: LengthUnit, locale: Locale) -> String {
        let value = cm * unit.unitsPerMeter / FurnitureItem.centimetresPerMetre
        return value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
    }

    // NOTE: Decimal.FormatStyle's `.number.grouping(.never).locale(_)` chain is used from
    // memory of the Foundation API; CI is the compile check.
    private static func fieldAmount(_ amount: Decimal, locale: Locale) -> String {
        amount.formatted(.number.grouping(.never).locale(locale))
    }
}
