import Foundation

/// Where a catalog item comes from.
public enum FurnitureSource: String, Codable, CaseIterable, Sendable {
    /// A plain box from the built-in starter set, or a custom item with user dimensions.
    case generic
    /// An IKEA product: the bundled starter set or one added by link.
    case ikea
    /// Made from one of the user's object scans ("Use as furniture").
    case scanned
    /// A piece of furniture RoomPlan detected in a room scan ("Add to my furniture").
    case roomplan

    public var displayName: String {
        switch self {
        case .generic: "Generic"
        case .ikea: "IKEA"
        case .scanned: "Scanned"
        case .roomplan: "From a room scan"
        }
    }

    /// `true` for the sources shown in the catalog's "My furniture" section.
    public var isOwnFurniture: Bool {
        switch self {
        case .scanned, .roomplan: true
        case .generic, .ikea: false
        }
    }
}

/// What kind of furniture an item is. Used for filtering, default colours and the
/// IKEA tool schema. Unknown raw values decode as `.other`, so a catalog written by a
/// newer app version still opens.
public enum FurnitureCategory: String, Codable, CaseIterable, Sendable {
    case sofa
    case armchair
    case chair
    case bed
    case crib
    case table
    case desk
    case wardrobe
    case storage
    case bookshelf
    case tvUnit
    case television
    case appliance
    case bathroom
    case lighting
    case other

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = FurnitureCategory(rawValue: raw) ?? .other
    }

    public var displayName: String {
        switch self {
        case .sofa: "Sofa"
        case .armchair: "Armchair"
        case .chair: "Chair"
        case .bed: "Bed"
        case .crib: "Crib"
        case .table: "Table"
        case .desk: "Desk"
        case .wardrobe: "Wardrobe"
        case .storage: "Storage"
        case .bookshelf: "Bookshelf"
        case .tvUnit: "TV unit"
        case .television: "Television"
        case .appliance: "Appliance"
        case .bathroom: "Bathroom"
        case .lighting: "Lighting"
        case .other: "Other"
        }
    }
}

/// The side of an item's box that is its front (the side you sit on, open or look at),
/// in the item's local axes: X is the width, Z the depth, Y up.
///
/// With the plan conventions of `FloorPlan`, an unrotated item's `positiveZ` side faces
/// the bottom of the 2D plan and the default 3D camera.
public enum FurnitureFront: String, Codable, CaseIterable, Sendable {
    case positiveZ
    case positiveX
    case negativeZ
    case negativeX

    /// Local X component of the unit vector pointing out of the front side.
    public var localX: Double {
        switch self {
        case .positiveX: 1
        case .negativeX: -1
        case .positiveZ, .negativeZ: 0
        }
    }

    /// Local Z component of the unit vector pointing out of the front side.
    public var localZ: Double {
        switch self {
        case .positiveZ: 1
        case .negativeZ: -1
        case .positiveX, .negativeX: 0
        }
    }

    /// Number of right-handed quarter turns about +Y that take `positiveZ` to this side
    /// (`positiveZ` 0, `positiveX` 1, `negativeZ` 2, `negativeX` 3).
    public var quarterTurnsFromPositiveZ: Int {
        switch self {
        case .positiveZ: 0
        case .positiveX: 1
        case .negativeZ: 2
        case .negativeX: 3
        }
    }

    /// The side reached after `turns` further quarter turns about +Y (negative turns go back).
    public func rotated(byQuarterTurns turns: Int) -> FurnitureFront {
        let order: [FurnitureFront] = [.positiveZ, .positiveX, .negativeZ, .negativeX]
        let index = ((quarterTurnsFromPositiveZ + turns) % 4 + 4) % 4
        return order[index]
    }

    public var displayName: String {
        switch self {
        case .positiveZ: "Front (+Z)"
        case .positiveX: "Right (+X)"
        case .negativeZ: "Back (−Z)"
        case .negativeX: "Left (−X)"
        }
    }
}

/// An sRGB colour with components in `0...1`, for the box that stands in for an item
/// without a 3D model (2D plan fill and 3D box).
public struct FurnitureColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    /// Components outside `0...1` (or not finite) are clamped.
    public init(red: Double, green: Double, blue: Double) {
        self.red = Self.clamped(red)
        self.green = Self.clamped(green)
        self.blue = Self.clamped(blue)
    }

    /// Parses `#RRGGBB` or `RRGGBB`; `nil` for anything else.
    public init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        let redByte = Double((value >> 16) & 0xFF)
        let greenByte = Double((value >> 8) & 0xFF)
        let blueByte = Double(value & 0xFF)
        self.init(red: redByte / 255, green: greenByte / 255, blue: blueByte / 255)
    }

    /// `#RRGGBB`, upper case.
    public var hexString: String {
        let redByte = Int((red * 255).rounded())
        let greenByte = Int((green * 255).rounded())
        let blueByte = Int((blue * 255).rounded())
        return String(format: "#%02lX%02lX%02lX", redByte, greenByte, blueByte)
    }

    /// A neutral warm grey, used when nothing better is known.
    public static let neutral = FurnitureColor(red: 0.72, green: 0.69, blue: 0.64)

    private static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return Swift.min(Swift.max(value, 0), 1)
    }
}

/// A price with its currency. The amount is a `Decimal`, so sums are exact.
///
/// JSON: `{"amount": "199.99", "currency": "EUR"}`. The amount is written as a string
/// (exact); a JSON number is accepted when reading and rounded to four fraction digits.
public struct FurniturePrice: Codable, Hashable, Sendable {
    /// Fraction digits kept when a price comes from a floating-point number.
    public static let maximumFractionDigits = 4

    /// Never negative, never NaN.
    public let amount: Decimal
    /// ISO 4217 code in upper case, e.g. `EUR`.
    public let currencyCode: String

    /// `nil` for a negative or NaN amount, or a currency that is not three ASCII letters.
    public init?(amount: Decimal, currencyCode: String) {
        guard !amount.isNaN, amount >= 0, let currency = Self.normalizedCurrencyCode(currencyCode) else {
            return nil
        }
        self.amount = amount
        self.currencyCode = currency
    }

    /// From a floating-point amount (e.g. a JSON number from the Claude tool call),
    /// rounded to `maximumFractionDigits`. `nil` for a non-finite or negative amount.
    /// (A separate label keeps `FurniturePrice(amount: 100, …)` unambiguous.)
    public init?(approximateAmount: Double, currencyCode: String) {
        guard approximateAmount.isFinite, approximateAmount >= 0 else { return nil }
        self.init(amount: Self.rounded(Decimal(approximateAmount)), currencyCode: currencyCode)
    }

    /// Trimmed, upper-cased three-letter code; `nil` when `raw` is not one.
    public static func normalizedCurrencyCode(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let letters = code.unicodeScalars.allSatisfy { $0.value >= 65 && $0.value <= 90 }
        guard code.count == 3, letters else { return nil }
        return code
    }

    /// `value` rounded half-up to `maximumFractionDigits`.
    public static func rounded(_ value: Decimal) -> Decimal {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, maximumFractionDigits, .plain)
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case amount
        case currency
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let currency = try container.decode(String.self, forKey: .currency)
        let amount: Decimal
        if let text = try? container.decode(String.self, forKey: .amount) {
            guard let parsed = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .amount, in: container, debugDescription: "The price amount is not a number."
                )
            }
            amount = parsed
        } else {
            let number = try container.decode(Double.self, forKey: .amount)
            guard number.isFinite else {
                throw DecodingError.dataCorruptedError(
                    forKey: .amount, in: container, debugDescription: "The price amount is not finite."
                )
            }
            amount = Self.rounded(Decimal(number))
        }
        guard let price = FurniturePrice(amount: amount, currencyCode: currency) else {
            throw DecodingError.dataCorruptedError(
                forKey: .amount, in: container, debugDescription: "The price is negative or its currency is invalid."
            )
        }
        self = price
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("\(amount)", forKey: .amount)
        try container.encode(currencyCode, forKey: .currency)
    }
}

/// Outer size of an item's box in centimetres.
public struct FurnitureSize: Codable, Hashable, Sendable {
    /// Along the item's local X axis.
    public var widthCm: Double
    /// Along the item's local Z axis.
    public var depthCm: Double
    /// Along Y (up).
    public var heightCm: Double

    public init(widthCm: Double, depthCm: Double, heightCm: Double) {
        self.widthCm = widthCm
        self.depthCm = depthCm
        self.heightCm = heightCm
    }

    /// From a size in metres (the unit of meshes and floor plans).
    public init(widthMeters: Double, depthMeters: Double, heightMeters: Double) {
        self.init(
            widthCm: widthMeters * FurnitureItem.centimetresPerMetre,
            depthCm: depthMeters * FurnitureItem.centimetresPerMetre,
            heightCm: heightMeters * FurnitureItem.centimetresPerMetre
        )
    }

    /// `true` when every side is finite and within `FurnitureItem.sizeRangeCm`.
    public var isValid: Bool {
        [widthCm, depthCm, heightCm].allSatisfy { $0.isFinite && FurnitureItem.sizeRangeCm.contains($0) }
    }
}

/// One entry of the furniture catalog: generic boxes, IKEA products, scanned objects and
/// furniture found by RoomPlan all share this shape.
///
/// Conventions:
/// - **Dimensions** are centimetres; `widthCm` runs along the item's local X axis,
///   `depthCm` along local Z and `heightCm` along Y (up). Plans and meshes use metres:
///   use `widthMeters` / `depthMeters` / `heightMeters` there.
/// - **Rendering rule:** when `modelPath` is set, the 3D view shows that model scaled to
///   the stored dimensions; otherwise a box in `color`. Layout maths, the validator and
///   the AI assistant only ever use the dimensions and the footprint, never the mesh.
/// - **Files:** `modelPath` and `thumbnailPath` are relative to the catalog folder
///   (`Documents/Catalog/`), e.g. `<id>/model.usdz`; resolve them with
///   `CatalogLayout.resolve(relativePath:inCatalog:)`. A stored model is normalised:
///   metres, +Y up, standing on `y == 0`, footprint centred on the origin, exactly the
///   item's dimensions, with its front on the item's `front` side.
/// - **Curated data:** `isVerified` is `false` for the bundled IKEA starter set
///   (approximate nominal sizes) until the user confirms the values.
public struct FurnitureItem: Codable, Identifiable, Hashable, Sendable {
    public static let centimetresPerMetre: Double = 100
    /// Allowed range for every dimension, in centimetres.
    public static let sizeRangeCm: ClosedRange<Double> = 1...1_000
    public static let maxNameLength = 100
    public static let maxBrandLength = 60
    public static let maxArticleNumberLength = 32

    public var id: UUID
    public var name: String
    public var category: FurnitureCategory
    public var widthCm: Double
    public var depthCm: Double
    public var heightCm: Double
    public var front: FurnitureFront
    public var color: FurnitureColor
    public var source: FurnitureSource
    /// Normalised USDZ, relative to the catalog folder; `nil` shows a coloured box.
    public var modelPath: String?
    /// JPEG preview, relative to the catalog folder.
    public var thumbnailPath: String?
    public var brand: String?
    /// e.g. `123.456.78` for IKEA (see `IKEAArticleNumber`).
    public var articleNumber: String?
    public var productURL: URL?
    public var price: FurniturePrice?
    public var isVerified: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        category: FurnitureCategory,
        widthCm: Double,
        depthCm: Double,
        heightCm: Double,
        front: FurnitureFront = .positiveZ,
        color: FurnitureColor = .neutral,
        source: FurnitureSource,
        modelPath: String? = nil,
        thumbnailPath: String? = nil,
        brand: String? = nil,
        articleNumber: String? = nil,
        productURL: URL? = nil,
        price: FurniturePrice? = nil,
        isVerified: Bool = false
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.widthCm = widthCm
        self.depthCm = depthCm
        self.heightCm = heightCm
        self.front = front
        self.color = color
        self.source = source
        self.modelPath = modelPath
        self.thumbnailPath = thumbnailPath
        self.brand = brand
        self.articleNumber = articleNumber
        self.productURL = productURL
        self.price = price
        self.isVerified = isVerified
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, category, widthCm, depthCm, heightCm, front, color, source
        case modelPath, thumbnailPath, brand, articleNumber, productURL, price, isVerified
    }

    /// `front`, `color` and `isVerified` may be left out of hand-written JSON (the bundled
    /// IKEA starter set); every other non-optional field is required.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        category = try container.decode(FurnitureCategory.self, forKey: .category)
        widthCm = try container.decode(Double.self, forKey: .widthCm)
        depthCm = try container.decode(Double.self, forKey: .depthCm)
        heightCm = try container.decode(Double.self, forKey: .heightCm)
        front = try container.decodeIfPresent(FurnitureFront.self, forKey: .front) ?? .positiveZ
        color = try container.decodeIfPresent(FurnitureColor.self, forKey: .color) ?? .neutral
        source = try container.decode(FurnitureSource.self, forKey: .source)
        modelPath = try container.decodeIfPresent(String.self, forKey: .modelPath)
        thumbnailPath = try container.decodeIfPresent(String.self, forKey: .thumbnailPath)
        brand = try container.decodeIfPresent(String.self, forKey: .brand)
        articleNumber = try container.decodeIfPresent(String.self, forKey: .articleNumber)
        productURL = try container.decodeIfPresent(URL.self, forKey: .productURL)
        price = try container.decodeIfPresent(FurniturePrice.self, forKey: .price)
        isVerified = try container.decodeIfPresent(Bool.self, forKey: .isVerified) ?? false
    }
}

// MARK: - Derived values

extension FurnitureItem {
    public var widthMeters: Double { widthCm / Self.centimetresPerMetre }
    public var depthMeters: Double { depthCm / Self.centimetresPerMetre }
    public var heightMeters: Double { heightCm / Self.centimetresPerMetre }

    public var size: FurnitureSize {
        get { FurnitureSize(widthCm: widthCm, depthCm: depthCm, heightCm: heightCm) }
        set {
            widthCm = newValue.widthCm
            depthCm = newValue.depthCm
            heightCm = newValue.heightCm
        }
    }

    public var hasModel: Bool { modelPath != nil }

    /// A UUID that is the same on every launch and device, for built-in items (the
    /// generic starter set and the bundled IKEA set), so layouts can keep referring to
    /// them. `namespace` separates the sets, `index` numbers the items within one.
    ///
    /// Textual form: `5CA45BAC-E0<namespace>-4000-8000-00000000<index>`, both in hex.
    public static func stableID(namespace: UInt8, index: UInt16) -> UUID {
        let high = UInt8(truncatingIfNeeded: index >> 8)
        let low = UInt8(truncatingIfNeeded: index)
        return UUID(uuid: (
            0x5C, 0xA4, 0x5B, 0xAC, 0xE0, namespace, 0x40, 0x00,
            0x80, 0x00, 0x00, 0x00, 0x00, 0x00, high, low
        ))
    }

    /// `stableID` namespace of the generic starter set.
    public static let genericNamespace: UInt8 = 0x01
    /// `stableID` namespace of the bundled IKEA starter set.
    public static let ikeaStarterNamespace: UInt8 = 0x02
}

// MARK: - Validation

extension FurnitureItem {
    /// A copy with tidied text fields (trimmed, single-line name; blank optional strings
    /// become `nil`) that is safe to store.
    ///
    /// - Throws: `CatalogError.invalidItem` with a user-facing reason for an empty or
    ///   too long name, a dimension outside `sizeRangeCm`, a product link that is not
    ///   `http(s)`, or text fields that are too long.
    public func validated() throws -> FurnitureItem {
        var item = self
        let singleLine = name
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { throw CatalogError.invalidItem("The name must not be empty.") }
        guard singleLine.count <= Self.maxNameLength else {
            throw CatalogError.invalidItem("The name must be at most \(Self.maxNameLength) characters.")
        }
        item.name = singleLine

        guard size.isValid else {
            let lower = Int(Self.sizeRangeCm.lowerBound)
            let upper = Int(Self.sizeRangeCm.upperBound)
            throw CatalogError.invalidItem("Width, depth and height must be between \(lower) and \(upper) cm.")
        }

        item.brand = Self.tidied(brand)
        item.articleNumber = Self.tidied(articleNumber)
        if let brand = item.brand, brand.count > Self.maxBrandLength {
            throw CatalogError.invalidItem("The brand must be at most \(Self.maxBrandLength) characters.")
        }
        if let number = item.articleNumber, number.count > Self.maxArticleNumberLength {
            throw CatalogError.invalidItem(
                "The article number must be at most \(Self.maxArticleNumberLength) characters."
            )
        }
        if let url = productURL {
            let scheme = url.scheme?.lowercased()
            guard scheme == "https" || scheme == "http", url.host() != nil else {
                throw CatalogError.invalidItem("The product link must be a web address (https).")
            }
        }
        return item
    }

    private static func tidied(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
