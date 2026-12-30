import Foundation

// Recorded-shape Messages API responses (see docs/claude-api-notes.md, "Tests (no network)").
// They are Swift raw-string literals, so the test target needs no resources. Shapes follow
// the API as of 2026-12: content blocks are parsed by `type`, never by index.

enum ClaudeFixtures {
    /// A key-like string that must never appear in any log line, URL or body.
    static let apiKey = "sk-ant-api03-ClaudeFixtureKey-DO-NOT-LOG-0123456789abcdef"

    static let productPage = "https://www.ikea.com/pt/en/p/kivik-3-seat-sofa-tibbleby-beige-grey-s69440591/"

    /// The tool input of a complete, well-formed product.
    static let kivikInput = #"""
    {
      "name": "KIVIK 3-seat sofa, Tibbleby beige/grey",
      "articleNumber": "694.405.91",
      "category": "sofa",
      "widthCm": 228,
      "depthCm": 95,
      "heightCm": 83,
      "price": 649,
      "currency": "EUR",
      "productURL": "https://www.ikea.com/pt/en/p/kivik-3-seat-sofa-tibbleby-beige-grey-s69440591/"
    }
    """#

    // MARK: Successful turns

    /// web_fetch, then the client tool call (`stop_reason: tool_use`).
    static let toolUseSuccess = toolUse(input: kivikInput)

    /// A client `tool_use` turn with any input, after a successful page fetch.
    static func toolUse(input: String, toolName: String = "record_ikea_product") -> String {
        #"""
        {
          "id": "msg_01ToolUse",
          "type": "message",
          "role": "assistant",
          "model": "claude-sonnet-5-5",
          "content": [
            {
              "type": "server_tool_use",
              "id": "srvtoolu_01Fetch",
              "name": "web_fetch",
              "input": {"url": "https://www.ikea.com/pt/en/p/kivik-3-seat-sofa-tibbleby-beige-grey-s69440591/"}
            },
            {
              "type": "web_fetch_tool_result",
              "tool_use_id": "srvtoolu_01Fetch",
              "content": {
                "type": "web_fetch_result",
                "url": "https://www.ikea.com/pt/en/p/kivik-3-seat-sofa-tibbleby-beige-grey-s69440591/",
                "content": {
                  "type": "document",
                  "source": {"type": "text", "media_type": "text/plain", "data": "KIVIK 3-seat sofa. Width: 228 cm. Depth: 95 cm. Height: 83 cm. 649 €"},
                  "title": "KIVIK 3-seat sofa"
                },
                "retrieved_at": "2026-11-30T10:15:00Z"
              }
            },
            {
              "type": "tool_use",
              "id": "toolu_01Record",
              "name": "\#(toolName)",
              "input": \#(input)
            }
          ],
          "stop_reason": "tool_use",
          "stop_sequence": null,
          "stop_details": null,
          "usage": {
            "input_tokens": 5120,
            "output_tokens": 214,
            "cache_creation_input_tokens": 0,
            "cache_read_input_tokens": 0,
            "server_tool_use": {"web_fetch_requests": 1}
          }
        }
        """#
    }

    /// A `thinking` block comes first: content must be searched by type.
    static let thinkingThenToolUse = #"""
    {
      "id": "msg_02Thinking",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [
        {"type": "thinking", "thinking": "", "signature": "EqQBCkYIBxgCKkBthinking-signature=="},
        {
          "type": "tool_use",
          "id": "toolu_02Record",
          "name": "record_ikea_product",
          "input": {
            "name": "BILLY Bookcase, white",
            "articleNumber": "00263850",
            "category": "bookshelf",
            "widthCm": 80,
            "depthCm": 28,
            "heightCm": 202,
            "price": 59.99,
            "currency": "eur",
            "productURL": null
          }
        }
      ],
      "stop_reason": "tool_use",
      "stop_sequence": null,
      "usage": {"input_tokens": 900, "output_tokens": 120}
    }
    """#

    /// `end_turn` with text only: the required tool was not called.
    static let endTurnWithoutTool = #"""
    {
      "id": "msg_03EndTurn",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [
        {"type": "thinking", "thinking": "", "signature": "EqQBCkYIBxgCKkBend-turn=="},
        {"type": "text", "text": "The sofa is 228 cm wide."}
      ],
      "stop_reason": "end_turn",
      "stop_sequence": null,
      "usage": {"input_tokens": 800, "output_tokens": 40}
    }
    """#

    /// The server tool loop paused after a web search; must be resent unchanged.
    static let pauseTurn = #"""
    {
      "id": "msg_04Pause",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [
        {"type": "thinking", "thinking": "", "signature": "EqQBCkYIBxgCKkBpause=="},
        {
          "type": "server_tool_use",
          "id": "srvtoolu_04Search",
          "name": "web_search",
          "input": {"query": "IKEA 694.405.91"}
        }
      ],
      "stop_reason": "pause_turn",
      "stop_sequence": null,
      "usage": {"input_tokens": 700, "output_tokens": 30}
    }
    """#

    /// `stop_reason: refusal` before any output (empty content).
    static let refusal = #"""
    {
      "id": "msg_05Refusal",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [],
      "stop_reason": "refusal",
      "stop_sequence": null,
      "stop_details": {"type": "refusal", "category": "cyber", "explanation": null},
      "usage": {"input_tokens": 400, "output_tokens": 0}
    }
    """#

    /// `stop_reason: max_tokens` cut a tool call off: the partial input must not be parsed.
    static let maxTokens = #"""
    {
      "id": "msg_06MaxTokens",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [
        {"type": "tool_use", "id": "toolu_06", "name": "record_ikea_product", "input": {"name": "KIV"}}
      ],
      "stop_reason": "max_tokens",
      "stop_sequence": null,
      "usage": {"input_tokens": 400, "output_tokens": 16000}
    }
    """#

    /// web_fetch failed (HTTP 200, `content` is an error object), then a text answer.
    static let webFetchError = #"""
    {
      "id": "msg_07FetchError",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [
        {
          "type": "server_tool_use",
          "id": "srvtoolu_07Fetch",
          "name": "web_fetch",
          "input": {"url": "https://www.ikea.com/pt/en/p/missing-product-00000000/"}
        },
        {
          "type": "web_fetch_tool_result",
          "tool_use_id": "srvtoolu_07Fetch",
          "content": {"type": "web_fetch_tool_error", "error_code": "url_not_accessible"}
        },
        {"type": "text", "text": "I couldn't open that page."}
      ],
      "stop_reason": "end_turn",
      "stop_sequence": null,
      "usage": {"input_tokens": 600, "output_tokens": 20}
    }
    """#

    /// web_fetch failed, but the model still called the tool (with a null name).
    static let webFetchErrorThenEmptyTool = #"""
    {
      "id": "msg_08FetchErrorTool",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [
        {
          "type": "web_fetch_tool_result",
          "tool_use_id": "srvtoolu_08Fetch",
          "content": {"type": "web_fetch_tool_error", "error_code": "too_many_requests"}
        },
        {
          "type": "tool_use",
          "id": "toolu_08",
          "name": "record_ikea_product",
          "input": {
            "name": null, "articleNumber": null, "category": "other", "widthCm": null, "depthCm": null,
            "heightCm": null, "price": null, "currency": null, "productURL": null
          }
        }
      ],
      "stop_reason": "tool_use",
      "stop_sequence": null,
      "usage": {"input_tokens": 600, "output_tokens": 60}
    }
    """#

    /// A response with a text block that carries citations (kept raw, `.other`).
    static let citedText = #"""
    {
      "id": "msg_09Cited",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [
        {
          "type": "text",
          "text": "228 cm wide",
          "citations": [{"type": "char_location", "cited_text": "228 cm", "document_index": 0, "start_char_index": 0, "end_char_index": 6}]
        },
        {"type": "fallback", "from": {"model": "claude-sonnet-5-5"}, "to": {"model": "claude-sonnet-5"}}
      ],
      "stop_reason": "end_turn",
      "usage": {"input_tokens": 10, "output_tokens": 5}
    }
    """#

    /// HTTP 200, but not JSON at all.
    static let notJSON = "<html><body>Bad gateway</body></html>"

    /// HTTP 200 JSON that is not a message.
    static let notAMessage = #"{"hello": "world"}"#

    // MARK: HTTP error bodies

    static func errorBody(type: String, message: String, details: String? = nil) -> String {
        let detailsField = details.map { #", "details": \#($0)"# } ?? ""
        return #"""
        {"type": "error", "error": {"type": "\#(type)", "message": "\#(message)"\#(detailsField)}, "request_id": "req_011CUfixture"}
        """#
    }

    static let invalidRequest400 = errorBody(type: "invalid_request_error", message: "max_tokens: field required")
    static let authentication401 = errorBody(type: "authentication_error", message: "invalid x-api-key")
    static let billing402 = errorBody(type: "billing_error", message: "Your credit balance is too low.")
    static let permission403 = errorBody(type: "permission_error", message: "Your API key does not have permission.")
    static let notFound404 = errorBody(type: "not_found_error", message: "model: claude-nonexistent-1")
    static let tooLarge413 = errorBody(type: "request_too_large", message: "Request exceeds the maximum allowed size.")
    static let rateLimit429 = errorBody(type: "rate_limit_error", message: "Number of request tokens has exceeded your rate limit.")
    static let spendLimit429 = errorBody(
        type: "rate_limit_error",
        message: "You have reached your specified API usage limits.",
        details: #"{"error_code": "enforced_spend_limit_reached"}"#
    )
    static let apiError500 = errorBody(type: "api_error", message: "Internal server error")
    static let overloaded529 = errorBody(type: "overloaded_error", message: "Overloaded")
}
