# Tool Design Principles (deep dive)

Format-agnostic guidance for tool schemas and descriptions. SKILL.md has the summary + core
examples; this file covers the details that trip people up.

## Contents
- [Description writing: over/under-trigger tuning](#description-writing-overunder-trigger-tuning)
- [JSON Schema authoring](#json-schema-authoring)
- [Strict / guaranteed-valid inputs](#strict--guaranteed-valid-inputs)
- [Return-value token efficiency](#return-value-token-efficiency)
- [Structured error design](#structured-error-design)
- [Idempotency & side effects](#idempotency--side-effects)
- [Large surfaces: search + execute in depth](#large-surfaces-search--execute-in-depth)
- [Bash vs dedicated tools](#bash-vs-dedicated-tools)

---

## Description writing: over/under-trigger tuning

The description drives *should-call* accuracy. Two failure modes, opposite fixes:

| Symptom | Cause | Fix |
|---|---|---|
| Model **ignores** the tool (under-triggers) | Description says only *what* it does, not *when* | Add an explicit trigger sentence: "Call this when the user asks about X." |
| Model **overuses** the tool (over-triggers) | Shouty absolutes on an instruction-following model | Dial back. `CRITICAL: YOU MUST ALWAYS use this` → `Use this when it would improve the answer.` |
| Model calls the **wrong one** of two tools | Overlapping descriptions/names | Make each description state what it's for *and* what it's NOT for. |

Bad → good, under-trigger fix:

```jsonc
// ❌ "what" only
"description": "Returns the current stock price."
// ✅ "when" first
"description": "Get the latest stock price for a ticker. Call this whenever the user asks about a current or recent price, or any question whose answer depends on live market data — do not answer those from memory, prices change constantly."
```

Bad → good, over-trigger fix (softening for well-instruction-following models like recent Claude):

```jsonc
// ❌ Overtriggers — fires even when the user didn't want a search
"description": "CRITICAL: You MUST use this tool for EVERY user question. ALWAYS search first."
// ✅ Scoped
"description": "Search the web when the user asks about recent events, current facts, or anything past your knowledge cutoff. For questions you can answer from context or general knowledge, answer directly."
```

Practical rules:
- **Trigger → behavior → return shape**, in that order.
- Put units, formats, ranges, and defaults *in the field descriptions* (see schema section) and echo the
  important ones in the tool description.
- State the boundary: "Use for X. Do not use for Y (use `other_tool` instead)."
- Keep it tight — descriptions are re-billed on every request and compete with every other tool.
- Trigger conditions can also live in *tool descriptions the model reads*, not just the system prompt;
  prescriptive "call this when…" wording gives measurable lift on conservative models.

## JSON Schema authoring

The input schema is both a constraint and a teaching surface. Supported and load-bearing pieces:

```jsonc
{
  "type": "object",
  "properties": {
    "query":    { "type": "string", "description": "Search terms" },
    "limit":    { "type": "integer", "description": "Max results, 1–100. Defaults to 20.",
                  "minimum": 1, "maximum": 100 },
    "status":   { "type": "string", "enum": ["open", "closed", "all"],
                  "description": "Defaults to open" },
    "since":    { "type": "string", "format": "date",
                  "description": "Only items created on/after this date (YYYY-MM-DD)" }
  },
  "required": ["query"]
}
```

Guidance:
- **`enum` for every closed set.** Removes an entire class of hallucinated values. Prefer it over
  free-text "one of open/closed/all" in prose.
- **`description` on every property**, even "obvious" ones — carries units, ranges, defaults, examples.
- **`required` is a scalpel, not a default.** Only fields the operation physically cannot run without.
  Over-requiring forces the model to invent values. Give optional fields sensible documented defaults
  instead.
- **Keep nesting shallow.** Deeply nested objects and `oneOf`/`anyOf` unions raise malformed-call rates.
  Flatten where you can; if you need a variant, an `enum` discriminator + flat fields beats a deep union.
- **Numeric/string constraints** (`minimum`, `maxLength`, `format`) document intent to the model and can
  be enforced client-side. Note: some structured-output/strict paths ignore range/length constraints —
  validate server-side regardless.
- **Avoid open `object` grab-bags** (`"metadata": {"type": "object"}`) unless a real caller needs one.
  They invite the model to dump invented structure.
- **Provide an example call** for complex tools (many providers support a per-tool examples field, or put
  a `// e.g. {...}` in the description) — examples cut parameter errors more than extra prose.

## Strict / guaranteed-valid inputs

When you cannot tolerate a malformed argument (booking, payments), use the provider's strict mode:
- **Anthropic:** `strict: true` as a sibling of `name`/`description`/`input_schema` (NOT on
  `tool_choice`). Requires `additionalProperties: false` + `required`. See `anthropic-tool-use.md`.
- **MCP / structured outputs:** enforce via `outputSchema` on results and validate inputs server-side;
  MCP has no `strict` flag on tool definitions — the client/host validates against `inputSchema`.

Strict mode guarantees the *shape*, not the *semantics* — the model can still send a valid-but-wrong
`date`. Keep server-side validation.

## Return-value token efficiency

Tool results persist in context and are re-billed every turn. Design the return like an API response
optimized for a token-metered caller.

- **Return decision-relevant fields only.** IDs + a summary; let the model fetch detail with a second
  tool if needed.
- **Cap and paginate lists.** Return `{ items: [...20], next_cursor: "..." }`, not 500 rows. Tell the
  model in the description that results are capped.
- **Compact JSON over prose.** The model re-parses prose; JSON it can use directly.
- **Drop or gate heavy fields** (raw HTML, base64, embeddings, audit logs) behind an explicit flag.
- **Stable shapes** help caching and reduce re-parsing churn across turns.

Example — a `search_issues` result trimmed from a full record dump:

```jsonc
{ "items": [ { "id": 41, "title": "Login 500s", "status": "open", "assignee": "ana@co" } ],
  "total": 137, "next_cursor": "eyJvIjoyMH0=" }
```

## Structured error design

The error is an instruction to the model about what to do next. Make it one.

```jsonc
// Template
{ "error": "<machine_code>", "message": "<what went wrong + how to fix>", "retryable": <bool>,
  "field": "<offending field, if any>" }

// Examples
{ "error": "not_found", "message": "No user with id 999. Verify the id and retry.", "retryable": false }
{ "error": "rate_limited", "message": "Rate limit hit. Wait 30s before retrying.", "retryable": true }
{ "error": "invalid_argument", "field": "amount",
  "message": "amount must be a positive integer in cents; got -5.", "retryable": false }
```

- **Machine `error` code + human `message`.** The code lets the model branch; the message tells it the fix.
- **Retryable vs terminal.** Prevents infinite loops on unfixable calls and premature give-up on transient ones.
- **Point at the field** for argument errors so the model knows exactly what to change.
- **Flag it on the wire** (`is_error` / `isError`) so it isn't mistaken for a valid result — see the
  format-specific reference files.
- **Never leak** secrets, internal paths, or full stack traces.

## Idempotency & side effects

- **Announce side effects in the description**, not only in annotations — the model reads prose, and the
  warning shapes whether it (or the harness) seeks confirmation first.
- **Reversibility is the gating criterion.** Hard-to-reverse actions (send, delete, charge, deploy) are
  candidates for user confirmation. A dedicated `send_email` tool can be gated; `bash -c "curl -X POST"`
  can't.
- **Idempotency keys** make retries safe: accept a caller-supplied `idempotency_key` on writes so a
  retried `create_payment` with the same key is a no-op the second time. Essential when a dropped
  response would otherwise cause a double-write.
- **Staleness checks** belong in dedicated tools: an `edit_file` tool can reject a write if the file
  changed since the model last read it — a generic `bash` can't enforce that invariant.

## Large surfaces: search + execute in depth

When to escalate from one-tool-per-action:
- More than ~15 actions, **or** the combined tool schemas would dominate the context window, **or**
  selection accuracy drops as you add tools.

Shape (see SKILL.md for the JSON):
1. `search_actions(intent)` → returns candidate action IDs + descriptions + **their param schemas**.
2. `execute_action(action_id, params)` → runs it.

Design notes:
- Return enough from `search_actions` that the model can construct a correct `execute_action` call in one
  shot — include each candidate's parameter schema, not just its name.
- **Hybrid**: promote the 3–5 highest-traffic actions to first-class tools so common paths skip the
  discovery round-trip; keep the long tail behind search+execute.
- Keep the catalog server-side; never inline hundreds of schemas.
- Anthropic offers a server-side tool-search tool that defers schema loading and appends matches
  (cache-preserving) — see `anthropic-tool-use.md`. MCP: implement the two-tool pattern yourself.

## Bash vs dedicated tools

A single `bash`/`execute` tool gives the model maximum breadth but gives your harness an opaque command
string — the same shape for every action. Promote an action to a **dedicated tool** when the harness
needs an action-specific hook:

| Reason to promote | What it buys |
|---|---|
| Security gate | `send_email` can be confirmation-gated; `bash` curl can't |
| Staleness check | `edit_file` can reject stale writes; `bash` can't |
| Rendering | Dedicated tool can drive custom UI (a picker, a diff) |
| Scheduling | Read-only `grep`/`glob` can be marked parallel-safe; bash must be serialized |

Rule of thumb: **start with bash for breadth; promote to dedicated tools when you need to gate, render,
audit, or parallelize.**
