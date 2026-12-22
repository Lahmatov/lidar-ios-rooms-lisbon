import Foundation

/// IKEA article numbers: eight digits, written `123.456.78`.
public enum IKEAArticleNumber {
    public static let digitCount = 8

    /// The canonical `123.456.78` form of `raw`, which may contain dots, spaces or
    /// dashes; `nil` when `raw` does not hold exactly eight digits (or holds letters).
    public static func normalized(_ raw: String) -> String? {
        var digits: [Character] = []
        for character in raw {
            if character.isASCII, character.isNumber {
                digits.append(character)
            } else if character == "." || character == "-" || character == " " {
                continue
            } else {
                return nil
            }
        }
        guard digits.count == digitCount else { return nil }
        let first = String(digits[0..<3])
        let second = String(digits[3..<6])
        let third = String(digits[6..<8])
        return "\(first).\(second).\(third)"
    }
}

/// What the user gave the "Add by link" flow.
public enum IKEAProductQuery: Equatable, Sendable {
    /// A product page on an IKEA site. Only this single page is read.
    case link(URL)
    /// An article number (any spelling `IKEAArticleNumber.normalized` accepts) and,
    /// optionally, the product name to help the search.
    case article(number: String, name: String?)
}

/// Product data read from one public IKEA page, before the user has confirmed it.
/// Every field stays editable in the confirmation form; unknown values are `nil`.
public struct IKEAProductDraft: Equatable, Sendable {
    public var name: String
    /// Canonical `123.456.78`, when the page showed one.
    public var articleNumber: String?
    public var category: FurnitureCategory
    public var widthCm: Double?
    public var depthCm: Double?
    public var heightCm: Double?
    public var price: FurniturePrice?
    public var productURL: URL?

    public init(
        name: String,
        articleNumber: String? = nil,
        category: FurnitureCategory = .other,
        widthCm: Double? = nil,
        depthCm: Double? = nil,
        heightCm: Double? = nil,
        price: FurniturePrice? = nil,
        productURL: URL? = nil
    ) {
        self.name = name
        self.articleNumber = articleNumber
        self.category = category
        self.widthCm = widthCm
        self.depthCm = depthCm
        self.heightCm = heightCm
        self.price = price
        self.productURL = productURL
    }

    /// `true` when all three dimensions are known, so the draft can become an item
    /// without the user typing a size.
    public var hasAllDimensions: Bool {
        widthCm != nil && depthCm != nil && heightCm != nil
    }
}

/// Errors of the IKEA "Add by link" flow that are not Claude API errors
/// (those arrive as `ClaudeError`).
public enum IKEAImportError: Error, Equatable, Sendable, LocalizedError {
    /// The link is not an `https` page on an IKEA site.
    case invalidLink
    /// The article number does not have eight digits.
    case invalidArticleNumber
    /// The page could not be opened by the web fetch tool; the text is its error code.
    case pageUnavailable(String)
    /// The page was read but no product data could be taken from it.
    case productNotFound

    public var errorDescription: String? {
        switch self {
        case .invalidLink:
            "Paste a link to a product page on ikea.com (starting with https://)."
        case .invalidArticleNumber:
            "IKEA article numbers have eight digits, like 123.456.78."
        case .pageUnavailable:
            "The product page couldn't be opened. Check the link, or enter the details by hand."
        case .productNotFound:
            "No product details were found on that page. You can enter them by hand."
        }
    }
}

/// Reads one IKEA product. IKEA has no public API, so the live implementation asks the
/// Claude Messages API to open that single public page with its server-side web fetch
/// tool (web search only when just an article number is known) and to return the data
/// through a strict JSON tool schema. Nothing is scraped or downloaded in bulk.
///
/// The result is only a draft: the UI shows it for confirmation and the user can edit
/// every field before it is saved.
public protocol IKEAProductImporting: Sendable {
    /// - Throws: `IKEAImportError` for bad input or a page without product data,
    ///   `ClaudeError` for API problems (missing key, rate limit, refusal, …),
    ///   `CancellationError` when the calling task is cancelled.
    func importProduct(_ query: IKEAProductQuery) async throws -> IKEAProductDraft
}
