import Foundation

/// Any JSON value. The Claude client keeps content blocks it does not model (thinking,
/// server tool calls and results, fallback markers, cited text) as raw JSON, so they can
/// be sent back unchanged, and builds tool schemas with it.
///
/// Numbers are `Double`: the API's content never relies on integers beyond 2^53
/// (ids and signatures are strings).
public enum ClaudeJSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ClaudeJSONValue])
    case object([String: ClaudeJSONValue])

    // MARK: Access

    /// The member `key` of an object; `nil` for a missing key or a non-object.
    public subscript(key: String) -> ClaudeJSONValue? {
        guard case .object(let fields) = self else { return nil }
        return fields[key]
    }

    /// Element `index` of an array; `nil` when out of range or not an array.
    public subscript(index: Int) -> ClaudeJSONValue? {
        guard case .array(let elements) = self, elements.indices.contains(index) else { return nil }
        return elements[index]
    }

    public var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    public var numberValue: Double? {
        guard case .number(let value) = self else { return nil }
        return value
    }

    public var boolValue: Bool? {
        guard case .bool(let value) = self else { return nil }
        return value
    }

    public var arrayValue: [ClaudeJSONValue]? {
        guard case .array(let value) = self else { return nil }
        return value
    }

    public var objectValue: [String: ClaudeJSONValue]? {
        guard case .object(let value) = self else { return nil }
        return value
    }

    // MARK: Conversion

    /// Parses JSON data. - Throws: `DecodingError` when `data` is not JSON.
    public static func parse(_ data: Data) throws -> ClaudeJSONValue {
        try JSONDecoder().decode(ClaudeJSONValue.self, from: data)
    }

    /// The JSON form of any `Encodable` value.
    public init(encoding value: some Encodable) throws {
        let data = try Self.makeEncoder().encode(value)
        self = try Self.parse(data)
    }

    /// Decodes this value into `type` with `JSONDecoder` (never by matching strings).
    public func decoded<T: Decodable>(as type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: jsonData())
    }

    /// Compact JSON with sorted keys and unescaped slashes, so equal values give equal
    /// bytes (stable request prefixes for prompt caching).
    public func jsonData() throws -> Data {
        try Self.makeEncoder().encode(self)
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

extension ClaudeJSONValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([ClaudeJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: ClaudeJSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

extension ClaudeJSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(arrayLiteral elements: ClaudeJSONValue...) { self = .array(elements) }

    public init(dictionaryLiteral elements: (String, ClaudeJSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}
