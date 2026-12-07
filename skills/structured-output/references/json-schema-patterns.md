# JSON Schema Patterns for Structured Output

Patterns that survive strict enforcement and produce high-quality output — not a JSON Schema tutorial.
Every rule here is one someone learns by shipping a broken schema first.

## TOC
- [The required-everything + nullable-union idiom](#the-required-everything--nullable-union-idiom)
- [enum / const for closed sets](#enum--const-for-closed-sets)
- [The reasoning-field CoT trick](#the-reasoning-field-cot-trick)
- [Keep it flat and minimal](#keep-it-flat-and-minimal)
- [Constraints strict mode drops — enforce post-parse](#constraints-strict-mode-drops--enforce-post-parse)
- [Post-parse validation rubric](#post-parse-validation-rubric)
- [Schema smells checklist](#schema-smells-checklist)

---

## The required-everything + nullable-union idiom

Strict modes (OpenAI, Claude) demand `additionalProperties: false` and **every** property in `required`.
There is no "optional field." Model optionality as a required property whose type union includes `null`:

```jsonc
{
  "type": "object",
  "properties": {
    "name":        {"type": "string"},
    "middle_name": {"type": ["string", "null"]},   // "optional" → required + nullable
    "age":         {"type": ["integer", "null"]}
  },
  "required": ["name", "middle_name", "age"],       // ALL of them, including nullable ones
  "additionalProperties": false
}
```

In Pydantic, `middle_name: str | None = None` generates exactly this. The model emits `"middle_name": null`
when absent — your code treats `null` as "not provided." Omit a field from `required` and strict mode
rejects the schema (OpenAI) or the SDK strips it and you lose the guarantee.

## enum / const for closed sets

Any field with a fixed set of legal values must be an `enum` — this turns a guess into a pick and makes an
out-of-set value *unrepresentable* under enforcement:

```jsonc
"status":   {"type": "string", "enum": ["open", "pending", "closed"]},
"priority": {"type": "integer", "enum": [1, 2, 3, 4]},
"kind":     {"const": "invoice"}                    // single fixed value
```

**Enum starvation** is the failure: if the real value isn't listed, the model is *forced* to pick a wrong
one — it cannot say "none of these." Defenses: add an `"other"` member, or pair the enum with a nullable
free-text field the model fills when nothing matches.

## The reasoning-field CoT trick

Forcing a JSON object *first* denies the model a scratchpad and measurably lowers answer quality on
anything requiring reasoning. Put the reasoning *inside the schema, before the answer* so the constrained
decode still lets the model "think" — field order in the object is the generation order:

```jsonc
{
  "type": "object",
  "properties": {
    "reasoning": {"type": "string"},                // generated FIRST — this is the CoT
    "category":  {"type": "string", "enum": ["bug", "feature", "question"]},
    "confidence":{"type": "number"}                 // decided AFTER reasoning
  },
  "required": ["reasoning", "category", "confidence"],
  "additionalProperties": false
}
```

Order context-setting/analysis fields before decision fields. If you don't want reasoning in the final
payload, either strip it after parsing, or do a two-call pattern: unconstrained prose reasoning, then a
second constrained call that extracts the structured answer.

## Keep it flat and minimal

Malformed-call and hallucinated-field rates rise with schema depth and width.

- **Flatten** nested objects where you can — `address_city` beats `address: {city: …}` for a 2-field
  address. Deep nesting also risks the recursion limit (strict modes reject self-`$ref`).
- **Require only what the consumer reads.** Every field you add is a field the model must fill, often by
  fabricating. A 6-field schema the downstream code uses beats a 25-field "complete" one.
- **No open `additionalProperties: true` objects.** They're where models dump hallucinated structure —
  and strict mode forbids them anyway. If you truly need arbitrary keys, use a typed array of
  `{key, value}` pairs instead.

## Constraints strict mode drops — enforce post-parse

These JSON Schema keywords are **not** honored during strict generation (silently dropped or rejected).
The value can be structurally valid and still violate them, so re-check after parsing:

| Dropped keyword | Example bad output that passes generation | Post-parse guard |
|---|---|---|
| `minLength`/`maxLength` | `"name": ""` | Pydantic `min_length`/`max_length` |
| `pattern` | `"email": "n/a"` | `EmailStr` / regex validator |
| `minimum`/`maximum` | `"age": -1`, `"pct": 150` | `Field(ge=0, le=100)` |
| `minItems`/`maxItems` | `"tags": []` when ≥1 required | `min_length` on the list |
| `format: date` | `"date": "someday"` | parse with `datetime.strptime` |

## Post-parse validation rubric

Enforcement gives you a parseable object; it does not give you a *correct* one. Always land the output in a
typed model with real validators:

```python
from pydantic import BaseModel, Field, field_validator
from datetime import date

class Ticket(BaseModel):
    reasoning: str
    category: Literal["bug", "feature", "question"]
    priority: int = Field(ge=1, le=4)               # range strict mode ignored
    due: date | None = None                         # format strict mode ignored
    tags: list[str] = Field(min_length=1)           # non-empty

    @field_validator("tags")
    @classmethod
    def no_blanks(cls, v: list[str]) -> list[str]:
        cleaned = [t.strip() for t in v if t.strip()]
        if not cleaned:
            raise ValueError("tags must contain a non-blank entry")
        return cleaned

ticket = Ticket.model_validate_json(raw_text)       # raises on semantic violation → retry/repair
```

On a validation failure: log the raw output, and either retry the call (transient) or feed the validation
error back to the model as a repair prompt (systematic). Do **not** silently coerce — that ships wrong data.

## Schema smells checklist

- [ ] Every object has `additionalProperties: false`
- [ ] Every property is in `required`; optional fields are `["T", "null"]` unions
- [ ] Every closed-set field is an `enum`; enums have an `"other"`/free-text escape where the set may be incomplete
- [ ] A `reasoning`/analysis field precedes decision fields (or reasoning is a separate call)
- [ ] No object is deeper than ~3 levels; no recursive `$ref`
- [ ] Only fields the consumer actually reads are present
- [ ] Range/length/pattern/format constraints are enforced in a post-parse validator, not trusted to the schema
- [ ] `stop_reason`/`finish_reason`/`refusal` checked before parsing
