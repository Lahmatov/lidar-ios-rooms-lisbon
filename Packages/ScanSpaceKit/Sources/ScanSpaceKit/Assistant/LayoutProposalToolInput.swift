import Foundation

/// The raw input of the model's `propose_layout` tool call, read as leniently as
/// possible: every field is optional and nothing here throws or validates.
///
/// The strict tool schema makes a well-formed input the normal case, but the input is
/// still untrusted (a refusal fallback model, a schema the API accepted differently, a
/// truncated answer). `LayoutProposalParser` turns this into a `LayoutProposal` plus
/// boundary violations; no other code may use these values.
public struct LayoutProposalToolInput: Decodable, Equatable, Sendable {
    public struct Placement: Equatable, Sendable {
        /// `false` when the array element was not a JSON object (all fields are `nil` then).
        public var isObject: Bool
        public var itemId: String?
        public var roomId: String?
        /// Plan x in metres.
        public var x: Double?
        /// Plan z in metres (the tool calls it `y`: down on the drawn plan).
        public var y: Double?
        public var rotationDegrees: Double?
        public var reason: String?

        public init(
            isObject: Bool = true,
            itemId: String? = nil,
            roomId: String? = nil,
            x: Double? = nil,
            y: Double? = nil,
            rotationDegrees: Double? = nil,
            reason: String? = nil
        ) {
            self.isObject = isObject
            self.itemId = itemId
            self.roomId = roomId
            self.x = x
            self.y = y
            self.rotationDegrees = rotationDegrees
            self.reason = reason
        }

        init(json raw: ClaudeJSONValue) {
            guard raw.objectValue != nil else {
                self.init(isObject: false)
                return
            }
            self.init(
                isObject: true,
                itemId: raw["itemId"]?.stringValue,
                roomId: raw["roomId"]?.stringValue,
                x: LayoutProposalToolInput.number(raw["x"]),
                y: LayoutProposalToolInput.number(raw["y"]),
                rotationDegrees: LayoutProposalToolInput.number(raw["rotationDegrees"]),
                reason: raw["reason"]?.stringValue
            )
        }
    }

    /// `nil` when the input is not an object or has no `placements` array.
    public var placements: [Placement]?
    public var summary: String?

    public init(placements: [Placement]?, summary: String?) {
        self.placements = placements
        self.summary = summary
    }

    /// Reads a tool call's `input`. Never fails.
    public init(json raw: ClaudeJSONValue) {
        var parsed: [Placement]?
        if let elements = raw["placements"]?.arrayValue {
            parsed = elements.map { element in Placement(json: element) }
        }
        self.init(placements: parsed, summary: raw["summary"]?.stringValue)
    }

    /// For `ClaudeClient.requireToolInput`; decodes through `ClaudeJSONValue`, so it
    /// only throws when the data is not JSON at all.
    public init(from decoder: any Decoder) throws {
        self.init(json: try ClaudeJSONValue(from: decoder))
    }

    /// A JSON number, or a string holding one (some fallbacks quote numbers). The value
    /// may still be non-finite or absurd: the parser checks that.
    static func number(_ value: ClaudeJSONValue?) -> Double? {
        guard let value else { return nil }
        if let number = value.numberValue { return number }
        if let text = value.stringValue {
            return Double(text.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}
