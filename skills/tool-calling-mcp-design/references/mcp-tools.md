# MCP Tool Design — differences & MCP-only primitives

Grounded in the MCP specification (`/websites/modelcontextprotocol_io_specification_2025-11-25`, verified
via context7). MCP is transport-agnostic (JSON-RPC); the design principles in SKILL.md apply, but the
schema shape and a few MCP-only primitives change how you design tools. Cross-check the live spec via
context7 when writing a server — MCP fields evolve across spec revisions.

## Contents
- [The MCP Tool object](#the-mcp-tool-object)
- [Tool annotations (hints)](#tool-annotations-hints)
- [Structured output: outputSchema + structuredContent](#structured-output-outputschema--structuredcontent)
- [Tool results & errors (isError)](#tool-results--errors-iserror)
- [Elicitation — ask the user mid-tool, no UI code](#elicitation--ask-the-user-mid-tool-no-ui-code)
- [Resources — data the host pulls in, not a tool the model calls](#resources--data-the-host-pulls-in-not-a-tool-the-model-calls)
- [MCP vs Anthropic tool use — quick diff](#mcp-vs-anthropic-tool-use--quick-diff)

---

## The MCP Tool object

An MCP tool (returned by `tools/list`, invoked by `tools/call`) has more surface than an Anthropic tool:

```jsonc
{
  "name": "get_weather_data",              // required — programmatic id
  "title": "Weather Data Retriever",       // optional — human display name (UI), separate from name
  "description": "Get current weather data for a location. Call this when the user asks about current conditions.",
  "inputSchema": {                         // required — JSON Schema, type: object
    "type": "object",
    "properties": { "location": { "type": "string", "description": "City name or zip code" } },
    "required": ["location"]
  },
  "outputSchema": {                        // optional — schema for structuredContent (see below)
    "type": "object",
    "properties": {
      "temperature": { "type": "number", "description": "Celsius" },
      "conditions":  { "type": "string" },
      "humidity":    { "type": "number", "description": "Percentage" }
    },
    "required": ["temperature", "conditions", "humidity"]
  },
  "annotations": { "readOnlyHint": true, "openWorldHint": true }
}
```

Key differences from Anthropic:
- **`name` vs `title`.** `name` is the programmatic id the model calls; `title` is an optional
  human-readable label for UI. Anthropic tools have only `name`. Put the model-facing meaning in
  `description`, not `title` — hosts may not surface `title` to the model.
- **`inputSchema`** (camelCase) is the JSON Schema — same authoring rules as SKILL.md §3.
- **`outputSchema`** is MCP-specific (see next section). Anthropic has no per-tool output schema.
- No `strict` flag on the tool — the host validates inputs against `inputSchema`.

## Tool annotations (hints)

MCP encodes side-effect/idempotency metadata as structured **hints** rather than only prose. All four
are optional booleans:

| Annotation | Meaning | Default |
|---|---|---|
| `readOnlyHint` | Tool does not modify its environment | `false` |
| `destructiveHint` | May perform destructive/irreversible updates | `true` |
| `idempotentHint` | Repeated calls with the same args have no additional effect | (unset) |
| `openWorldHint` | Interacts with an open/external world (e.g. web search) vs a closed system | (unset) |

```jsonc
// A delete tool
"annotations": { "title": "File Deleter", "readOnlyHint": false,
                 "destructiveHint": true, "idempotentHint": false }
// A read-only search over the public web
"annotations": { "readOnlyHint": true, "openWorldHint": true }
```

**Critical caveat from the spec: annotations are HINTS, not guarantees.** A host MUST NOT make
security decisions based on annotations from an untrusted server. Use them to inform UX (show a confirm
dialog for `destructiveHint`, parallelize `readOnlyHint` tools) — still enforce real gating server-side.
Also still **describe side effects in `description`**, since the model reads prose, not annotations.

## Structured output: outputSchema + structuredContent

When a tool declares `outputSchema`, its result SHOULD include a `structuredContent` object conforming to
that schema — giving the host validated, machine-usable output instead of text the model must re-parse.

```jsonc
// tools/call result for get_weather_data
{
  "content": [ { "type": "text", "text": "Current weather: 22.5°C, partly cloudy, 65% humidity" } ],
  "structuredContent": { "temperature": 22.5, "conditions": "Partly cloudy", "humidity": 65 }
}
```

- Provide **both**: `content` (unstructured, for models/hosts that don't consume structured data) and
  `structuredContent` (validated against `outputSchema`). Backward-compatible.
- Keep `structuredContent` lean — same token-efficiency rules as any return value; it still enters context.
- This is the MCP answer to "how do I return typed data" — Anthropic has no equivalent per-tool output
  schema (you'd use its structured-outputs feature at the message level instead).

## Tool results & errors (isError)

A `tools/call` result carries `content` (a list of content blocks: text, image, audio, resource links,
embedded resources), optional `structuredContent`, and an optional `isError` boolean.

```jsonc
// Success
{ "content": [ { "type": "text", "text": "Deleted 3 files." } ] }

// Tool-level error — set isError so the model can recover
{ "content": [ { "type": "text", "text": "Error: path '/etc/hosts' is outside the allowed root. Choose a path under /workspace." } ],
  "isError": true }
```

Two distinct error channels in MCP — don't conflate them:
- **Protocol errors** (unknown tool, malformed request) → JSON-RPC error response.
- **Tool execution errors** (the tool ran but failed) → a normal result with `isError: true`, so the
  model *sees* the error text and can adjust. This is the equivalent of Anthropic's
  `tool_result` + `is_error: true`.

Make the `isError` message structured and actionable (see `tool-design-principles.md` §Structured error
design). Never leak stack traces or secrets.

## Elicitation — ask the user mid-tool, no UI code

MCP-only. A tool can pause and ask the *user* for input via `elicitation/create` (server → client),
without building any UI — the host renders a native form from your schema. Use it for confirmations,
picking from a list, or filling a short form mid-tool.

```jsonc
// server → client (form mode is default; omit "mode" or set "form")
{
  "method": "elicitation/create",
  "params": {
    "message": "Please provide your contact details.",
    "requestedSchema": {
      "type": "object",
      "properties": {
        "name":  { "type": "string" },
        "email": { "type": "string", "format": "email" }
      },
      "required": ["name", "email"]
    }
  }
}
```

- **`requestedSchema` is a restricted subset** — flat objects with **primitive** properties only (string,
  number, boolean, enum). No nesting. This keeps the client UX simple. For rich/nested/searchable input,
  use MCP app widgets instead of elicitation.
- The client replies with one of three **actions**: `accept` (user submitted — data in `content`),
  `decline` (explicit no), or `cancel` (dismissed without choosing). Handle all three; don't assume data
  is present unless `action == "accept"`.
- A **URL mode** exists (`mode: "url"`) for flows that must complete in a browser (e.g. OAuth).
- **Host support is rolling out** — advertise/check the client capability and provide a fallback path
  (e.g. take the value as a tool argument instead) so a non-supporting host doesn't hard-fail.

Design impact: elicitation lets you keep a tool's `inputSchema` small (don't require fields you can ask
for interactively) — but only lean on it where you know the host supports it.

## Resources — data the host pulls in, not a tool the model calls

MCP servers expose three primitives: **tools** (model-invoked), **prompts** (user-invoked slash
commands), and **resources** (host-invoked context). Resources change tool design because they can
*replace* a whole class of `get_*` tools.

- A **resource** is addressable data (`uri`, `name`, `mimeType`) the **host** reads into context —
  browsable files, docs, records. The model doesn't "call" it; the application decides to include it.
- **Design rule:** if the model just needs to *read* some data as context, expose it as a **resource**,
  not a `get_data` tool. Reserve tools for *actions* (compute, mutate, fetch-on-demand with parameters).
  This keeps the tool list focused on verbs and moves static/browsable context to the resource channel —
  fewer tools competing for selection attention.
- Keep a `fetch_*` **tool** when retrieval is *parameterized and model-driven* (the model must choose
  what to fetch based on reasoning); use a **resource** when the host/user picks what's relevant.

## MCP vs Anthropic tool use — quick diff

| Concern | Anthropic tool use | MCP tools |
|---|---|---|
| Definition fields | `name`, `description`, `input_schema` | `name`, `title`, `description`, `inputSchema`, `outputSchema`, `annotations` |
| Guaranteed-valid input | `strict: true` on the tool | Host validates against `inputSchema` (no `strict` flag) |
| Structured output | Message-level structured outputs | Per-tool `outputSchema` + `structuredContent` |
| Error flag | `tool_result` + `is_error: true` | result + `isError: true` (vs JSON-RPC protocol errors) |
| Side-effect metadata | Prose in `description` | `annotations` hints + prose (hints are advisory only) |
| Ask user mid-tool | Not a tool-layer feature | **Elicitation** (flat schema, accept/decline/cancel) |
| Read-only context | A `get_*` tool | **Resources** (host-pulled) — prefer over a read tool |
| Large surface | Search+execute; server-side tool-search tool | Implement search+execute yourself |

Both share the same *design* fundamentals — the SKILL.md 6 principles apply verbatim. The differences
above are wire-level; get them from this file or the live spec, not memory.
