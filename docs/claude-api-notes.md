# Claude API: design notes for Phases 4–5

These notes were collected with the `claude-api` skill (state of the API as of 2026-12) **before** writing the
API client. Swift has no official Anthropic SDK, so the app uses raw HTTP via `URLSession`, as the spec asks.
Every point below becomes a unit test with a recorded JSON fixture.

## Where the original spec is out of date

| Spec says | Current API | Decision |
|---|---|---|
| `anthropic-version: 2023-06-01` | The current version is **`2026-10-21`**. 2023-06-01 still works. | **Decided (confirmed by the user): `2026-10-21`**, one constant. Consequence: **never send** `temperature` / `top_p` / `top_k` (they return 400), never put a `document` block in an `assistant` message, and never put a `text` block with `citations` in a `user` message. |
| "web search / web fetch tool" | For `claude-sonnet-5-5`: `web_search_20260209` / `web_fetch_20260209` (with dynamic filtering). | Don't add `code_execution` separately: dynamic filtering already runs it. Web fetch only opens URLs that already appear in the conversation, which suits "Add by link": the URL is in the user message. |
| "strict JSON tool schema" → force the `propose_layout` call | On Sonnet 5.5 (and Opus 5.5), `tool_choice: {type: "tool"}` / `"any"` **return 400**. | `tool_choice: {type: "auto"}` + `strict: true` on the tool (`additionalProperties: false`, `required`) + an explicit instruction in the system prompt. If the response has no `tool_use`, it's a recoverable error: one repeat with a reminder, then a clear error message. |
| — | Thinking is on by default (adaptive). `thinking: {type: "disabled"}` returns 400 on Sonnet 5.5. | Don't send `thinking` at all. The response may start with `thinking` blocks: **parse `content` by `type`**, never by index. |

## Request

```
POST https://api.anthropic.com/v1/messages
x-api-key: <Keychain>
anthropic-version: 2026-10-21
content-type: application/json
anthropic-beta: server-side-fallback-2026-07-01      # see "Refusal"
```

- `model` comes from Settings (default `claude-sonnet-5-5`, as the spec asks).
- `max_tokens`: about 16000 for non-streaming requests. A lower cap cuts the answer off mid-thought.
- Optional: `output_config: {effort: "medium"}` for the layout and `"low"` for parsing an IKEA page. Sonnet 5.5's default
  is `high`; we'll tune it with measurements.
- Parse tool inputs (`tool_use.input`) only with `JSONDecoder` into our `Decodable` types. Never match strings: escaping
  can differ.

## Response: stop_reason

| `stop_reason` | Handling |
|---|---|
| `tool_use` | Take `tool_use` → decode → (Phase 5) run the validator. |
| `end_turn` | Text answer (Critique). For propose/parse without `tool_use`, it's an error (see above). |
| `max_tokens` | Error "answer cut off". Don't try to parse a partial tool input. |
| `pause_turn` | The server tool loop (web search/fetch) paused. Resend the same `messages` + the assistant `content` **without** a "Continue" message. Limit: 5 resumes. |
| `refusal` | Check **before** reading `content`. `stop_details.category` is informational only. Show "the model declined the request". |

**Refusal / fallback.** The skill recommends turning on server-side fallback by default: `fallbacks: "default"` + the
`server-side-fallback-2026-07-01` beta header. For Sonnet 5.5 it re-runs `cyber` / `frontier_llm` declines on
Claude Sonnet 5. For a furniture app, declines are unlikely, so it's cheap insurance. Send `fallbacks` only for
models that support it (an allow-list in code). Otherwise you get 400 when the model is changed in Settings.

## Server tool errors

Web search/fetch errors **don't throw**: HTTP 200 and a `web_search_tool_result` / `web_fetch_tool_result` block
whose `content` is an **object** `{error_code: ...}` instead of a list or document. Branch on the type before decoding.

## HTTP errors → `ClaudeError`

| HTTP | `error.type` | Retry? | User sees |
|---|---|---|---|
| 400 | `invalid_request_error` | no | "Request error" + `error.message` (DEBUG) |
| 401 | `authentication_error` | no | "Invalid API key: check Settings" |
| 402 | `billing_error` | no | "Billing problem in the Anthropic Console" |
| 403 | `permission_error` | no | "No access" |
| 404 | `not_found_error` | no | "Model `<name>` not found: check Settings" |
| 413 | `request_too_large` | no | "Request too large" |
| 429 | `rate_limit_error` | yes, after `retry-after` | "Rate limit, retrying in N s". **No `retry-after`** + `error.details.error_code == enforced_spend_limit_reached` means the monthly spend cap: don't retry. |
| 500 | `api_error` | yes | backoff |
| 529 | `overloaded_error` | yes | backoff, "Claude is overloaded" |
| URLError | — | yes (timeouts, no network) | "No network connection" |

- Respect the `x-should-retry: false` header if present.
- Retries: at most 2, exponential backoff with jitter, `retry-after` takes priority. The clock and sleep are injected for tests.
- Log the `request-id` header (DEBUG). **Never log `x-api-key`**: the logger redacts headers through an allow-list.

## Phase 5: fix loop (validator → model)

- History is **append-only**: each round appends the assistant's `content` **unchanged** (including `thinking` blocks)
  plus a `user` message with `tool_result` (`tool_use_id` from the response, `is_error: true`, list of violations). Editing or
  trimming earlier turns breaks the binding of thinking blocks to the conversation ("preserved thinking").
- At most 3 rounds, then a preview with any remaining violations marked.
- The catalog and floor plan go in the first, stable part of the prompt (`system` + first user message) for prompt caching. Changing data
  (the request, the current layout) goes at the end.

## Phase 5: prompt caching, strict schema, parallel tool calls

- **Cache breakpoint.** `system` stays a plain string. The first user message has two text blocks: (1) the stable
  context (floor plan, catalog, validator rules) as `ClaudeContentBlock.cachedText(_:)`, i.e. a text block with
  `"cache_control": {"type": "ephemeral"}`; (2) the changing part (current layout, earlier chat turns, the request).
  Render order is tools → system → messages, so the one breakpoint caches the tool definition, the system prompt and
  block 1. Follow-up requests of a chat and every round of the fix loop read that prefix from the cache
  (`usage.cache_read_input_tokens > 0`). Sonnet 5.5 caches prefixes of 512 tokens or more; a small plan with a tiny
  catalog can stay below that, which is harmless.
- **Byte-stable prefix.** Block 1 is built with `ClaudeJSONValue.jsonData()` (sorted keys), short references
  (`r1`, `i7`, `d2`) instead of UUIDs in a deterministic order, and numbers rounded to centimetres. No timestamps, no
  locale formatting, nothing derived from the request.
- **Strict tool schema limits.** `strict: true` needs `additionalProperties: false` and every property in `required`;
  it does not support `minimum`/`maximum`, `minLength`/`maxLength` or array size limits. Ranges, counts and unknown
  references are therefore checked in the app (`LayoutProposalParser`), and reported back like geometry violations.
  A nullable field is `anyOf: [{type: string}, {type: null}]`.
- **Every `tool_use` gets a `tool_result`, all in one user message.** If the model calls `propose_layout` more than
  once in a turn, the first call is the proposal; the others get an `is_error: true` result saying they were ignored.
- **No new conversation state between user requests.** A follow-up ("move the sofa to the window") is a fresh API
  conversation: stable prefix + the layout being previewed + a short recap of earlier turns. Only the fix loop of one
  request is a multi-turn conversation, and it is append-only.

## Tests (no network)

`URLProtocol` stub + recorded fixtures: a successful `tool_use`, `thinking` + `tool_use`, `end_turn` with no tool,
`max_tokens`, `pause_turn` → resume, `refusal`, a web_fetch error object, 401/404/429 with and without `retry-after`, 529,
invalid JSON, plus a check that no log line contains the key.
