# Latency Levers

Detail for SKILL.md Step 3. Latency has two metrics — **TTFT** (time-to-first-token) and **total** wall-clock — and different levers move each. Diagnose which one hurts before you optimize.

## Two metrics, two problems

- **TTFT** = time until the first token appears. Dominated by **prefill** (processing the input) + queue time. This is the number a chat user *feels* as "slowness." Fixes: streaming, prompt caching, shorter input.
- **Total** = TTFT + generation time. Generation is **serial** — one token at a time — so it's dominated by **output length**. Fixes: shorter output, faster/smaller model, parallelizing anything parallelizable.

A request can have great TTFT and terrible total (long output) or vice versa (huge uncached prompt, short answer). Measure both; optimize the one that's out of budget.

## Table of contents
- [1. Stream](#1-stream)
- [2. Caching cuts TTFT](#2-caching-cuts-ttft)
- [3. Shorten the output](#3-shorten-the-output)
- [4. Parallel tool calls](#4-parallel-tool-calls)
- [5. Smaller model / lower effort](#5-smaller-model--lower-effort)
- [6. Speculative decoding (engine-level — overview only)](#6-speculative-decoding-engine-level--overview-only)
- [TTFT-vs-total checklist](#ttft-vs-total-checklist)

---

## 1. Stream

**The biggest perceived-latency win, and usually the cheapest to add.** Instead of blocking until the full completion is generated, render tokens as they arrive. The user sees output in ~hundreds of ms; total time is unchanged but *perceived* latency collapses. After this, TTFT — not total — is your latency SLO.

```python
with client.messages.stream(model="claude-opus-4-8", max_tokens=1024,
                            messages=[{"role": "user", "content": q}]) as stream:
    for text in stream.text_stream:
        emit(text)                      # render immediately
    final = stream.get_final_message()  # full object when you need usage/stop_reason
```

Streaming is also **required** for large `max_tokens` (>~16K) on the Anthropic SDKs — a non-streaming request that long can hit the HTTP timeout. Use `.get_final_message()` / `.finalMessage()` for the assembled result.

## 2. Caching cuts TTFT

A cached prefix skips prefill, so **TTFT drops on a cache hit** — OpenAI cites up to ~80% latency reduction on cached requests. This is the same action as the cost lever (`references/cost-levers.md` §1): one change, two wins. If TTFT is your problem and you have a large repeated prefix, caching is often the highest-leverage fix *and* it's free-to-negative on cost.

## 3. Shorten the output

Because generation is serial, **output length is the dominant term in total latency.** Every token you don't generate is time saved. Levers:

- **Cap `max_tokens`** to the real ceiling the task needs — not a lazy 4096. (But don't cap so low it truncates mid-answer and forces a retry — that's slower.)
- **Ask for terse output.** "Answer in one sentence." "Return only the JSON." Recent models calibrate length to perceived task complexity; an explicit brevity instruction shortens both time and cost.
- **Use structured output** to stop the model from wrapping the answer in prose. A schema-constrained object is shorter than "Here's the JSON you asked for: …". (→ **structured-output** skill.)
- **Lower `effort`** (Anthropic `output_config.effort`) — lower effort means fewer thinking tokens and terser responses.

## 4. Parallel tool calls

If a turn needs three independent tool results (read profile, look up orders, check inventory), a serial loop is three model round-trips. Instead, let the model emit all independent `tool_use` blocks in **one** response, execute them **concurrently** on your side, and return all `tool_result` blocks in a **single** user message. Cuts N sequential round-trips to one.

- Parallel tool use is on by default on Claude — don't split the results across multiple user messages (that silently trains the model to stop parallelizing).
- For long dependent chains where intermediate results are large, **programmatic tool calling** (the model writes a script that calls tools in the code sandbox, only the final result returns to context) cuts both latency and token cost — see the **claude-api** / **tool-calling-mcp-design** skills.

## 5. Smaller model / lower effort

A smaller model generates tokens faster *and* costs less — the cleanest cost+latency co-win when the task tolerates it. Claude Haiku 4.5 (`$1/$5`) is materially faster than Opus (`$5/$25`). Don't blanket-swap — route by difficulty so quality-sensitive requests still hit the strong model (`references/model-routing.md`). Lowering `effort` on the same model is a softer version of the same lever.

Anthropic also offers a **fast mode** (Opus 4.8/4.7, research preview) — up to ~2.5× higher output tokens/sec at premium pricing, via `speed: "fast"` + the `fast-mode-2026-02-01` beta. Use when you need Opus quality at lower latency and can pay for it; details in the **claude-api** skill.

## 6. Speculative decoding (engine-level — overview only)

Speculative decoding uses a small "draft" model to propose several tokens that the large model verifies in one forward pass — the large model emits multiple tokens per step, cutting per-token latency with no quality loss (verification guarantees identical output to the large model alone). It's a real latency win, **but it's an inference-engine feature**, not an application knob: you configure it on vLLM/TGI or get it from a hosted endpoint that already runs it. You cannot enable it from the Messages API. If you own the serving stack and want it → hand off to **llm-inference-serving**.

---

## TTFT-vs-total checklist

| If the slow part is… | Pull these | Skip these |
|---|---|---|
| **TTFT** (first token slow) | Stream; cache the prefix; shorten the *input*; check for queueing/rate-limit backoff | Output caps won't help — prefill is the bottleneck |
| **Total** (long generation) | Cap/shorten output; structured output; lower effort; smaller/faster model; parallel tool calls | More caching won't help — you're generation-bound |
| **Tail (p95/p99) only** | Rate-limit retries with backoff; capacity/queue at the endpoint; confirm cache-hit rate is stable | Don't re-tune the median path — chase the tail's cause |

Measure TTFT and total separately (→ **llmops-evaluation-tracing**); a single "latency" average hides which of these two problems you actually have.

Sources: [OpenAI prompt caching — up to ~80% latency reduction on hits](https://developers.openai.com/api/docs/guides/prompt-caching) · streaming/fast-mode/parallel-tool-use mechanics grounded via the bundled **claude-api** skill.
