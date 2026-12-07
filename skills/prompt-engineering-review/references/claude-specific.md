# Provider Mechanics — Claude vs OpenAI

The design patterns in `patterns.md` are universal. This file covers where the
*mechanics* differ by provider. **Ground anything version-sensitive** (model IDs,
structured-output syntax, prefill behavior, thinking) in the `claude-api` skill or
https://claude.com/docs — these change between releases; do not write from memory.

Current Claude models (as of this writing): **Opus 4.8** (`claude-opus-4-8`),
**Sonnet 5** (`claude-sonnet-5`), **Haiku 4.5** (`claude-haiku-4-5`).

## Structure: XML tags (Claude) vs markdown (both)

Claude is specifically tuned to respect **XML tags** as structural delimiters.
Prefer them over markdown headers when authoring for Claude:

```
<instructions>
Summarize the report for an executive audience.
</instructions>

<report>
{report_text}
</report>

<constraints>
- 3 bullets max
- No jargon
</constraints>
```

Tag names are free-form; pick descriptive ones (`<document>`, `<example>`,
`<user_query>`, `<rubric>`). You can nest and reference them ("using the rubric in
<rubric> tags…"). OpenAI models handle XML fine too, but markdown headers
(`## Task`, `## Data`) are equally idiomatic there — either works.

## System vs developer role

| | Durable instructions go in | Notes |
|---|---|---|
| **Claude** | `system` parameter (top-level, separate from `messages`) | Keep it stable and cacheable; don't interpolate per-request data |
| **OpenAI** | `developer` role message (renamed from `system`) | `system` still accepted as an alias on many models |

Both: put reusable rules in the system/developer slot, per-request task + data in
the user turn. See `patterns.md` § 7.

## Output-format enforcement

Prose instructions ("output only JSON") are a *request*. API-level enforcement is
a *guarantee* — prefer it whenever you parse the output.

**Claude — structured outputs:**
```python
response = client.messages.create(
    model="claude-opus-4-8",
    max_tokens=1024,
    output_config={"format": {"type": "json_schema", "schema": {
        "type": "object",
        "properties": {"name": {"type": "string"}, "plan": {"type": "string"}},
        "required": ["name", "plan"],
        "additionalProperties": False,
    }}},
    messages=[{"role": "user", "content": "Extract: Jane on the pro plan."}],
)
```
Note: the old top-level `output_format` parameter is **deprecated** — use
`output_config.format`. In the SDK, `client.messages.parse()` with a Pydantic/Zod
model validates automatically. Structured outputs are **incompatible with
citations** (returns 400).

**OpenAI — JSON mode / structured outputs:** `response_format={"type":
"json_schema", "json_schema": {...}}` guarantees schema-valid JSON;
`{"type": "json_object"}` guarantees valid JSON without a fixed schema.

Either way, still describe the schema in the prompt too — enforcement fixes
*validity*, the prompt fixes *which fields and what they mean*.

## Prefill — the big Claude difference

"Prefill" = seeding the assistant's reply by adding a trailing `assistant` message.
Classic uses: prefill `{` to force JSON, prefill `The answer is` to skip preamble.

**On all current Claude models this returns a 400.** Opus 4.6/4.7/4.8,
Sonnet 4.6/5, and Fable 5 reject a trailing assistant turn. Replacements:

| Prefill was doing | Do this on current Claude |
|---|---|
| Forcing JSON/schema | `output_config.format` (structured outputs) |
| Forcing a classification label | Tool with an enum field, or structured outputs |
| Skipping preamble | System instruction: "Respond directly, no preamble. Never start with 'Here is' or 'Sure'." |
| Continuing an interrupted reply | Move the continuation request into the user turn |

Prefill still works on **older** Claude models and on **OpenAI/other providers**.
So the pattern isn't dead — just don't reach for it on a current Claude model.
Always confirm against the `claude-api` skill, since the cutoff moves.

## Reasoning / chain-of-thought

- **Claude adaptive thinking**: set `thinking: {type: "adaptive"}` and the model
  decides when and how much to reason internally. `budget_tokens` is deprecated/
  removed on current models — don't use it. With adaptive thinking on, you usually
  **don't** need to hand-write "think step by step"; it can be redundant.
- **OpenAI reasoning models** reason internally too; explicit CoT prompting is
  often unnecessary and can conflict with the built-in reasoning.
- Reserve **explicit, prompt-authored CoT** (`<reasoning>` then `<answer>`) for
  when you need the reasoning *visible and parseable*, or when using a
  non-reasoning model.

## Long context placement

Both providers: large/stable content **first**, the question **last** (`patterns.md`
§ 8). Claude handles very long context (1M tokens on current models) — but
placement still matters for reliability and for prompt caching. Put a cache
breakpoint after the stable prefix; keep volatile content (the question,
timestamps) after it.

## Instruction literalness (current Claude)

Opus 4.8 / Sonnet 5 follow instructions **literally** and closely. Prompts written
for older models to *overcome* reluctance now **overtrigger**:

| Written for older models | Rewrite for current Claude |
|---|---|
| `CRITICAL: You MUST always use the search tool` | `Use the search tool when the answer needs current information` |
| `If in doubt, call the tool` | *(delete — it overtriggers)* |
| `NEVER under any circumstances…` (stacked) | State the rule once, plainly |

If a current Claude model overtriggers a behavior, the fix is almost always to
*soften* the language, not add more guardrails.

## Quick cross-provider cheat sheet

| Concern | Claude | OpenAI |
|---|---|---|
| Structure delimiter | XML tags (preferred) | markdown or XML |
| Durable instructions | `system` param | `developer` role |
| Guaranteed JSON | `output_config.format` | `response_format` json_schema |
| Prefill assistant turn | ❌ 400 on current models | ✅ supported |
| Built-in reasoning | adaptive thinking | reasoning models |
| Instruction style | plain, literal | plain |
