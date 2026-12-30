import Foundation

/// Search text plus filters of the catalog list.
public struct CatalogQuery: Equatable, Sendable {
    public var searchText: String
    public var category: FurnitureCategory?
    public var source: FurnitureSource?

    public init(searchText: String = "", category: FurnitureCategory? = nil, source: FurnitureSource? = nil) {
        self.searchText = searchText
        self.category = category
        self.source = source
    }

    /// Every word of `searchText` must occur in the name, brand, category name or article
    /// number (ignoring case and diacritics); a word of digits also matches an article
    /// number without its dots ("12345678" finds "123.456.78"). A blank search matches all.
    public func matches(_ item: FurnitureItem) -> Bool {
        if let category, item.category != category { return false }
        if let source, item.source != source { return false }
        let tokens = Self.fold(searchText).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return true }

        let haystack = Self.fold(
            [item.name, item.brand ?? "", item.category.displayName, item.articleNumber ?? ""].joined(separator: " ")
        )
        let articleDigits = Self.digits(of: item.articleNumber ?? "")
        return tokens.allSatisfy { token in
            if haystack.contains(token) { return true }
            let tokenDigits = Self.digits(of: token)
            let isNumeric = !tokenDigits.isEmpty && token.allSatisfy { $0.isNumber || $0 == "." || $0 == "-" }
            return isNumeric && articleDigits.contains(tokenDigits)
        }
    }

    public func filter(_ items: [FurnitureItem]) -> [FurnitureItem] {
        items.filter(matches)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func digits(of text: String) -> String {
        String(text.filter { $0.isASCII && $0.isNumber })
    }
}

/// One group of the catalog list.
public struct CatalogSection: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case myFurniture
        case ikea
        case generic
    }

    public var kind: Kind
    public var title: String
    public var items: [FurnitureItem]
    public var id: String { kind.rawValue }

    public init(kind: Kind, title: String, items: [FurnitureItem]) {
        self.kind = kind
        self.title = title
        self.items = items
    }
}

public enum CatalogSections {
    /// Groups `items` as "My furniture" (scanned and RoomPlan), "IKEA" and "Generic", in
    /// that order, keeping the item order within a group. Empty groups are omitted.
    public static func make(from items: [FurnitureItem]) -> [CatalogSection] {
        let titles: [CatalogSection.Kind: String] = [
            .myFurniture: "My furniture", .ikea: "IKEA", .generic: "Generic",
        ]
        return CatalogSection.Kind.allCases.compactMap { kind in
            let members = items.filter { Self.kind(of: $0.source) == kind }
            guard !members.isEmpty else { return nil }
            return CatalogSection(kind: kind, title: titles[kind] ?? "", items: members)
        }
    }

    private static func kind(of source: FurnitureSource) -> CatalogSection.Kind {
        switch source {
        case .scanned, .roomplan: .myFurniture
        case .ikea: .ikea
        case .generic: .generic
        }
    }
}
