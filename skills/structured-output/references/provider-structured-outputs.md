# Provider Structured Outputs

Enforced schema output from hosted APIs. **Verify the wire shape against the live API when you write real
code** — OpenAI's Responses API and Anthropic's `output_config` have both changed shape in the last year.
Anthropic: use the `claude-api` skill. OpenAI/Gemini: context7 (`resolve-library-id` → `query-docs`).

## TOC
- [OpenAI — Chat Completions](#openai--chat-completions)
- [OpenAI — Responses API](#openai--responses-api)
- [OpenAI — parse helpers (Pydantic)](#openai--parse-helpers-pydantic)
- [Claude — output_config.format](#claude--output_configformat)
- [Claude — messages.parse](#claude--messagesparse)
- [Claude — strict tool use](#claude--strict-tool-use)
- [Google Gemini — responseSchema](#google-gemini--responseschema)
- [Unsupported JSON Schema keywords per provider](#unsupported-json-schema-keywords-per-provider)
- [Refusal & truncation](#refusal--truncation)

---

## OpenAI — Chat Completions

`response_format` with `type: "json_schema"`, a `name`, and `strict: true`. `strict` is what upgrades
best-effort JSON mode into a hard guarantee.

```python
from openai import OpenAI
client = OpenAI()

resp = client.chat.completions.create(
    model="gpt-4o-2024-08-06",
    messages=[{"role": "user", "content": "Extract the event details."}],
    response_format={
        "type": "json_schema",
        "json_schema": {
            "name": "event",
            "strict": True,
            "schema": {
                "type": "object",
                "properties": {
                    "title": {"type": "string"},
                    "date":  {"type": "string"},
                    "attendees": {"type": "array", "items": {"type": "string"}},
                },
                "required": ["title", "date", "attendees"],
                "additionalProperties": False,
            },
        },
    },
)
data = json.loads(resp.choices[0].message.content)
```

`{"type": "json_object"}` (legacy "JSON mode") guarantees only *syntactically valid JSON* — no schema. Use
`json_schema` + `strict` unless the model is too old to support it.

## OpenAI — Responses API

Newer endpoint; the format slot moved under `text.format` (no `json_schema` wrapper key):

```python
resp = client.responses.create(
    model="gpt-4o-2024-08-06",
    input="Extract the event details.",
    text={"format": {"type": "json_schema", "name": "event", "strict": True, "schema": {...}}},
)
data = json.loads(resp.output_text)
```

## OpenAI — parse helpers (Pydantic)

Skip hand-writing the schema. The SDK derives it from a Pydantic model and returns a typed `.parsed`:

```python
from pydantic import BaseModel

class Event(BaseModel):
    title: str
    date: str
    attendees: list[str]

# Chat Completions
c = client.beta.chat.completions.parse(
    model="gpt-4o-2024-08-06", messages=[...], response_format=Event)
event = c.choices[0].message.parsed          # Event | None (None on refusal)

# Responses
r = client.responses.parse(model="gpt-4o-2024-08-06", input="...", text_format=Event)
event = r.output_parsed
```

TypeScript uses `zodResponseFormat(EventSchema, "event")` from `openai/helpers/zod`.

---

## Claude — output_config.format

⚠️ **`output_config.format` is current; the top-level `output_format` parameter is deprecated.** Same
JSON-schema shape as OpenAI's `schema`, one level up.

```python
resp = client.messages.create(
    model="claude-opus-4-8", max_tokens=1024,
    messages=[{"role": "user", "content": "Extract the event details."}],
    output_config={
        "format": {
            "type": "json_schema",
            "schema": {
                "type": "object",
                "properties": {"title": {"type": "string"}, "date": {"type": "string"}},
                "required": ["title", "date"],
                "additionalProperties": False,
            },
        }
    },
)
text = next(b.text for b in resp.content if b.type == "text")
data = json.loads(text)                       # first text block is valid JSON
```

TypeScript: `output_config: { format: zodOutputFormat(EventSchema) }` from `@anthropic-ai/sdk/helpers/zod`.

**Supported models:** Claude Fable 5, Opus 4.8, Sonnet 5, Haiku 4.5 (+ legacy Opus 4.5 / 4.1). New schemas
incur a one-time compilation cost, then hit a 24h cache.

## Claude — messages.parse

The recommended path — validates the response against your Pydantic model automatically:

```python
resp = client.messages.parse(
    model="claude-opus-4-8", max_tokens=1024,
    messages=[{"role": "user", "content": "Extract the event details."}],
    output_format=Event,           # Pydantic model — SDK helper kwarg (see note)
)
event = resp.parsed_output         # typed Event instance
```

⚠️ **The `output_format=` kwarg here is *not* the deprecated REST body parameter.** The deprecated wire
field `output_format` (superseded by `output_config.format`, §above) and this SDK parse-helper argument
`output_format=Event` are **different things** that happen to share a name — the helper takes a Pydantic
model and builds the current `output_config.format` payload internally. Don't "fix" this call to
`output_config=`; that's the raw-`create` shape, not the parse helper's.
⚠️ **`messages.parse` / `parsed_output` are new (beta) and unstable across SDK releases.** These symbol
names (and whether the helper lives on `messages` at all) have shifted — pin your `anthropic` SDK version
and confirm the exact names against it (or the `claude-api` skill) before shipping. Don't copy them from
memory.

## Claude — strict tool use

For constraining *tool arguments* (not the reply). `strict: true` is a top-level field on the tool
definition — **not** on `tool_choice`:

```python
tools=[{
    "name": "book_flight",
    "description": "Book a flight",
    "strict": True,
    "input_schema": {
        "type": "object",
        "properties": {
            "destination": {"type": "string"},
            "passengers":  {"type": "integer", "enum": [1, 2, 3, 4, 5, 6, 7, 8]},
        },
        "required": ["destination", "passengers"],
        "additionalProperties": False,
    },
}]
```

Design-level guidance for tool schemas lives in **tool-calling-mcp-design**; this is only the enforcement wiring.

---

## Google Gemini — responseSchema

Set `responseMimeType: "application/json"` and a `responseSchema` (an OpenAPI-subset schema object):

```python
resp = client.models.generate_content(
    model="gemini-2.5-flash",
    contents="Extract the event details.",
    config={
        "response_mime_type": "application/json",
        "response_schema": {
            "type": "object",
            "properties": {"title": {"type": "string"}, "date": {"type": "string"}},
            "required": ["title", "date"],
        },
    },
)
data = json.loads(resp.text)
```

Gemini also accepts a Pydantic model directly as `response_schema` in the Python SDK.

---

## Unsupported JSON Schema keywords per provider

Strict modes accept only a subset. Passing an unsupported keyword either 400s or is silently dropped
(client-side validation then fails). The overlapping constraints:

| Keyword / feature | OpenAI strict | Claude strict | Note |
|---|---|---|---|
| `additionalProperties: false` | **required** on every object | **required** | omit → rejected |
| all properties in `required` | **required** (no optional fields) | **required** | model optional as nullable union |
| `minLength`/`maxLength`/`pattern` on strings | ✗ | ✗ | enforce post-parse |
| `minimum`/`maximum`/`multipleOf` | ✗ | ✗ | enforce post-parse |
| `minItems`/`maxItems` | ✗ | ✗ | enforce post-parse |
| recursive `$ref` / self-reference | ✗ | ✗ | flatten or bound depth |
| `enum`, `const` | ✓ | ✓ | use liberally |
| `anyOf` / union | ✓ | ✓ | how you get "optional" (union w/ null) |
| string `format` (date-time, email, uuid, …) | limited | ✓ (subset) | validate post-parse to be safe |

**The Python/TypeScript SDKs of both providers auto-strip unsupported keywords** from the schema they send
and re-apply them as client-side validation — so a Pydantic model with `Field(max_length=…)` still
"works," it's just enforced after generation, not during. Don't rely on that for security-critical bounds.

## Refusal & truncation

Enforcement does not cover a refused or cut-off response:

- **Refusal** — OpenAI populates `message.refusal` (and `.parsed` is `None`); Claude returns
  `stop_reason: "refusal"`. In both, `content` will not match the schema. Check for refusal first.
- **Truncation** — `finish_reason == "length"` (OpenAI) / `stop_reason == "max_tokens"` (Claude) means the
  JSON is incomplete despite strict mode. Raise `max_tokens` and retry; never parse a truncated body.
- **Citations conflict (Claude)** — `output_config.format` + document `citations: {enabled: true}` on the
  same request returns 400. Pick one.

Always: `if resp.stop_reason not in ("end_turn", "stop"): handle_incomplete()` before `json.loads`.
