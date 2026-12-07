# Constrained Decoding — OSS / Local

When you host the model, you can mask logits to grammar-legal tokens each step. Invalid output is
*unsamplable* — a stronger guarantee than any hosted `response_format`, with full JSON Schema / regex / CFG
support and no strict-mode subset. **These libraries move fast; confirm the current API with context7
(`resolve-library-id` → `query-docs`) before writing production code — Outlines in particular rewrote its
API in v1.**

## TOC
- [How it works (why the guarantee is total)](#how-it-works)
- [Picking a library](#picking-a-library)
- [Outlines (v1)](#outlines-v1)
- [xgrammar](#xgrammar)
- [lm-format-enforcer](#lm-format-enforcer)
- [Guidance](#guidance)
- [The production path — serving engines](#the-production-path--serving-engines)
- [Cost model & pitfalls](#cost-model--pitfalls)

---

## How it works

At each decode step the model produces a logit per vocab token. A constrained-decoding backend compiles
your schema/regex/grammar into a state machine (FSM for regex, pushdown automaton for CFG), tracks the
current state given tokens generated so far, and sets the logit of every token that would violate the
grammar to `-inf` before sampling. The model literally cannot emit a token that breaks the structure.
Because the mask is applied *during* generation, there's zero retry loop — unlike a "generate then
validate then re-prompt" pattern.

## Picking a library

| Library | Reach for it when | Accepts | Notes |
|---|---|---|---|
| **Outlines** | Local `transformers` scripts; Pydantic-first ergonomics | Pydantic, JSON Schema, regex, CFG, `Literal`, `int`/`str`, union, function-sig | Cleanest one-liner API |
| **xgrammar** | Max throughput; you're on vLLM/SGLang/TRT-LLM | JSON Schema, regex, EBNF grammar | The *default* backend in those engines — you rarely call it directly |
| **lm-format-enforcer** | Char-level parsing; batched HF/vLLM pipelines; you want two clear parser classes | `JsonSchemaParser`, `RegexParser` | Integrates as a `LogitsProcessor` |
| **Guidance** | You want to interleave prompt text, control flow, and constrained gen in one program | `gen`, `select`, regex, CFG, Pydantic | A programming model, not just a schema arg |

xgrammar is an implementation detail of most serving stacks; Outlines/LMFE/Guidance are what you write
against directly for local/library use.

---

## Outlines (v1)

Create a model with a `from_*` factory, then **call the model with `(prompt, output_type)`**. The old v0
`outlines.generate.json(...)` API is gone.

```python
import outlines
from transformers import AutoModelForCausalLM, AutoTokenizer
from pydantic import BaseModel
from typing import Literal

class Review(BaseModel):
    sentiment: Literal["positive", "negative", "neutral"]
    score: int
    summary: str

model = outlines.from_transformers(
    AutoModelForCausalLM.from_pretrained("microsoft/Phi-3-mini-4k-instruct"),
    AutoTokenizer.from_pretrained("microsoft/Phi-3-mini-4k-instruct"),
)

review = model("Review: 'Fast shipping, product broke in a week.'", Review, max_new_tokens=200)
#  → typed Review instance; structurally guaranteed

# Other output types on the same model object:
label = model(prompt, Literal["spam", "ham"])          # classification, no invalid label possible
n     = model(prompt, int)                              # digits only
phone = model(prompt, outlines.types.Regex(r"\d{3}-\d{3}-\d{4}"))  # regex
```

Reuse the same `model` across calls — the automaton index is compiled per output-type and cached, so the
first call with a given schema pays a one-time cost. Backends: `outlines.from_vllm(...)`,
`outlines.from_openai(...)` (structured only where the provider itself supports it).

## xgrammar

Direct use is a logits-processor you attach to a HF `generate` loop; you compile a grammar from a JSON
schema and mask with it:

```python
import xgrammar as xgr
from transformers import AutoModelForCausalLM, AutoTokenizer

tok = AutoTokenizer.from_pretrained(model_id)
tok_info = xgr.TokenizerInfo.from_huggingface(tok, vocab_size=config.vocab_size)
compiler = xgr.GrammarCompiler(tok_info)
compiled = compiler.compile_json_schema(Review)      # or .compile_regex / .compile_grammar (EBNF)

# xgr.contrib.hf.LogitsProcessor(compiled) plugs into model.generate(logits_processor=[...])
```

In practice you almost never write this — you pass the schema to vLLM/SGLang and it drives xgrammar for
you (see the serving path). Reach for the direct API only for a custom decode loop.

## lm-format-enforcer

Two parser classes — `JsonSchemaParser` and `RegexParser` — bridged to your generation loop via a
`LogitsProcessor`. Works with transformers, vLLM, and others.

```python
from lmformatenforcer import JsonSchemaParser
from lmformatenforcer.integrations.transformers import build_transformers_prefix_allowed_tokens_fn

parser = JsonSchemaParser(Review.model_json_schema())
prefix_fn = build_transformers_prefix_allowed_tokens_fn(tokenizer, parser)

out = model.generate(**inputs, prefix_allowed_tokens_fn=prefix_fn, max_new_tokens=200)
```

`RegexParser(r"...")` is the drop-in for regex-shaped output. It allows optional whitespace between JSON
tokens by default, so it tolerates the model's natural spacing better than a rigid grammar.

## Guidance

A control-flow-plus-generation programming model. You write a program that interleaves fixed text and
constrained `gen`/`select` calls; the library enforces each constrained span:

```python
from guidance import models, gen, select

lm = models.Transformers("microsoft/Phi-3-mini-4k-instruct")
lm += "Classify sentiment.\n"
lm += "Sentiment: " + select(["positive", "negative", "neutral"], name="sentiment")
lm += "\nScore (0-10): " + gen("score", regex=r"\d{1,2}")
# lm["sentiment"], lm["score"] are captured, each guaranteed in-grammar
```

Use Guidance when the *shape of the interaction* (multi-field forms, branching, tool-call scaffolds)
matters as much as the schema — it's the most expressive but the most code.

---

## The production path — serving engines

You almost never ship a raw library call. You run an inference server and pass the schema per request; the
engine (xgrammar under the hood) enforces it:

**vLLM — native structured-output params:**
```python
from vllm import LLM, SamplingParams
from vllm.sampling_params import GuidedDecodingParams

llm = LLM(model="microsoft/Phi-3-mini-4k-instruct")
gd  = GuidedDecodingParams(json=Review.model_json_schema())     # also: regex=, choice=, grammar=
out = llm.generate("Review: ...", SamplingParams(guided_decoding=gd, max_tokens=200))
```

⚠️ **API renamed in recent vLLM (≈v0.10+):** `guided_decoding`/`GuidedDecodingParams` → `structured_outputs`/
`StructuredOutputsParams` (and the `--guided-decoding-backend` flag → `--structured-outputs-config`). The
old names still work in many builds but are deprecated — check your installed vLLM version and prefer the
`structured_outputs=StructuredOutputsParams(json=...)` form on new deployments.

**vLLM / any OpenAI-compatible endpoint — hit it exactly like OpenAI:** vLLM, SGLang, and TGI serve an
OpenAI-shaped API, so you send the *same* `response_format={"type":"json_schema", ...}` shown in
`provider-structured-outputs.md` — it's transparently backed by xgrammar. This is the cleanest deploy:
your app code is provider-agnostic, the guarantee is constrained-decoding-grade.

```python
client = OpenAI(base_url="http://localhost:8000/v1", api_key="none")
client.chat.completions.create(model=..., messages=[...],
    response_format={"type": "json_schema", "json_schema": {...}})   # enforced by the local engine
```

`--guided-decoding-backend xgrammar` is vLLM's default; `outlines` and `lm-format-enforcer` are selectable
alternatives if a schema feature one backend rejects is supported by another.

## Cost model & pitfalls

- **Per-schema compile, not per-request.** The automaton/index build is amortized across all requests with
  the same schema — keep schemas stable and reuse the model object. A fresh schema every request pays the
  compile each time.
- **CFG/grammar > JSON Schema > regex in compile cost.** Deep recursive grammars can be slow to compile;
  bound recursion depth.
- **Whitespace rigidity.** Some backends forbid newlines/indentation inside JSON by default (Outlines'
  `whitespace_pattern`), which can fight a model trained to pretty-print. Loosen the pattern if generation
  stalls or degrades.
- **Constraint ≠ good content.** The masked model still chooses *among* legal tokens — a bad schema (object
  before reasoning, starved enum) produces valid-but-poor output. Same failure modes as SKILL.md; the
  reasoning-field fix applies here too.
- **Vocab/tokenizer mismatch.** The backend must be built from the *exact* tokenizer the model uses, or the
  mask targets the wrong token ids and output corrupts. Always derive `TokenizerInfo`/parser from the
  served model's own tokenizer.
