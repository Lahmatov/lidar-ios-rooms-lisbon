import Foundation

// Request and response types of the Messages API, limited to what ScanSpace sends.
// The request type deliberately has no `temperature`, `top_p`, `top_k`, `thinking` or
// `tool_choice` fields: API version 2026-10-21 and the current models reject them (see
// docs/claude-api-notes.md). `tool_choice` is always `{"type": "auto"}`.

public enum ClaudeRole: String, Codable, Sendable {
    case user
    case assistant
}

/// A client tool call (`tool_use` block).
public struct ClaudeToolUse: Equatable, Sendable {
    public var id: String
    public var name: String
    /// Untrusted model output: decode it with `JSONDecoder`, then validate.
    public var input: ClaudeJSONValue

    public init(id: String, name: String, input: ClaudeJSONValue) {
        self.id = id
        self.name = name
        self.input = input
    }
}

/// A server tool (web search / web fetch) that returned an error object.
public struct ClaudeServerToolError: Equatable, Sendable {
    /// e.g. `web_fetch`.
    public var tool: String
    /// The `error_code`, e.g. `url_not_accessible`.
    public var code: String

    public init(tool: String, code: String) {
        self.tool = tool
        self.code = code
    }
}

/// One content block, parsed by its `type` (never by position).
///
/// Blocks the app does not model, and modelled ones with extra fields (cited text),
/// stay `.other` with their raw JSON, so the assistant content can be sent back exactly
/// as received (thinking blocks, `server_tool_use`, `web_*_tool_result`, `fallback`).
public enum ClaudeContentBlock: Equatable, Sendable {
    case text(String)
    case toolUse(ClaudeToolUse)
    /// The client's answer to a `tool_use` (Phase 5 fix loop).
    case toolResult(toolUseID: String, content: String, isError: Bool)
    case other(ClaudeJSONValue)

    /// The block's `type` field.
    public var type: String {
        switch self {
        case .text: "text"
        case .toolUse: "tool_use"
        case .toolResult: "tool_result"
        case .other(let raw): raw["type"]?.stringValue ?? ""
        }
    }

    /// The text of a `text` block, also when it is kept raw (with citations).
    public var textValue: String? {
        switch self {
        case .text(let text): text
        case .other(let raw) where raw["type"]?.stringValue == "text": raw["text"]?.stringValue
        case .toolUse, .toolResult, .other: nil
        }
    }

    /// The tool call of a `tool_use` block, also when it is kept raw (extra fields).
    public var toolCall: ClaudeToolUse? {
        switch self {
        case .toolUse(let toolUse):
            return toolUse
        case .other(let raw):
            guard raw["type"]?.stringValue == "tool_use", let id = raw["id"]?.stringValue,
                  let name = raw["name"]?.stringValue, let input = raw["input"] else { return nil }
            return ClaudeToolUse(id: id, name: name, input: input)
        case .text, .toolResult:
            return nil
        }
    }

    /// Server tool errors arrive with HTTP 200: a `*_tool_result` block whose `content`
    /// is an object with `error_code` instead of a result list or document. The JSON
    /// type is checked before anything is read.
    public var serverToolError: ClaudeServerToolError? {
        guard case .other(let raw) = self, let type = raw["type"]?.stringValue,
              type.hasSuffix(Self.serverToolResultSuffix),
              case .object(let content)? = raw["content"],
              let code = content["error_code"]?.stringValue else { return nil }
        return ClaudeServerToolError(tool: String(type.dropLast(Self.serverToolResultSuffix.count)), code: code)
    }

    /// The server tool (e.g. `web_fetch`) whose successful result this block is.
    var succeededServerTool: String? {
        guard case .other(let raw) = self, serverToolError == nil, let type = raw["type"]?.stringValue,
              type.hasSuffix(Self.serverToolResultSuffix) else { return nil }
        return String(type.dropLast(Self.serverToolResultSuffix.count))
    }

    private static let serverToolResultSuffix = "_tool_result"

    /// The API's JSON for this block.
    public var jsonValue: ClaudeJSONValue {
        switch self {
        case .text(let text):
            ["type": "text", "text": .string(text)]
        case .toolUse(let toolUse):
            ["type": "tool_use", "id": .string(toolUse.id), "name": .string(toolUse.name), "input": toolUse.input]
        case .toolResult(let toolUseID, let content, let isError):
            ["type": "tool_result", "tool_use_id": .string(toolUseID), "content": .string(content), "is_error": .bool(isError)]
        case .other(let raw):
            raw
        }
    }

    /// Classifies raw JSON. Never fails: anything unexpected is kept as `.other`.
    public init(json raw: ClaudeJSONValue) {
        guard let fields = raw.objectValue, let type = fields["type"]?.stringValue else {
            self = .other(raw)
            return
        }
        let keys = Set(fields.keys)
        switch type {
        case "text" where keys.isSubset(of: ["type", "text"]):
            if let text = fields["text"]?.stringValue {
                self = .text(text)
            } else {
                self = .other(raw)
            }
        case "tool_use" where keys.isSubset(of: ["type", "id", "name", "input"]):
            if let id = fields["id"]?.stringValue, let name = fields["name"]?.stringValue, let input = fields["input"] {
                self = .toolUse(ClaudeToolUse(id: id, name: name, input: input))
            } else {
                self = .other(raw)
            }
        default:
            self = .other(raw)
        }
    }
}

extension ClaudeContentBlock: Codable {
    public init(from decoder: any Decoder) throws {
        self.init(json: try ClaudeJSONValue(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        try jsonValue.encode(to: encoder)
    }
}

/// One turn of the conversation. History is append-only: assistant content goes back
/// exactly as received.
public struct ClaudeMessage: Codable, Equatable, Sendable {
    public var role: ClaudeRole
    public var content: [ClaudeContentBlock]

    public init(role: ClaudeRole, content: [ClaudeContentBlock]) {
        self.role = role
        self.content = content
    }

    public static func user(_ text: String) -> ClaudeMessage {
        ClaudeMessage(role: .user, content: [.text(text)])
    }

    public static func assistant(_ content: [ClaudeContentBlock]) -> ClaudeMessage {
        ClaudeMessage(role: .assistant, content: content)
    }
}

// MARK: Tools

/// A tool the app implements. Use `strict: true` with `additionalProperties: false` and
/// every property required (nullable where unknown): the current models reject forced
/// `tool_choice`, so strictness is what guarantees a schema-valid input. The guarantee holds
/// only when the turn ends with `tool_use` (see `ClaudeTurn.toolCalls`).
public struct ClaudeClientTool: Equatable, Sendable {
    public var name: String
    public var description: String
    public var inputSchema: ClaudeJSONValue
    public var strict: Bool

    public init(name: String, description: String, inputSchema: ClaudeJSONValue, strict: Bool = true) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.strict = strict
    }
}

/// Server-side web fetch. It only opens URLs that already appear in the conversation.
/// The `_20260209` version filters dynamically, so no separate `code_execution` tool is
/// added. Citations stay off: they are incompatible with strict tools.
// NOTE: assumed from the claude-api skill: the `_20260209` web tools need no beta header,
// and `allowed_domains: ["ikea.com"]` also covers `www.ikea.com`. Check the first real
// import on a device (a 400 naming the tool, or a `url_not_allowed` error code, means not).
public struct ClaudeWebFetchTool: Equatable, Sendable {
    public static let type = "web_fetch_20260209"
    public static let name = "web_fetch"

    public var maxUses: Int?
    /// Domains without scheme; subdomains are included.
    public var allowedDomains: [String]

    public init(maxUses: Int? = nil, allowedDomains: [String] = []) {
        self.maxUses = maxUses
        self.allowedDomains = allowedDomains
    }
}

/// Server-side web search (`_20260209`, dynamic filtering).
public struct ClaudeWebSearchTool: Equatable, Sendable {
    public static let type = "web_search_20260209"
    public static let name = "web_search"

    public var maxUses: Int?
    public var allowedDomains: [String]

    public init(maxUses: Int? = nil, allowedDomains: [String] = []) {
        self.maxUses = maxUses
        self.allowedDomains = allowedDomains
    }
}

public enum ClaudeTool: Equatable, Sendable {
    case client(ClaudeClientTool)
    case webFetch(ClaudeWebFetchTool)
    case webSearch(ClaudeWebSearchTool)

    public var name: String {
        switch self {
        case .client(let tool): tool.name
        case .webFetch: ClaudeWebFetchTool.name
        case .webSearch: ClaudeWebSearchTool.name
        }
    }

    public var jsonValue: ClaudeJSONValue {
        switch self {
        case .client(let tool):
            return [
                "name": .string(tool.name),
                "description": .string(tool.description),
                "input_schema": tool.inputSchema,
                "strict": .bool(tool.strict),
            ]
        case .webFetch(let tool):
            return Self.serverTool(
                type: ClaudeWebFetchTool.type, name: ClaudeWebFetchTool.name,
                maxUses: tool.maxUses, allowedDomains: tool.allowedDomains
            )
        case .webSearch(let tool):
            return Self.serverTool(
                type: ClaudeWebSearchTool.type, name: ClaudeWebSearchTool.name,
                maxUses: tool.maxUses, allowedDomains: tool.allowedDomains
            )
        }
    }

    private static func serverTool(type: String, name: String, maxUses: Int?, allowedDomains: [String]) -> ClaudeJSONValue {
        var fields: [String: ClaudeJSONValue] = ["type": .string(type), "name": .string(name)]
        if let maxUses {
            fields["max_uses"] = .number(Double(maxUses))
        }
        if !allowedDomains.isEmpty {
            fields["allowed_domains"] = .array(allowedDomains.map(ClaudeJSONValue.string))
        }
        return .object(fields)
    }
}

/// `output_config.effort`. The server's default differs between models (`medium` on the 5.6
/// models, `high` on Claude Sonnet 5.5), so every request names its level.
public enum ClaudeEffort: String, Codable, Sendable {
    case low
    case medium
    case high
    case xhigh
    case max
}

// MARK: Request

/// What a feature asks for. The client adds the model (from Settings, unless `model` pins
/// one), `tool_choice` and, for allow-listed models, the server-side fallback.
///
/// Continue a conversation only with `continued(after:with:)`: it appends, so `system`,
/// `tools` and the earlier messages stay byte-identical. The API answers 400 when a thinking
/// block comes back after an edit to any of them.
public struct ClaudeMessagesRequest: Equatable, Sendable {
    public var system: String?
    public var messages: [ClaudeMessage]
    public var tools: [ClaudeTool]
    public var maxTokens: Int
    public var effort: ClaudeEffort
    /// The model this conversation runs on; `nil` for a first request, which uses the model
    /// in Settings. Kept for later requests, so a change in Settings never switches the
    /// model in the middle of a conversation.
    public var model: String?
    /// The code execution container of earlier responses (the web tools filter their results
    /// in one). Without it a resumed turn starts in an empty container.
    public var containerID: String?

    public init(
        system: String? = nil,
        messages: [ClaudeMessage],
        tools: [ClaudeTool] = [],
        maxTokens: Int = ClaudeAPI.defaultMaxTokens,
        effort: ClaudeEffort,
        model: String? = nil,
        containerID: String? = nil
    ) {
        self.system = system
        self.messages = messages
        self.tools = tools
        self.maxTokens = maxTokens
        self.effort = effort
        self.model = model
        self.containerID = containerID
    }

    /// The next request of the same conversation: the history of `turn` plus `message`, on
    /// the same model and in the same container.
    public func continued(after turn: ClaudeTurn, with message: ClaudeMessage) -> ClaudeMessagesRequest {
        var next = self
        next.messages = turn.messages + [message]
        next.model = turn.model
        next.containerID = turn.containerID
        return next
    }

    /// The JSON body. The only optional extras are `system`, `tools` + `tool_choice:
    /// auto`, `container` and `fallbacks: "default"`.
    public func body(model: String, includeFallbacks: Bool) -> ClaudeJSONValue {
        var fields: [String: ClaudeJSONValue] = [
            "model": .string(model),
            "max_tokens": .number(Double(maxTokens)),
            "messages": .array(messages.map(Self.messageJSON)),
            "output_config": .object(["effort": .string(effort.rawValue)]),
        ]
        if let system {
            fields["system"] = .string(system)
        }
        if !tools.isEmpty {
            fields["tools"] = .array(tools.map(\.jsonValue))
            fields["tool_choice"] = .object(["type": .string("auto")])
        }
        if let containerID {
            fields["container"] = .string(containerID)
        }
        if includeFallbacks {
            fields["fallbacks"] = .string("default")
        }
        return .object(fields)
    }

    private static func messageJSON(_ message: ClaudeMessage) -> ClaudeJSONValue {
        .object([
            "role": .string(message.role.rawValue),
            "content": .array(message.content.map(\.jsonValue)),
        ])
    }
}

// MARK: Response

public enum ClaudeStopReason: Equatable, Sendable {
    case endTurn
    case toolUse
    case maxTokens
    case pauseTurn
    case refusal
    case stopSequence
    /// The output never matched a strict schema (HTTP 200). `content` can be empty or cut
    /// short: discard it and never run its tool calls.
    case schemaEnforcementFailed
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "end_turn": self = .endTurn
        case "tool_use": self = .toolUse
        case "max_tokens": self = .maxTokens
        case "pause_turn": self = .pauseTurn
        case "refusal": self = .refusal
        case "stop_sequence": self = .stopSequence
        case "schema_enforcement_failed": self = .schemaEnforcementFailed
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .endTurn: "end_turn"
        case .toolUse: "tool_use"
        case .maxTokens: "max_tokens"
        case .pauseTurn: "pause_turn"
        case .refusal: "refusal"
        case .stopSequence: "stop_sequence"
        case .schemaEnforcementFailed: "schema_enforcement_failed"
        case .other(let raw): raw
        }
    }
}

/// `stop_details`; informational only (branch on `stop_reason`).
public struct ClaudeStopDetails: Decodable, Equatable, Sendable {
    public var category: String?

    public init(category: String?) {
        self.category = category
    }
}

public struct ClaudeUsage: Decodable, Equatable, Sendable {
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var cacheCreationInputTokens: Int?
    public var cacheReadInputTokens: Int?

    private enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheCreationInputTokens = "cache_creation_input_tokens"
        case cacheReadInputTokens = "cache_read_input_tokens"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = try? container.decodeIfPresent(Int.self, forKey: .inputTokens)
        outputTokens = try? container.decodeIfPresent(Int.self, forKey: .outputTokens)
        cacheCreationInputTokens = try? container.decodeIfPresent(Int.self, forKey: .cacheCreationInputTokens)
        cacheReadInputTokens = try? container.decodeIfPresent(Int.self, forKey: .cacheReadInputTokens)
    }
}

/// The code execution container a response used.
public struct ClaudeContainer: Decodable, Equatable, Sendable {
    public var id: String

    public init(id: String) {
        self.id = id
    }
}

public struct ClaudeMessagesResponse: Decodable, Equatable, Sendable {
    public var id: String?
    public var model: String?
    public var content: [ClaudeContentBlock]
    /// `nil` only for a malformed response; the client rejects it.
    public var stopReason: ClaudeStopReason?
    public var stopDetails: ClaudeStopDetails?
    public var usage: ClaudeUsage?
    /// Set when server tools ran code; later responses may leave it out.
    public var container: ClaudeContainer?

    private enum CodingKeys: String, CodingKey {
        case id, model, content, usage, container
        case stopReason = "stop_reason"
        case stopDetails = "stop_details"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try? container.decodeIfPresent(String.self, forKey: .id)
        model = try? container.decodeIfPresent(String.self, forKey: .model)
        content = try container.decode([ClaudeContentBlock].self, forKey: .content)
        stopReason = (try? container.decodeIfPresent(String.self, forKey: .stopReason)).map(ClaudeStopReason.init(rawValue:))
        stopDetails = try? container.decodeIfPresent(ClaudeStopDetails.self, forKey: .stopDetails)
        usage = try? container.decodeIfPresent(ClaudeUsage.self, forKey: .usage)
        self.container = try? container.decodeIfPresent(ClaudeContainer.self, forKey: .container)
    }
}

// MARK: Results

/// The outcome of `ClaudeClient.createMessage`: the final response (after any
/// `pause_turn` resumes) and the append-only history to continue from.
public struct ClaudeTurn: Equatable, Sendable {
    /// The last response; its `stopReason` is `tool_use`, `end_turn` or `stop_sequence`.
    public let response: ClaudeMessagesResponse
    /// The request messages plus every assistant content of this turn, unchanged.
    public let messages: [ClaudeMessage]
    /// All assistant blocks of this turn in order, paused parts included.
    public let content: [ClaudeContentBlock]
    /// The model the turn was requested from.
    public let model: String
    /// The last container id seen in the conversation.
    public let containerID: String?

    public init(
        response: ClaudeMessagesResponse,
        messages: [ClaudeMessage],
        content: [ClaudeContentBlock],
        model: String,
        containerID: String? = nil
    ) {
        self.response = response
        self.messages = messages
        self.content = content
        self.model = model
        self.containerID = containerID
    }

    /// The client tool calls to act on, in order. Empty unless the turn ended with
    /// `tool_use`: at any other stop a call's input can be cut short, so this is the only
    /// way the app reads tool calls.
    public var toolCalls: [ClaudeToolUse] {
        guard response.stopReason == .toolUse else { return [] }
        return content.compactMap(\.toolCall)
    }

    /// The user message that asks again for a tool call the turn did not make. Calls of
    /// other tools are answered in it, because a `tool_use` without a `tool_result` is a 400.
    /// `nil` when the content holds a call that must not be used: that history cannot be
    /// continued.
    public func reminder(_ text: String) -> ClaudeMessage? {
        let calls = toolCalls
        guard !calls.isEmpty else {
            let hasUnusableCall = content.contains { $0.toolCall != nil }
            return hasUnusableCall ? nil : .user(text)
        }
        return ClaudeMessage(
            role: .user,
            content: calls.map { .toolResult(toolUseID: $0.id, content: text, isError: true) }
        )
    }

    /// The text blocks joined (Phase 5 critique answers).
    public var text: String {
        content.compactMap(\.textValue).joined(separator: "\n")
    }

    public var serverToolErrors: [ClaudeServerToolError] {
        content.compactMap(\.serverToolError)
    }

    /// The last server tool error of a tool that never succeeded in this turn; `nil` when
    /// the model got its result from another call of the same tool.
    public var unrecoveredServerToolError: ClaudeServerToolError? {
        let succeeded = Set(content.compactMap(\.succeededServerTool))
        return serverToolErrors.last { !succeeded.contains($0.tool) }
    }
}

/// The decoded input of a required client tool call.
public struct ClaudeToolCall<Input: Sendable>: Sendable {
    public let input: Input
    /// For the `tool_result` of a follow-up turn.
    public let toolUseID: String
    public let turn: ClaudeTurn
    /// Server tool errors seen before the call (all attempts), e.g. a failed first fetch.
    public let serverToolErrors: [ClaudeServerToolError]
}
