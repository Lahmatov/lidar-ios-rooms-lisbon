import Foundation

/// The client tool through which Claude returns a furniture layout.
///
/// The schema is strict: `additionalProperties: false` and every property required on
/// every object (the current models reject a forced `tool_choice`, so strictness plus the
/// system prompt is what keeps the shape). Strict mode does not support numeric or
/// length bounds, so none are declared: `LayoutProposalParser` enforces every limit.
public enum LayoutProposalTool {
    public static let name = "propose_layout"

    public static let description = """
        Proposes the complete furniture layout for the floor plan. Call it exactly once per answer. \
        `placements` is the COMPLETE layout after your change, not a list of differences: include \
        every piece that should stay, move or be added, and leave out what should be removed. \
        Coordinates are in metres in the plan frame: x grows to the right and y grows downwards, \
        as the plan is drawn; (x, y) is the centre of the item's footprint. `rotationDegrees` turns \
        the item counter-clockwise as drawn on the plan (0 keeps the item as in the catalog, whose \
        `front` tells where the front faces at rotation 0). `itemId` and `roomId` are the short \
        references from the context (for example "i7" and "r2"), never invented names. Give one short \
        reason per placement. Write `summary` and the reasons in the language of the user's request.
        """

    static let placementPropertyNames = ["itemId", "x", "y", "rotationDegrees", "roomId", "reason"]
    static let rootPropertyNames = ["placements", "summary"]

    public static var inputSchema: ClaudeJSONValue {
        let placement: ClaudeJSONValue = .object([
            "type": "object",
            "additionalProperties": false,
            "required": .array(placementPropertyNames.map(ClaudeJSONValue.string)),
            "properties": .object([
                "itemId": field("string", "Catalog item reference such as \"i7\"."),
                "x": field("number", "Centre of the item along x in metres (to the right)."),
                "y": field("number", "Centre of the item along y in metres (downwards on the plan)."),
                "rotationDegrees": field("number", "Counter-clockwise rotation in degrees as drawn; 0 to 359."),
                "roomId": field("string", "Room reference such as \"r1\" that should contain the item."),
                "reason": field("string", "One short sentence saying why the item stands here."),
            ]),
        ])
        return .object([
            "type": "object",
            "additionalProperties": false,
            "required": .array(rootPropertyNames.map(ClaudeJSONValue.string)),
            "properties": .object([
                "placements": .object([
                    "type": "array",
                    "items": placement,
                    "description": "The complete layout after the change.",
                ]),
                "summary": field("string", "Two or three sentences describing the layout, in the user's language."),
            ]),
        ])
    }

    public static var tool: ClaudeTool {
        .client(ClaudeClientTool(name: name, description: description, inputSchema: inputSchema, strict: true))
    }

    private static func field(_ type: String, _ description: String) -> ClaudeJSONValue {
        .object(["type": .string(type), "description": .string(description)])
    }
}
