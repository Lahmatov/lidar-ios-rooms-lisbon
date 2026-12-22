import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("CatalogNumberParser")
struct CatalogNumberParserTests {
    static let english = Locale(identifier: "en_US")
    static let german = Locale(identifier: "de_DE")

    @Test(arguments: [
        ("62.5", 62.5), ("62,5", 62.5), ("  80 ", 80), (".5", 0.5), ("1,234.5", 1234.5), ("1.234,5", 1234.5),
    ])
    func parsesCommonForms(text: String, expected: Double) {
        #expect(CatalogNumberParser.double(from: text, locale: Self.english) == expected)
    }

    @Test func singleSeparatorWithThreeDigitsFollowsTheLocale() {
        #expect(CatalogNumberParser.double(from: "1.500", locale: Self.german) == 1500)
        #expect(CatalogNumberParser.double(from: "1.500", locale: Self.english) == 1.5)
        #expect(CatalogNumberParser.double(from: "1,500", locale: Self.english) == 1500)
    }

    @Test(arguments: ["", "  ", "abc", "-5", "+5", "1..5", "1,2,3", "12cm", "1.2.3.4"])
    func rejectsInvalidText(text: String) {
        #expect(CatalogNumberParser.decimal(from: text, locale: Self.english) == nil)
    }
}

@MainActor
@Suite("FurnitureItemEditorViewModel")
struct FurnitureItemEditorViewModelTests {
    static let english = Locale(identifier: "en_US")

    let store = FurnitureFakeCatalogStore()
    let settings = InMemorySettingsStore()

    var services: FurnitureServices { FurnitureTestSupport.services(catalogStore: store) }

    func newCustom() -> FurnitureItemEditorViewModel {
        FurnitureItemEditorViewModel(furniture: services, settingsStore: settings, locale: Self.english)
    }

    func editing(_ item: FurnitureItem, origin: FurnitureCatalog.Origin? = .user) -> FurnitureItemEditorViewModel {
        FurnitureItemEditorViewModel(
            furniture: services, settingsStore: settings, editing: item, origin: origin, locale: Self.english
        )
    }

    func fillValid(_ editor: FurnitureItemEditorViewModel) {
        editor.name = "Desk"
        editor.widthText = "120"
        editor.depthText = "60"
        editor.heightText = "75"
    }

    // MARK: New custom item

    @Test func newCustomStartsWithEmptyDimensions() {
        let editor = newCustom()
        #expect(editor.mode == .newCustom)
        #expect(editor.widthText.isEmpty && editor.depthText.isEmpty && editor.heightText.isEmpty)
        #expect(editor.source == .generic)
        #expect(!editor.isValid)
    }

    @Test func requiredMessagesAppearOnlyAfterFirstSave() async {
        let editor = newCustom()
        #expect(editor.message(for: .name) == nil)

        let saved = await editor.save()

        #expect(saved == nil)
        #expect(editor.message(for: .name) != nil)
        #expect(editor.message(for: .width) != nil)
        #expect(store.snapshot.savedItems.isEmpty)
    }

    @Test func malformedNumberIsFlaggedImmediately() {
        let editor = newCustom()
        editor.widthText = "abc"
        #expect(editor.message(for: .width) != nil)
    }

    @Test func savesCustomItemWithCentimetres() async {
        let editor = newCustom()
        fillValid(editor)
        editor.selectCategory(.desk)

        let saved = await editor.save()

        #expect(saved?.name == "Desk")
        #expect(saved?.category == .desk)
        #expect(saved?.widthCm == 120)
        #expect(saved?.depthCm == 60)
        #expect(saved?.heightCm == 75)
        #expect(saved?.source == .generic)
        #expect(store.snapshot.savedItems.count == 1)
    }

    @Test func colourFollowsCategoryUntilChangedByHand() {
        let editor = newCustom()
        editor.selectCategory(.sofa)
        #expect(editor.colorHex == GenericFurnitureCatalog.defaultColor(for: .sofa).hexString)

        editor.colorHex = "#112233"
        editor.selectCategory(.bed)
        #expect(editor.colorHex == "#112233")
    }

    // MARK: Units

    @Test func millimetresAreConvertedToCentimetres() async {
        settings.save(AppSettings(lengthUnit: .mm))
        let editor = newCustom()
        editor.name = "Shelf"
        editor.widthText = "1200"
        editor.depthText = "355"
        editor.heightText = "1850"

        let saved = await editor.save()

        #expect(saved?.widthCm == 120)
        #expect(saved?.depthCm == 35.5)
        #expect(saved?.heightCm == 185)
    }

    @Test func existingItemIsShownInTheSettingsUnit() {
        settings.save(AppSettings(lengthUnit: .mm))
        let item = FurnitureTestSupport.item(widthCm: 62.5, depthCm: 90, heightCm: 80)
        let editor = editing(item)
        #expect(editor.widthText == "625")
        #expect(editor.depthText == "900")
    }

    @Test func decimalCommaIsAcceptedInAGermanLocale() async {
        let editor = FurnitureItemEditorViewModel(
            furniture: services, settingsStore: settings, locale: Locale(identifier: "de_DE")
        )
        editor.name = "Tisch"
        editor.widthText = "62,5"
        editor.depthText = "60"
        editor.heightText = "75"
        let saved = await editor.save()
        #expect(saved?.widthCm == 62.5)
    }

    @Test(arguments: [("0", false), ("0.5", false), ("1", true), ("1000", true), ("1000.5", false)])
    func dimensionRangeIsEnforced(text: String, isAccepted: Bool) {
        let editor = newCustom()
        fillValid(editor)
        editor.widthText = text
        #expect((editor.message(for: .width) == nil) == isAccepted)
        #expect(editor.isValid == isAccepted)
    }

    @Test func rangeMessageNamesTheUnit() {
        settings.save(AppSettings(lengthUnit: .mm))
        let editor = newCustom()
        editor.widthText = "5"
        #expect(editor.message(for: .width)?.contains("mm") == true)
    }

    // MARK: Other fields

    @Test func invalidFieldsProduceMessages() {
        let editor = newCustom()
        fillValid(editor)
        editor.colorHex = "nope"
        editor.productLink = "ftp://example.com"
        editor.priceText = "free"
        editor.currencyCode = "EURO"
        editor.name = String(repeating: "a", count: FurnitureItem.maxNameLength + 1)

        #expect(editor.message(for: .color) != nil)
        #expect(editor.message(for: .productLink) != nil)
        #expect(editor.message(for: .price) != nil)
        #expect(editor.message(for: .currency) != nil)
        #expect(editor.message(for: .name) != nil)
    }

    @Test func priceAndLinkAreSaved() async {
        let editor = newCustom()
        fillValid(editor)
        editor.priceText = "199.99"
        editor.currencyCode = "eur"
        editor.productLink = "https://example.com/desk"
        editor.brand = "  Acme "
        editor.articleNumber = " A-1 "

        let saved = await editor.save()

        #expect(saved?.price == FurniturePrice(amount: Decimal(string: "199.99") ?? 0, currencyCode: "EUR"))
        #expect(saved?.productURL?.absoluteString == "https://example.com/desk")
        #expect(saved?.brand == "Acme")
        #expect(saved?.articleNumber == "A-1")
    }

    @Test func blankOptionalFieldsBecomeNil() async {
        let editor = newCustom()
        fillValid(editor)
        let saved = await editor.save()
        #expect(saved?.price == nil)
        #expect(saved?.productURL == nil)
        #expect(saved?.brand == nil)
    }

    @Test func ikeaArticleNumberIsNormalisedAndChecked() async {
        let item = FurnitureTestSupport.item(source: .ikea, articleNumber: "123.456.78")
        let editor = editing(item)
        editor.articleNumber = "12345"
        #expect(editor.message(for: .articleNumber) != nil)
        #expect(editor.isValid == false)

        editor.articleNumber = "987-654-32"
        let saved = await editor.save()
        #expect(saved?.articleNumber == "987.654.32")
    }

    @Test func frontIsLockedWhenAModelIsAttached() async {
        let item = FurnitureTestSupport.item(front: .positiveX, source: .scanned, modelPath: "a/model.usdz")
        let editor = editing(item)
        #expect(!editor.canEditFront)
        editor.front = .negativeZ
        let saved = await editor.save()
        #expect(saved?.front == .positiveX)
        #expect(saved?.modelPath == "a/model.usdz")
    }

    // MARK: Editing

    @Test func editKeepsIdentityAndUntouchedFields() async {
        let item = FurnitureTestSupport.item(name: "Old", source: .scanned, modelPath: "a/model.usdz")
        let editor = editing(item)
        editor.name = "New"
        let saved = await editor.save()

        #expect(saved?.id == item.id)
        #expect(saved?.name == "New")
        #expect(saved?.source == .scanned)
        #expect(saved?.widthCm == item.widthCm)
        #expect(saved?.modelPath == item.modelPath)
    }

    @Test func editingABuiltInItemStoresAnOverrideWithTheSameID() async {
        let builtIn = FurnitureTestSupport.item(
            id: FurnitureItem.stableID(namespace: FurnitureItem.genericNamespace, index: 3), name: "Sofa"
        )
        let editor = editing(builtIn, origin: .builtIn)
        #expect(editor.isEditingBuiltIn)
        #expect(editor.overrideNote != nil)
        editor.widthText = "210"

        let saved = await editor.save()

        #expect(saved?.id == builtIn.id)
        #expect(store.snapshot.savedItems.map(\.id) == [builtIn.id])
        #expect(store.snapshot.savedItems.first?.widthCm == 210)
    }

    @Test func userItemIsNotTreatedAsBuiltIn() {
        #expect(editing(FurnitureTestSupport.item(), origin: .user).overrideNote == nil)
    }

    // MARK: Save failure

    @Test func saveFailureKeepsTheFormAndShowsMessage() async {
        store.update { $0.saveError = .writeFailed("disk full") }
        let editor = newCustom()
        fillValid(editor)

        let saved = await editor.save()

        #expect(saved == nil)
        #expect(editor.saveError != nil)
        #expect(editor.name == "Desk")
        #expect(editor.widthText == "120")
        #expect(!editor.isSaving)

        store.update { $0.saveError = nil }
        let retry = await editor.save()
        #expect(retry != nil)
        #expect(editor.saveError == nil)
    }

    // MARK: IKEA draft

    @Test func draftIsPrefilledAndVerified() async {
        let draft = IKEAProductDraft(
            name: " Malm ", articleNumber: "123.456.78", category: .bed,
            widthCm: 160, depthCm: 209, heightCm: 38,
            price: FurniturePrice(amount: 199, currencyCode: "EUR"),
            productURL: URL(string: "https://www.ikea.com/pt/pt/p/malm-123/")
        )
        let editor = FurnitureItemEditorViewModel(
            furniture: services, settingsStore: settings, draft: draft, locale: Self.english
        )
        #expect(editor.mode == .ikeaDraft)
        #expect(editor.brand == "IKEA")
        #expect(editor.isVerified)
        #expect(editor.isValid)

        let saved = await editor.save()
        #expect(saved?.source == .ikea)
        #expect(saved?.brand == "IKEA")
        #expect(saved?.isVerified == true)
        #expect(saved?.name == "Malm")
        #expect(saved?.category == .bed)
        #expect(saved?.price?.currencyCode == "EUR")
    }

    @Test func missingDimensionsAreFlaggedAndBlockSaving() async {
        let draft = IKEAProductDraft(name: "Billy", category: .bookshelf, widthCm: 80, depthCm: nil, heightCm: nil)
        let editor = FurnitureItemEditorViewModel(
            furniture: services, settingsStore: settings, draft: draft, locale: Self.english
        )
        #expect(editor.widthText == "80")
        #expect(editor.depthText.isEmpty)
        #expect(editor.message(for: .depth)?.contains("Not found") == true)
        #expect(editor.message(for: .width) == nil)

        let blocked = await editor.save()
        #expect(blocked == nil)
        #expect(store.snapshot.savedItems.isEmpty)

        editor.depthText = "28"
        editor.heightText = "202"
        let saved = await editor.save()
        #expect(saved?.depthCm == 28)
        #expect(saved?.heightCm == 202)
    }
}
