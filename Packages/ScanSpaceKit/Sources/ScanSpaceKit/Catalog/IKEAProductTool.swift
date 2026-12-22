import Foundation

/// The client tool through which Claude reports one IKEA product, and the mapping of its
/// (untrusted) input to an `IKEAProductDraft`.
///
/// The schema is strict: `additionalProperties: false`, every property required and
/// nullable where the page may not say (the current models reject forced `tool_choice`, so
/// strictness plus the system prompt is what guarantees the shape).
public enum IKEAProductTool {
    public static let name = "record_ikea_product"

    public static let description = """
        Records the product shown on one IKEA product page. Call it exactly once. \
        Use null for every value the page does not state.
        """

    /// Prices above this are treated as nonsense and dropped.
    public static let maxPriceAmount: Double = 1_000_000

    public static var definition: ClaudeClientTool {
        ClaudeClientTool(name: name, description: description, inputSchema: inputSchema, strict: true)
    }

    static let propertyNames = [
        "name", "articleNumber", "category", "widthCm", "depthCm", "heightCm", "price", "currency", "productURL",
    ]

    // NOTE: nullable values use `anyOf: [{type: X}, {type: "null"}]`, the form the structured
    // outputs docs list as supported. Numeric bounds (`minimum`/`maximum`) are not allowed in
    // strict schemas, so the ranges are enforced in `draft(from:)` instead.
    public static var inputSchema: ClaudeJSONValue {
        let categories = FurnitureCategory.allCases.map { ClaudeJSONValue.string($0.rawValue) }
        let properties: [String: ClaudeJSONValue] = [
            "name": nullable("string", "Product name as shown on the page, e.g. \"KIVIK 3-seat sofa, Tibbleby beige/grey\"."),
            "articleNumber": nullable("string", "IKEA article number, e.g. \"694.405.91\"."),
            "category": .object([
                "type": "string",
                "enum": .array(categories),
                "description": "The closest furniture category, or \"other\".",
            ]),
            "widthCm": nullable("number", "Overall width of the assembled product in centimetres (side to side)."),
            "depthCm": nullable("number", "Overall depth of the assembled product in centimetres (front to back)."),
            "heightCm": nullable("number", "Overall height of the assembled product in centimetres."),
            "price": nullable("number", "The current price shown on the page, as a number."),
            "currency": nullable("string", "ISO 4217 code of that price, e.g. \"EUR\"."),
            "productURL": nullable("string", "The canonical https URL of the product page."),
        ]
        return .object([
            "type": "object",
            "additionalProperties": false,
            "required": .array(propertyNames.map(ClaudeJSONValue.string)),
            "properties": .object(properties),
        ])
    }

    private static func nullable(_ type: String, _ description: String) -> ClaudeJSONValue {
        .object([
            "anyOf": [.object(["type": .string(type)]), .object(["type": "null"])],
            "description": .string(description),
        ])
    }

    // MARK: Mapping

    /// Turns the tool input into a draft, keeping only values that pass validation:
    /// name cleaned and capped, article number canonical, dimensions finite and inside
    /// `FurnitureItem.sizeRangeCm`, a valid price and currency, and a product URL only
    /// when it is an IKEA link (else `fallbackURL`).
    ///
    /// - Throws: `IKEAImportError.productNotFound` when no usable name is left.
    public static func draft(
        from input: IKEAProductToolInput,
        fallbackURL: URL?,
        fallbackArticleNumber: String? = nil
    ) throws -> IKEAProductDraft {
        guard let name = sanitizedText(input.name, maxLength: FurnitureItem.maxNameLength) else {
            throw IKEAImportError.productNotFound
        }
        return IKEAProductDraft(
            name: name,
            articleNumber: input.articleNumber.flatMap(IKEAArticleNumber.normalized) ?? fallbackArticleNumber,
            category: input.category.flatMap(FurnitureCategory.init(rawValue:)) ?? .other,
            widthCm: validDimension(input.widthCm),
            depthCm: validDimension(input.depthCm),
            heightCm: validDimension(input.heightCm),
            price: price(amount: input.price, currency: input.currency),
            productURL: input.productURL.flatMap { IKEAProductLink.validated(string: $0) } ?? fallbackURL
        )
    }

    /// Control and format characters become spaces, whitespace runs collapse, the result
    /// is trimmed and cut to `maxLength` characters; `nil` when nothing is left.
    static func sanitizedText(_ raw: String?, maxLength: Int) -> String? {
        guard let raw else { return nil }
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            scalars.append(CharacterSet.controlCharacters.contains(scalar) ? " " : scalar)
        }
        let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let capped = String(collapsed.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
        return capped.isEmpty ? nil : capped
    }

    private static func validDimension(_ value: Double?) -> Double? {
        guard let value, value.isFinite, FurnitureItem.sizeRangeCm.contains(value) else { return nil }
        return value
    }

    private static func price(amount: Double?, currency: String?) -> FurniturePrice? {
        guard let amount, let currency, amount <= maxPriceAmount else { return nil }
        return FurniturePrice(approximateAmount: amount, currencyCode: currency)
    }
}

/// The raw input of `record_ikea_product`. Decoding is lenient: a value of the wrong type
/// becomes `nil` instead of failing the import (the model's output is untrusted; the
/// draft mapping validates every field). Only a non-object input fails to decode.
public struct IKEAProductToolInput: Equatable, Sendable {
    public var name: String?
    public var articleNumber: String?
    public var category: String?
    public var widthCm: Double?
    public var depthCm: Double?
    public var heightCm: Double?
    public var price: Double?
    public var currency: String?
    public var productURL: String?

    public init(
        name: String?,
        articleNumber: String?,
        category: String?,
        widthCm: Double?,
        depthCm: Double?,
        heightCm: Double?,
        price: Double?,
        currency: String?,
        productURL: String?
    ) {
        self.name = name
        self.articleNumber = articleNumber
        self.category = category
        self.widthCm = widthCm
        self.depthCm = depthCm
        self.heightCm = heightCm
        self.price = price
        self.currency = currency
        self.productURL = productURL
    }
}

extension IKEAProductToolInput: Decodable {
    private enum CodingKeys: String, CodingKey {
        case name, articleNumber, category, widthCm, depthCm, heightCm, price, currency, productURL
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try? container.decodeIfPresent(String.self, forKey: .name),
            articleNumber: try? container.decodeIfPresent(String.self, forKey: .articleNumber),
            category: try? container.decodeIfPresent(String.self, forKey: .category),
            widthCm: try? container.decodeIfPresent(Double.self, forKey: .widthCm),
            depthCm: try? container.decodeIfPresent(Double.self, forKey: .depthCm),
            heightCm: try? container.decodeIfPresent(Double.self, forKey: .heightCm),
            price: try? container.decodeIfPresent(Double.self, forKey: .price),
            currency: try? container.decodeIfPresent(String.self, forKey: .currency),
            productURL: try? container.decodeIfPresent(String.self, forKey: .productURL)
        )
    }
}
