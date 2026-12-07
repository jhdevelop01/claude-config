---
name: llm-cost-latency-optimization
description: Cut the cost and latency of an LLM *application* — prompt caching, prompt diet / context compression, model routing and cascades (small model first), the batch API, streaming, output shortening, and parallel tool calls. Use whenever a Claude/OpenAI app is too expensive or too slow: token bills climbing, p95 latency or time-to-first-token too high, "which model should I use", "reduce token usage", "make the chatbot cheaper/faster", cache hit rate low, or choosing when to route to a cheaper model. Reach for this on any mention of cost optimization, latency, model routing, prompt caching, token reduction, cascade, batch API, or cost/latency tradeoff — even when the user just pastes a slow/expensive call and asks "can this be cheaper." This is APPLICATION-level optimization (routing, caching, prompt shape). NOT engine/serving tuning (vLLM batching, KV cache, GPU sizing) — hand off to llm-inference-serving. For instrumenting/measuring cost & latency in production, hand off to llmops-evaluation-tracing; for verifying that a shortened prompt still passes quality, hand off to prompt-evaluation-regression.
---

# LLM Cost & Latency Optimization

Make an LLM application cheaper and faster **without touching the serving engine**. The levers here are all application-side: what you send (prompt shape, caching), which model you send it to (routing, cascades), how you send it (batch vs streaming), and how much comes back (output length). Engine internals — batching, KV cache, GPU sizing — are a different job; see the boundary below.

Work in this order — **measure first, then pull the highest-impact lever, then re-measure**. Every change here trades something (a shortened prompt may lose quality; a cheaper model may lose accuracy; batch trades latency for cost), so a change you didn't measure is a change you can't defend.

## The boundary — what this skill does NOT cover

| Symptom / task | Where it belongs |
|---|---|
| Choosing/tuning vLLM, TGI, SGLang, Ollama; continuous batching; KV-cache/prefix-cache config; GPU/VRAM sizing; tokens/sec on your own hardware | **llm-inference-serving** (engine level) |
| Adding tracing/spans, per-call token+cost attribution, a latency dashboard, "which prompt burns the budget" | **llmops-evaluation-tracing** (measurement) |
| Proving a diet/route/model change didn't regress answer quality (eval set, LLM-judge, CI gate) | **prompt-evaluation-regression** (quality gate) |
| Speculative decoding *implementation*, quantization to go faster | **llm-inference-serving** |

This skill assumes you call a hosted API (Claude, OpenAI) or a serving endpoint someone else tuned. If you *own* the GPU and the bottleneck is tokens/sec, you're in the wrong skill.

## Step 0 — Measure before you optimize

You cannot optimize what you haven't attributed. Before changing anything, get three numbers per request path:

- **Cost** = `input_tokens × in_rate + output_tokens × out_rate` (and cache-read/write tokens separately — they bill differently, see `references/cost-levers.md`).
- **Latency** = **TTFT** (time-to-first-token, the number chat UX lives or dies on) and **total** wall-clock.
- **Volume/shape** = requests/min, and the split between a big shared prefix (cacheable) vs per-request tail (not).

If you don't already have these, stand up tracing first — hand off to **llmops-evaluation-tracing**. Guessing which lever matters wastes more than the instrumentation costs. A common surprise: the bill is dominated by a 10K-token system prompt resent on every turn (→ caching), not by output (→ model choice).

## Step 1 — Pick the lever that matches your bottleneck

Cost and latency are different problems with overlapping fixes. Diagnose first:

| Your bottleneck | Highest-impact levers (in order) | Reference |
|---|---|---|
| **Cost**, large repeated context (RAG corpus, system prompt, few-shot) | Prompt caching → prompt diet → batch (if async-tolerant) | `references/cost-levers.md` |
| **Cost**, high volume of varied simple requests | Model routing / cascade (small model first) → batch | `references/model-routing.md`, `references/cost-levers.md` |
| **Cost**, offline/non-interactive workload | Batch API (50% off) → caching → routing | `references/cost-levers.md` |
| **Latency (TTFT)**, chat UX feels slow | Streaming → prompt caching (cached prefix skips prefill) → shorter prompt | `references/latency-levers.md` |
| **Latency (total)**, long outputs or many tool calls | Cap/shorten output → parallel tool calls → smaller/faster model | `references/latency-levers.md` |
| **Both**, and you don't know the split | Go back to Step 0 and attribute — don't guess | llmops-evaluation-tracing |

Levers **compose**: cached corpus + batch + a cheap model on a RAG pipeline can bill at a few percent of the naive rate card. Stack them deliberately, but change one at a time so you can attribute the delta.

## Step 2 — Cost levers (summary; detail in `references/cost-levers.md`)

1. **Prompt caching — do this first for any repeated prefix.** Reuse the prefill of a stable prompt prefix (system prompt, tool defs, RAG context, few-shot block) across requests. Anthropic: cache reads bill at **~0.1×** input, writes at **1.25×** (5-min TTL) or **2×** (1-hour TTL) — break-even at 2 reads (5m) / 3 reads (1h). OpenAI: **automatic**, no code change, cached input discounted, ≥1024-token prefix. The invariant: **caching is a prefix match — any byte change anywhere in the prefix invalidates everything after it.** Freeze the prefix; put volatile content (timestamps, IDs, the user's question) last. For placement, the silent-invalidator audit, and per-model minimum-prefix thresholds, read `references/cost-levers.md`.
2. **Prompt diet — stop paying for tokens that don't change the answer.** Compress or drop context that isn't load-bearing: trim few-shot examples, summarize retrieved chunks before injection, cut boilerplate, retrieve fewer/better chunks. Cheapest token is the one you don't send. Validate the diet didn't hurt quality → **prompt-evaluation-regression**.
3. **Model routing / cascade — send easy work to a cheap model.** Try a small/cheap model first; escalate to the expensive one only when the cheap answer is low-confidence or fails a check. Anthropic Haiku 4.5 is `$1/$5` vs Opus `$5/$25` per MTok — a 5× swing. See `references/model-routing.md`.
4. **Batch API — 50% off for anything async-tolerant.** Both Anthropic and OpenAI bill batch at **50%** of sync rates with a ≤24h SLA (most finish in ~1h). Perfect for evals, enrichment, nightly jobs. Stacks with caching. Detail in `references/cost-levers.md`.

## Step 3 — Latency levers (summary; detail in `references/latency-levers.md`)

1. **Stream** — biggest perceived-latency win for any UI. First token in ~hundreds of ms instead of waiting for the whole completion; TTFT becomes your latency metric.
2. **Prompt caching cuts latency too** — a cached prefix skips prefill, so TTFT drops (OpenAI cites up to ~80% latency reduction on cache hits). The cost lever and the latency lever are the same action.
3. **Shorten the output** — output tokens are generated serially and dominate total latency. Cap `max_tokens`, ask for terse answers / structured output, stop over-generation.
4. **Parallel tool calls** — issue independent tool calls in one turn and execute concurrently instead of a serial round-trip per tool.
5. **Smaller model / lower effort** — a faster tier (Haiku) or a lower `effort` setting cuts both generation time and cost when the task tolerates it.
6. **Speculative decoding** — a real latency win, but it's an **engine** feature. Concept summary in `references/latency-levers.md`; implementation → **llm-inference-serving**.

## Step 4 — Re-measure and guard

- Re-run the Step 0 numbers on the changed path. A lever that didn't move the number you targeted is either misapplied or the wrong lever — revert and reconsider.
- Any change that could alter answers (diet, routing, cheaper model) needs a **quality gate**, or you're trading a bill for silent regressions → **prompt-evaluation-regression**.
- Wire cost/latency into ongoing monitoring so a regression (a cache-invalidating prompt edit, a routing threshold drifting) is caught → **llmops-evaluation-tracing**.

## References

- `references/cost-levers.md` — prompt caching (economics, prefix invariant, placement, per-model min thresholds, verification), prompt diet / context compression, batch API mechanics, and how the levers stack. Read when the bottleneck is cost.
- `references/latency-levers.md` — streaming, output shortening, parallel tool calls, effort/model tier, speculative-decoding overview, and a TTFT-vs-total checklist. Read when the bottleneck is latency.
- `references/model-routing.md` — difficulty-based routing, cascade patterns, RouteLLM and router types, quality-vs-cost measurement, and thresholds/fallbacks. Read when choosing which model handles which request.
