---
name: tool-calling-mcp-design
description: >-
  Design tools that LLMs actually call correctly — tool schemas, function-calling / tool-use
  definitions, and MCP tool design. Use when writing or reviewing a tool schema, function/tool
  definition, JSON input_schema, tool description, or MCP server tool; when tools are being
  ignored, called with wrong arguments, or flooding the context window; when choosing
  one-tool-per-action vs search+execute for a large API surface; or when wiring Anthropic
  tool_use / tool_result, parallel tool calls, tool_choice, or MCP-specific pieces (tool
  annotations, structuredContent, elicitation, resources). This is tool DESIGN — not building or operating an MCP server, and not multi-agent workflows (see agent-orchestration). Reach for this on any mention of
  "tool calling", "function calling", "tool schema", "tool description", "MCP tool", "tool_use",
  or "why won't the model call my tool".
---

# Tool-Calling & MCP Tool Design

Tools are the model's API to the world. A tool the model can't understand from its name, description,
and schema alone will be ignored, misused, or called with garbage arguments — and every fix costs a
round-trip. **The schema and description are the whole contract**: the model never sees your
implementation, only the JSON you register. Design that JSON like a public API used by a smart but
literal caller who reads only the docs.

This skill covers: what makes a tool LLM-friendly, error/idempotency/side-effect design, the
one-tool-per-action vs search+execute decision, and the two wire formats you'll target — **Anthropic
tool use** and **MCP tools**. Deep material lives in `references/`; read the pointer, then the file.

**Ground the wire format, don't guess it.** Anthropic tool-use fields and MCP tool schema fields have
drifted. When writing real definitions, confirm against `references/anthropic-tool-use.md` /
`references/mcp-tools.md`, or the live specs (Claude: `claude-api` skill; MCP: context7
`/websites/modelcontextprotocol_io_specification_2025-11-25`).

---

## The 6 principles (each has a bad→good example below)

1. **Name for the action, unambiguously.** `get_weather`, not `weather` or `do_it`.
2. **Write the description for a literal reader — say *when* to call it, not just what it does.**
3. **Minimal, explicit input schema.** Every field typed and described; `enum` for closed sets;
   `required` only for what's truly required.
4. **Return few, high-signal tokens.** Tool results re-enter context every turn — trim ruthlessly.
5. **Fail with structured, actionable errors** — never a raw stack trace or a bare `false`.
6. **Declare side effects and idempotency** so the harness can gate, retry, and parallelize safely.

---

## 1. Name for the action

The name is the first thing the model matches an intent against. Use `verb_noun`, lowercase,
specific. A whole category of misfires comes from vague or overlapping names.

```
❌  weather            search            data            handle
✅  get_weather        search_issues     fetch_invoice   create_calendar_event
```

If two tools have names the model could confuse (`get_user` vs `fetch_user`), it will pick wrong.
Make each name describe a *distinct* action.

## 2. Descriptions: written for a literal reader

The description is where should-call accuracy is won or lost. State the **trigger condition**, not
just the behavior — modern models (especially recent Claude) reach for tools conservatively, so
"call this when X" measurably raises the should-call rate over "this does X".

```json
// ❌ Vague — model can't tell when this beats answering from memory
{ "name": "search_docs", "description": "Searches the documentation." }

// ✅ Trigger-first, scoped, with the failure mode called out
{
  "name": "search_docs",
  "description": "Search the internal engineering docs for a keyword or phrase. Call this whenever the user asks about internal systems, runbooks, or config whose answer is not already in the conversation — do NOT answer those from prior knowledge, the docs change often. Returns the top 5 matching sections with titles and URLs."
}
```

Rules that pay off:
- Lead with the trigger ("Call this when…"), then what it does, then what it returns.
- Name units, formats, and defaults inline (`amount in cents`, `date as YYYY-MM-DD`, `limit defaults to 20`).
- Warn about side effects and non-idempotency **in the description**, not just annotations — the model reads prose.
- Don't pad. Every sentence competes for attention against every other tool's description.
- Softly worded > shouty. `CRITICAL: YOU MUST` overtriggers on well-instruction-following models. See
  `references/tool-design-principles.md` for the over/under-trigger tuning table.

## 3. Minimal, explicit input schema

The schema does double duty: it constrains what the model can send **and** teaches the model how to
call the tool. Under-specified schemas produce malformed calls; over-specified ones waste context and
invite the model to fill fields it shouldn't.

```json
// ❌ Untyped, undescribed, everything required, freeform where a set exists
{
  "name": "create_ticket",
  "input_schema": {
    "type": "object",
    "properties": {
      "title": {},
      "priority": { "type": "string" },
      "assignee": { "type": "string" },
      "metadata": { "type": "object" }
    },
    "required": ["title", "priority", "assignee", "metadata"]
  }
}
```

```json
// ✅ Typed, described, closed set as enum, only real requirements required
{
  "name": "create_ticket",
  "description": "Create a support ticket. Side effect: creates a durable record and notifies the assignee.",
  "input_schema": {
    "type": "object",
    "properties": {
      "title":    { "type": "string", "description": "One-line summary of the issue" },
      "priority": { "type": "string", "enum": ["low", "medium", "high", "urgent"],
                    "description": "Defaults to medium if the user gives no urgency signal" },
      "assignee": { "type": "string", "description": "Assignee email; omit to leave unassigned" }
    },
    "required": ["title"]
  }
}
```

Why each change matters:
- **`enum` for closed sets** turns a guess into a pick — the model can't invent `priority: "P0"`.
- **`description` per field** carries units/format/defaults the name can't.
- **Trim `required`** — forcing `assignee` and `metadata` makes the model fabricate values. Require only what the operation genuinely can't run without.
- **Drop freeform `metadata`** unless a real caller needs it. Open `object` fields are where models dump hallucinated structure.

Full schema-authoring guidance (nesting depth, `format` strings, strict mode, defaults strategy) is in
`references/tool-design-principles.md`.

## 4. Return few, high-signal tokens

A tool result is not a database row dump — it's context the model pays for on **every subsequent
turn**. Return what the model needs to decide the next step, nothing more.

```jsonc
// ❌ Echoes the entire record; 90% is never used and re-billed every turn
{ "id": 4821, "title": "...", "created_at": "...", "updated_by": "...",
  "internal_flags": {...}, "raw_html": "<div>...5KB...</div>, "audit_log": [...] }

// ✅ Just the fields that drive the next decision
{ "id": 4821, "status": "open", "assignee": "ana@co", "title": "Login 500s" }
```

- Prefer IDs + a summary over full objects; let the model fetch detail with another tool if it needs it.
- Paginate or cap list results (`limit`, `next_cursor`) instead of returning 500 rows.
- Return machine-friendly, compact JSON — not prose the model must re-parse.
- If a field is large and rarely needed (raw HTML, embeddings, base64), omit it or gate it behind a flag.

## 5. Structured, actionable errors

When a tool fails, the model's next move depends entirely on *what you tell it*. A stack trace or a
bare `false` gives it nothing to recover with. Return a short, structured error that names the cause
and the fix — and mark it as an error so the model doesn't treat it as a valid result.

```jsonc
// ❌ Opaque — model can't tell what to change
"Traceback (most recent call last): ... KeyError: 'user_id'"
false
"Error"

// ✅ Names the problem and the recovery path
{ "error": "invalid_argument", "field": "date",
  "message": "date must be YYYY-MM-DD; got '03/14/2026'. Reformat and retry." }
```

- Distinguish *retryable* (rate limit, transient) from *terminal* (bad argument, not found) so the model
  doesn't loop on an unfixable call.
- On the wire, **flag** the error: Anthropic `tool_result` with `is_error: true`; MCP `isError: true`.
  See the two reference files — this is a common miss.
- Never leak secrets, internal paths, or full stack traces into the error string.

## 6. Side effects & idempotency

The harness (and the model) treat a read very differently from a write. Make the distinction explicit
so read-only tools can run in parallel and be retried freely, while writes get gated and deduped.

- **Announce side effects in the description** ("sends an email", "deletes the file") — hard-to-reverse
  actions are candidates for user confirmation before execution.
- **Make writes idempotent when you can** — accept a client-supplied `idempotency_key` so a retried
  `create_payment` doesn't double-charge. Then a dropped response is safe to retry.
- **Mark read-only tools as such** so the harness can parallelize them; a bash-shaped catch-all tool
  can't be told apart from a `git push`, so it must be serialized. Promote gated/rendered/audited
  actions to dedicated tools rather than hiding them behind one generic tool.
- MCP encodes these as **tool annotations** (`readOnlyHint`, `destructiveHint`, `idempotentHint`,
  `openWorldHint`) — hints only, never trusted for security. See `references/mcp-tools.md`.

---

## Large API surface: one-tool-per-action vs search+execute

How you carve a big API into tools matters more than most expect — **every tool's full schema sits in
the context window on every request.** Dumping 200 endpoints as 200 tools floods context and degrades
selection accuracy.

| Surface size | Pattern | Why |
|---|---|---|
| **≲ 15 actions** | **One tool per action** | Model reads the list once, knows every option, validates inputs precisely. No discovery round-trips. |
| **Dozens–hundreds** | **Search + execute** | Two tools: `search_actions(intent)` → matching action IDs + schemas; `execute_action(id, params)`. The full catalog lives server-side; context stays lean. |
| **Large, with a hot subset** | **Hybrid** | Promote the 3–5 most-used actions to dedicated tools; keep the long tail behind search+execute. |

```jsonc
// Search + execute — the two-tool shape for a large surface
{ "name": "search_actions",
  "description": "Given a natural-language intent, return matching API actions with their IDs, descriptions, and parameter schemas. Call this first to discover which action to run.",
  "input_schema": { "type": "object",
    "properties": { "intent": { "type": "string", "description": "What the user wants to do" } },
    "required": ["intent"] } }

{ "name": "execute_action",
  "description": "Run an action discovered via search_actions. Side effects depend on the action.",
  "input_schema": { "type": "object",
    "properties": { "action_id": { "type": "string" },
                    "params": { "type": "object", "description": "Arguments matching the action's schema from search_actions" } },
    "required": ["action_id", "params"] } }
```

Anthropic ships a **server-side tool-search tool** (regex/BM25) that defers loading tool schemas until
matched — the schemas are *appended* on match, preserving the prompt cache. Details in
`references/anthropic-tool-use.md`. MCP relies on you implementing the two-tool pattern yourself.

---

## Wire formats — pointers

Design principles above are format-agnostic. The two formats you'll actually emit differ in details
that cause real bugs if guessed. Read the reference for the one you're targeting.

### Anthropic tool use → `references/anthropic-tool-use.md`
Request/response shape (`tool_use` / `tool_result` blocks, matching `tool_use_id`), the agentic loop,
**parallel tool calls** (all results in ONE user message), `tool_choice` (`auto`/`any`/`tool`/`none`),
`strict: true` for guaranteed-valid inputs, `is_error`, server-side tool search, and prompt tips.
Key traps: parse tool input as JSON (never string-match); one user message for parallel results.

### MCP tools → `references/mcp-tools.md`
The MCP `Tool` object (`name`, `title`, `description`, `inputSchema`, `outputSchema`), **tool
annotations** (read-only/destructive/idempotent/open-world hints), **`structuredContent` +
`outputSchema`**, `isError`, and the two MCP-only primitives that change tool design: **elicitation**
(ask the user for input mid-tool with a flat schema — no UI code) and **resources** (expose data the
host pulls into context, instead of a `get_*` tool the model must call).

---

## Evaluating tool-call accuracy

Ship a tiny harness before trusting a tool set — tool bugs are invisible until the model misfires in
production. Minimal loop:

1. Write 10–30 cases: `{ prompt, expected_tool, expected_args (or a predicate) }`, covering
   should-call, should-NOT-call, and ambiguous-between-two-tools cases.
2. Run each through the model with your tools; record which tool it picked and the arguments.
3. Score: correct tool selected? required args present and well-typed? no hallucinated fields? did it
   correctly *abstain* when no tool applied?
4. When accuracy is low, the fix is almost always the **description or schema**, not the prompt —
   tighten the trigger sentence, add an `enum`, or split an ambiguous pair of tools.

For a real eval framework (datasets, graders, regression tracking), see the
**agent-evaluation-harness** skill — this section is only the smoke test.

---

## Quick review checklist

- [ ] Name is `verb_noun`, specific, not confusable with another tool
- [ ] Description leads with *when to call*, names units/formats/defaults, warns of side effects
- [ ] Every input field typed + described; closed sets are `enum`; `required` trimmed to essentials
- [ ] No freeform `object` dumping-grounds unless a real caller needs one
- [ ] Return value is compact, high-signal, paginated/capped for lists
- [ ] Errors are structured, actionable, retryable-vs-terminal, and flagged (`is_error`/`isError`)
- [ ] Writes announce side effects; idempotency key where a double-call would harm
- [ ] Large surface uses search+execute (or hybrid), not N tools flooding context
- [ ] Wire format verified against the reference file, not memory
- [ ] A smoke-test harness covers should-call, should-not-call, and ambiguous cases
