# Anthropic Tool Use — wire format & mechanics

Grounded in the `claude-api` skill (Anthropic tool-use docs). Verify against that skill or
`https://claude.com/docs` when writing production code — request-shape details drift by model.

## Contents
- [Tool definition](#tool-definition)
- [The request/response loop](#the-requestresponse-loop)
- [Returning tool results (+ errors)](#returning-tool-results--errors)
- [Parallel tool calls](#parallel-tool-calls)
- [tool_choice](#tool_choice)
- [Strict tool use](#strict-tool-use)
- [Server-side tool search (large surfaces)](#server-side-tool-search-large-surfaces)
- [Prompt & design tips](#prompt--design-tips)

---

## Tool definition

A user-defined tool is `name` + `description` + `input_schema` (JSON Schema, `type: "object"`).

```jsonc
{
  "name": "get_weather",
  "description": "Get the current weather for a location. Call this when the user asks about current weather or conditions.",
  "input_schema": {
    "type": "object",
    "properties": {
      "location": { "type": "string", "description": "City and state, e.g. San Francisco, CA" },
      "unit":     { "type": "string", "enum": ["celsius", "fahrenheit"],
                    "description": "Defaults to celsius" }
    },
    "required": ["location"]
  }
}
```

Pass tools in the `tools` array on `messages.create`. The SDKs also offer higher-level tool runners
(Python `@beta_tool`, TS `betaZodTool`) that generate the schema from a function/Zod signature and drive
the loop for you — prefer them for new code; the raw JSON above is what they compile to.

## The request/response loop

The API is stateless — you resend the full history each turn.

1. Send `messages` + `tools`. If the model wants a tool, the response has `stop_reason: "tool_use"` and a
   `tool_use` content block: `{ "type": "tool_use", "id": "toolu_…", "name": "get_weather", "input": { "location": "Paris" } }`.
2. **Append the assistant's entire `response.content`** (including the `tool_use` block) to `messages`.
3. Execute the tool. Append a **user** message containing a `tool_result` block whose `tool_use_id`
   matches the `tool_use.id`.
4. Call again. Loop until `stop_reason: "end_turn"`.

```jsonc
// user turn carrying the result back
{ "role": "user", "content": [
  { "type": "tool_result", "tool_use_id": "toolu_abc123", "content": "72°F and sunny" }
] }
```

**Trap: parse `input` as JSON, never string-match the serialized form.** Recent models may escape
Unicode or forward slashes differently; SDKs already expose `block.input` as a parsed object — use it.

## Returning tool results (+ errors)

A `tool_result` `content` can be a string or a list of blocks (text/image). On failure, set
`is_error: true` and put a short, actionable message in `content` — don't drop the block, or the model
sees an unanswered `tool_use`.

```jsonc
{ "type": "tool_result", "tool_use_id": "toolu_abc123",
  "content": "Error: location 'xyz' not found. Provide a valid city name.",
  "is_error": true }
```

Every `tool_use` in the assistant turn MUST get a matching `tool_result` in the next user turn — a
missing one is a 400.

## Parallel tool calls

On by default: one assistant message may contain **multiple** `tool_use` blocks. Execute them
(concurrently if safe) and return **all** `tool_result` blocks in a **single** user message.

```jsonc
// ✅ one user message, all results
{ "role": "user", "content": [
  { "type": "tool_result", "tool_use_id": "toolu_1", "content": "..." },
  { "type": "tool_result", "tool_use_id": "toolu_2", "content": "..." }
] }
```

**Splitting parallel results across multiple user messages silently trains the model to stop making
parallel calls** — a subtle, common regression. To force at most one tool per turn, set
`disable_parallel_tool_use: true` inside `tool_choice`.

## tool_choice

Controls whether/which tool the model must use:

| `tool_choice` | Behavior |
|---|---|
| `{ "type": "auto" }` | Model decides (default) |
| `{ "type": "any" }` | Must use at least one tool |
| `{ "type": "tool", "name": "get_weather" }` | Must use that specific tool |
| `{ "type": "none" }` | May not use tools |

Add `"disable_parallel_tool_use": true` to any of these to cap at one tool per response.

## Strict tool use

For guaranteed-valid arguments, set `strict: true` as a **top-level field on the tool definition**
(sibling of `name`/`description`/`input_schema`) — **not** on `tool_choice`. Requires
`additionalProperties: false` and `required`.

```jsonc
{ "name": "book_flight", "strict": true,
  "input_schema": {
    "type": "object",
    "properties": {
      "destination": { "type": "string" },
      "date":        { "type": "string", "format": "date" },
      "passengers":  { "type": "integer", "enum": [1,2,3,4,5,6,7,8] }
    },
    "required": ["destination", "date", "passengers"],
    "additionalProperties": false } }
```

Guarantees the input *shape*, not semantics (the model can still pick a wrong-but-valid date). Keep
server-side validation.

## Server-side tool search (large surfaces)

Instead of hand-rolling search+execute, Anthropic offers a **tool-search tool** (regex or BM25 variant)
that lets you mark most tools `defer_loading: true`; their schemas are loaded only when the search
matches, and are **appended** rather than swapped — preserving the prompt cache.

- Declare the search tool (`tool_search_tool_regex_*` / `_bm25_*`) plus your deferred tools.
- **The search tool itself must NOT be deferred**, and at least one tool must be non-deferred, or you get
  `400 All tools have defer_loading set`.
- Discovered schemas append to context, so the cached prefix stays valid — unlike swapping the whole
  `tools` array, which invalidates the entire cache (tools render at position 0).

Use this when you have many tools but few are relevant per request. Confirm current type strings in the
`claude-api` skill before writing code.

## Prompt & design tips

- **Detailed descriptions win.** The model leans heavily on the description; state *when* to call, units,
  and side effects. See `tool-design-principles.md` for the trigger-tuning table.
- **Don't over-instruct.** `CRITICAL: YOU MUST` overtriggers on recent Claude — soften to "Use this
  when…".
- **Keep the tool set focused.** Too many tools degrades selection; escalate to search+execute past
  ~15.
- **Server-side tools (web search, code execution) can `pause_turn`.** Re-send the assistant response to
  resume; don't inject a "continue" message.
- **Never change the tool set mid-conversation** if you rely on prompt caching — tools render first, so
  any change invalidates the whole cache. Use tool search for dynamic discovery instead.
- **`is_error: true` is discardable, not fatal.** Return it so the model can adapt; a bare exception
  string teaches it nothing.
