import Foundation

// Prompt caching (see `docs/claude-api-notes.md`, "Prompt caching").
//
// A cache breakpoint is `"cache_control": {"type": "ephemeral"}` on a content block:
// everything rendered before and including that block (tools, system, earlier message
// blocks) is cached for five minutes and read back at a fraction of the input price.
// The breakpoint is expressed with `ClaudeContentBlock.other`, which is sent unchanged,
// so the request types need no new case.
extension ClaudeContentBlock {
    /// The `cache_control` value of a five-minute breakpoint.
    public static let ephemeralCacheControl: ClaudeJSONValue = .object(["type": .string("ephemeral")])

    /// A text block that ends the cacheable prefix of a request.
    ///
    /// Put it on the **last block that is identical between requests** (the Phase 5
    /// assistant: floor plan + catalog); put everything that changes (current layout,
    /// the user's request) in later blocks. The text must be byte-identical between
    /// requests to hit the cache: build it from `ClaudeJSONValue.jsonData()` (sorted
    /// keys) and never include timestamps, random ids or locale-formatted numbers.
    public static func cachedText(_ text: String) -> ClaudeContentBlock {
        .other(.object([
            "type": .string("text"),
            "text": .string(text),
            "cache_control": ephemeralCacheControl,
        ]))
    }

    /// `true` when this block carries a cache breakpoint.
    public var hasCacheBreakpoint: Bool {
        guard case .other(let raw) = self else { return false }
        return raw["cache_control"] != nil
    }
}
