---
name: structured-output
description: >-
  Make an LLM emit machine-parseable output that a program can consume without regex-scraping prose.
  Use when you need JSON that always parses, a fixed enum/label, a schema-conformant object, or any
  format a downstream system depends on — and when deciding between prose "reply in JSON" instructions,
  provider-enforced structured outputs (OpenAI response_format json_schema, Claude output_config.format,
  strict tool schemas), and local/OSS constrained decoding (Outlines, Guidance, lm-format-enforcer,
  xgrammar). Reach for this on any mention of "structured output", "JSON mode", "JSON schema",
  "response_format", "guaranteed JSON", "constrained decoding", "grammar-constrained", "the model
  returns invalid JSON", "force a schema", or "parse the model output". This is OUTPUT SHAPING — for the
  argument schema of a tool the model CALLS, hand off to tool-calling-mcp-design; for wording the prompt
  that surrounds the schema, hand off to prompt-engineering-review.
---

# Structured Output

A program cannot act on prose. The moment another system parses a model's output — a database write, an
API call, a UI render, a downstream classifier — you need the shape *guaranteed*, not *hoped for*.
"Respond in JSON" in the prompt gets you valid JSON ~95% of the time; the other 5% (a stray ` ```json `
fence, a trailing comment, a truncated brace, an extra prose sentence) is a production incident that
`json.loads` turns into a stack trace.

Structured output is the discipline of removing that 5%. Three enforcement levels exist, and picking the
right one is the whole game:

| Level | Mechanism | Guarantee | Cost |
|---|---|---|---|
| **Prose instruction** | "Reply with JSON matching …" in the prompt | None — best-effort | Free, works with any model |
| **Provider-enforced** | `response_format` / `output_config.format` / `strict` tool | Valid against schema (barring refusal/truncation) | Hosted-model-only; schema-subset limits |
| **Constrained decoding** | Mask logits to grammar-legal tokens each step (Outlines, xgrammar, …) | 100% structural — invalid tokens are *unsamplable* | You run the model; per-request compile/index |

**Default to provider-enforced when you call a hosted API; use constrained decoding when you host the
model yourself.** Reach for a prose instruction only as a fallback on models that support nothing else.

This SKILL is the decision layer. The exact API calls live in `references/` — read the pointer, then the
file.

---

## The decision in one pass

```
Do you control the inference server (vLLM / TGI / SGLang / local transformers)?
├── YES → constrained decoding. 100% structural guarantee, no schema-subset compromises,
│         works on any open model. → references/constrained-decoding-oss.md
└── NO (calling OpenAI / Anthropic / Google / …)
    ├── The output IS the answer (extraction, classification, a JSON payload)
    │     → provider structured outputs (response_format / output_config.format)
    │       → references/provider-structured-outputs.md
    └── The output is ARGUMENTS to a function the model decides to call
          → strict tool schema — this is tool DESIGN, hand off to tool-calling-mcp-design
```

Two traps this tree defends against:

- **Don't hand-roll constrained decoding against a hosted API you don't control** — you can't touch its
  logits. Use its native `response_format` instead.
- **Don't confuse "the model returns a structured answer" with "the model calls a tool."** A `strict`
  tool constrains the *arguments* the model sends to your function; `response_format` constrains the
  *reply* the model sends to the user. Same JSON-schema machinery, different slot. Getting them backwards
  produces a model that narrates a tool call in prose or emits a bare object where the harness expected a
  tool invocation.

---

## Provider-enforced — the shape that matters

Full per-provider code in `references/provider-structured-outputs.md`. The two you'll hit most, minimal:

**OpenAI** — `response_format` with a named `json_schema`, `strict: true`:

```python
resp = client.chat.completions.create(
    model="gpt-4o-2024-08-06",
    messages=[{"role": "user", "content": "Extract the contact info."}],
    response_format={
        "type": "json_schema",
        "json_schema": {
            "name": "contact",
            "strict": True,
            "schema": {
                "type": "object",
                "properties": {
                    "name":  {"type": "string"},
                    "email": {"type": "string"},
                    "plan":  {"type": "string", "enum": ["free", "pro", "enterprise"]},
                },
                "required": ["name", "email", "plan"],
                "additionalProperties": False,
            },
        },
    },
)
data = json.loads(resp.choices[0].message.content)   # guaranteed to parse
```

**Claude** — `output_config.format` (⚠️ **not** the deprecated top-level `output_format`):

```python
resp = client.messages.create(
    model="claude-opus-4-8", max_tokens=1024,
    messages=[{"role": "user", "content": "Extract the contact info."}],
    output_config={"format": {"type": "json_schema", "schema": { ...same schema... }}},
)
data = json.loads(next(b.text for b in resp.content if b.type == "text"))
```

**Prefer the SDK parse helpers** — they generate the schema from a Pydantic/Zod model *and* validate the
response for you, so you never hand-write the JSON Schema or call `json.loads`:

```python
# OpenAI
completion = client.beta.chat.completions.parse(model="gpt-4o-2024-08-06",
    messages=[...], response_format=Contact)          # Contact is a Pydantic model
contact = completion.choices[0].message.parsed        # typed Contact instance

# Claude
resp = client.messages.parse(model="claude-opus-4-8", max_tokens=1024,
    messages=[...], output_format=Contact)
contact = resp.parsed_output                          # typed Contact instance
```

⚠️ **Two different `output_format`s — don't conflate them.** The `output_format=Contact` kwarg above is
an **SDK parse-helper argument** (it takes a Pydantic/Zod model and is *encouraged*). It is *not* the
**deprecated REST body parameter** `output_format` warned against earlier — that raw wire field is
superseded by `output_config.format`. The helper builds the current `output_config.format` payload for you
under the hood. The `messages.parse` / `parsed_output` symbols are **new (beta)** and their exact names
shift between SDK versions — confirm against your installed SDK (see `claude-api` skill) before shipping.

The non-negotiable schema rules for *strict* modes (both providers): every object needs
`additionalProperties: false`, and **every property must be listed in `required`** — there is no
"optional field." Model an optional field as a required union with `null` (`{"type": ["string",
"null"]}`). This trips up everyone once. Details + the full unsupported-keyword list per provider:
`references/provider-structured-outputs.md`.

---

## Constrained decoding — when you host the model

You mask the logits so only grammar-legal tokens are samplable. Invalid output is *impossible*, not
merely improbable — a stronger guarantee than any hosted `response_format`, and it accepts full JSON
Schema, regex, and context-free grammars without the strict-mode subset. Four libraries dominate; pick by
where you run:

| Library | Best for | Accepts |
|---|---|---|
| **Outlines** | Local `transformers`, one-liner ergonomics, Pydantic-first | Pydantic, JSON Schema, regex, CFG, `Literal`, `int`/`str` |
| **xgrammar** | Throughput — the default backend in vLLM/SGLang/TensorRT-LLM | JSON Schema, regex, EBNF grammar |
| **lm-format-enforcer** | Char-level parsing, batched HF/vLLM pipelines | `JsonSchemaParser`, `RegexParser` |
| **Guidance** | Interleaving control flow + generation in one program | `gen`, `select`, regex, CFG, Pydantic |

Outlines v1, minimal:

```python
import outlines
from transformers import AutoModelForCausalLM, AutoTokenizer

model = outlines.from_transformers(
    AutoModelForCausalLM.from_pretrained("microsoft/Phi-3-mini-4k-instruct"),
    AutoTokenizer.from_pretrained("microsoft/Phi-3-mini-4k-instruct"),
)
contact = model("Extract the contact info.", Contact)   # Contact = Pydantic model → typed instance
```

**In production you rarely call these libraries directly** — you pass a schema to your serving engine and
it drives xgrammar under the hood (vLLM `guided_json=`, or an OpenAI-compatible `response_format` against
your own endpoint). Full per-library API + the vLLM/serving path: `references/constrained-decoding-oss.md`.

---

## Failure modes (and the fix)

Enforcement guarantees *shape*, never *quality*. The characteristic failures:

- **Over-constraining tanks quality.** A grammar that forces the model down a narrow path can wreck the
  content it produces — the classic case is forcing a JSON *object first*, which denies the model a
  chain-of-thought scratchpad. **Fix:** add a `reasoning` string field *before* the answer fields so the
  schema itself carries the CoT, or let the model think in prose then extract with a second constrained
  call. Order fields so context-setting ones precede decisions.
- **Schema over-design.** Deeply nested objects, 30-field schemas, and free-form `additionalProperties`
  raise malformed-call and hallucinated-field rates. **Fix:** flatten; require only what the consumer
  reads; `enum` every closed set so the model picks instead of inventing.
- **Refusal / truncation still break the shape.** A safety refusal or a `max_tokens` cutoff yields output
  that does *not* match the schema even under strict mode. **Fix:** check `stop_reason`/`finish_reason`
  before parsing; never assume enforcement implies a complete, non-refused response.
- **`enum` starvation.** If the true value isn't in your enum, the model is forced to pick a wrong one.
  **Fix:** include an `"other"` member, or a companion free-text field.
- **Silent semantic drift.** Structurally valid, semantically wrong (`email: "n/a"`, `age: -1`). Schema
  can't catch it. **Fix:** validate with real business rules after parsing (below).

---

## Always validate after parsing

Structural validity ≠ correctness. Parse into a typed model with runtime validators and let it raise:

```python
from pydantic import BaseModel, EmailStr, field_validator

class Contact(BaseModel):
    name: str
    email: EmailStr                              # rejects "n/a"
    plan: Literal["free", "pro", "enterprise"]   # rejects anything off-list

    @field_validator("name")
    @classmethod
    def non_empty(cls, v: str) -> str:
        if not v.strip():
            raise ValueError("name must be non-empty")
        return v
```

Enforcement handles the JSON grammar; Pydantic/Zod handles the *meaning*. Use both — enforcement without
validation ships plausible-but-wrong data; validation without enforcement ships parse errors.

---

## Handoffs

- **Argument schema for a tool the model calls** (`strict` tool `input_schema`, `enum` for closed sets,
  `additionalProperties: false`, one-tool-per-action vs search+execute) → **tool-calling-mcp-design**.
- **The prompt around the schema** — where to place the instruction, few-shot examples of the target
  shape, why the model ignores the format, prefill vs. schema → **prompt-engineering-review**.

## References

- `references/provider-structured-outputs.md` — OpenAI `response_format` (Chat + Responses), Claude
  `output_config.format` + `messages.parse` + strict tools, Gemini `responseSchema`, the SDK parse
  helpers, and the per-provider unsupported-JSON-Schema-keyword tables.
- `references/constrained-decoding-oss.md` — Outlines v1, xgrammar, lm-format-enforcer, Guidance: exact
  APIs, the serving-engine path (vLLM `guided_json` / OpenAI-compatible endpoints), and how to pick.
- `references/json-schema-patterns.md` — schema-authoring patterns that survive strict mode: the
  required-everything + nullable-union idiom, `enum`/`const`, the reasoning-field CoT trick, nesting
  limits, and the post-parse validation rubric.
