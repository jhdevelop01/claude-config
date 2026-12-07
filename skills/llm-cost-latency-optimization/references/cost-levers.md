# Cost Levers

Detail for SKILL.md Step 2. Four levers, roughly in order of impact for a repeated-context workload: **prompt caching → prompt diet → model routing → batch**. Routing has its own file (`model-routing.md`); this file covers caching, diet, and batch, plus how they stack.

## Table of contents
- [1. Prompt caching](#1-prompt-caching)
- [2. Prompt diet / context compression](#2-prompt-diet--context-compression)
- [3. Batch API](#3-batch-api)
- [4. Stacking the levers](#4-stacking-the-levers)

---

## 1. Prompt caching

The single highest-impact cost lever whenever any prefix repeats across requests: a shared system prompt, tool definitions, a RAG corpus, or a few-shot block. You pay to prefill it **once** and reuse the cached prefill on later requests.

### The one invariant

**Caching is a prefix match. Any byte change anywhere in the prefix invalidates the cache from that byte onward.** The cache key is the exact bytes up to each breakpoint. A timestamp in the system prompt header, a reordered JSON key, a per-request UUID, one added tool — any of these silently kills the cache for everything after it. Design rule: **stable content first, volatile content (timestamps, IDs, the user's question) last.**

### Anthropic — economics (grounded via the claude-api skill)

| Token class | Bills at | Field on `usage` |
|---|---|---|
| Cache **read** (served from cache) | **~0.1×** base input | `cache_read_input_tokens` |
| Cache **write**, 5-min TTL | **1.25×** base input | `cache_creation_input_tokens` |
| Cache **write**, 1-hour TTL | **2×** base input | `cache_creation_input_tokens` |
| Uncached input | 1× | `input_tokens` |

**Break-even:** 5-min TTL pays off at **2 reads** (`1.25× write + 0.1× read` = 1.35× vs 2× uncached); 1-hour TTL needs **3 reads** (`2× + 0.2×` = 2.2× vs 3×). Use 1-hour TTL only for bursty traffic with gaps longer than 5 minutes.

**It's opt-in.** Add `cache_control` to the last block of the stable prefix, or use top-level automatic caching (caches the last cacheable block):

```python
response = client.messages.create(
    model="claude-opus-4-8",
    max_tokens=1024,
    system=[{
        "type": "text",
        "text": LARGE_STABLE_CONTEXT,          # frozen — no dates, no IDs
        "cache_control": {"type": "ephemeral"} # 5-min TTL; add "ttl": "1h" for 1 hour
    }],
    messages=[{"role": "user", "content": user_question}],  # volatile → after the breakpoint
)
```

**Minimum cacheable prefix (per-model — below this it silently won't cache, `cache_creation_input_tokens: 0`, no error):**

| Model | Minimum |
|---|---:|
| Opus 4.8 / 4.7 / 4.6 / 4.5, Haiku 4.5 | 4096 tokens |
| Fable 5, Sonnet 4.6 | 2048 tokens |
| Sonnet 4.5 / 4.1 / 4 / 3.7 | 1024 tokens |

Max **4** breakpoints per request. Render order is `tools → system → messages`, so a breakpoint on the last system block caches tools + system together.

### OpenAI — economics

**Automatic, no code change**, for any prompt ≥ **1024 tokens**; the cached prefix is matched on a hash of roughly the first 256 tokens. Cached input tokens are billed at a discount (marketed as up to ~90% input-cost reduction on a hit); no separate write premium, no `cache_control` to place. In-memory retention is ~5–10 min of inactivity (up to ~1h; extended retention to 24h on newer models). Because it's prefix-hashed the same way, the **same freeze-the-prefix discipline applies** — a varying first 256 tokens means no cache.

**Anthropic vs OpenAI in one line:** Anthropic is opt-in (`cache_control`), deeper read discount (~0.1×) but you pay a write premium (1.25×/2×); OpenAI is automatic with no write premium but a shallower discount. Both are prefix-hash caches — the freeze-the-prefix rule is identical.

### The silent-invalidator audit

If `cache_read_input_tokens` (Anthropic) stays 0 across identical-prefix requests, or your OpenAI cached-token count is 0, grep the prompt-assembly path for these:

| Pattern | Why it breaks caching |
|---|---|
| `datetime.now()` / `Date.now()` / `time.time()` in the prefix | Prefix changes every request |
| `uuid4()` / request IDs early in content | Every request is unique |
| `json.dumps(d)` without `sort_keys=True`, or iterating a `set` | Non-deterministic byte order |
| session/user ID interpolated into system prompt | Per-user prefix, no cross-user sharing |
| tool set built per-user / reordered | Tools render at position 0 — nothing caches |

Fix by moving the dynamic piece **after** the last breakpoint, making serialization deterministic, or deleting it if it isn't load-bearing. Verify by diffing the rendered prompt bytes of two consecutive requests.

> For the full Anthropic caching design guide (multi-turn breakpoint placement, the 20-block lookback window, pre-warming with `max_tokens: 0`, fork/subagent cache reuse), invoke the **claude-api** skill and read `shared/prompt-caching.md`.

---

## 2. Prompt diet / context compression

Caching makes repeated tokens cheap; a diet removes tokens that shouldn't be there at all. The cheapest token is the one you never send. Targets, most-impactful first:

- **Retrieve fewer, better chunks.** In RAG, top-k is usually padded with near-duplicates that add cost and hurt quality ("lost in the middle"). Drop k, add a reranker, dedupe. (Retrieval tuning itself → the **rag-engineering** skill.)
- **Summarize retrieved context before injection.** Replace 4K tokens of raw docs with a 600-token extractive summary when the task doesn't need verbatim text. On a repeated corpus, do this once and cache the summary.
- **Trim few-shot examples.** Models past a certain capability need fewer exemplars than the prompt was originally written with. Cut from N to the smallest N that holds quality.
- **Cut boilerplate and redundant instructions.** Long "CRITICAL: YOU MUST…" preambles are both tokens and (on recent models) a source of over-triggering. Terser system prompts often work as well or better.
- **Compact long conversations.** For multi-turn agents, summarize or clear stale turns instead of resending full history every call (server-side compaction / context editing on Anthropic; see the **claude-api** skill).

**Every diet is a quality bet.** A shorter prompt that drops a load-bearing instruction is a regression you won't see in the token bill. Gate diet changes with an eval set → **prompt-evaluation-regression**. Measure token delta with the provider's token-counting endpoint, never `tiktoken` on a Claude model (it undercounts 15–20%).

---

## 3. Batch API

For any workload that tolerates minutes-to-hours of latency, the batch API is a flat **50% discount** on both input and output — the single easiest cost cut when it applies.

| | Anthropic Message Batches | OpenAI Batch |
|---|---|---|
| Discount | 50% off input **and** output | 50% off input and output |
| SLA | ≤ 24h (most finish ~1h) | ≤ 24h |
| Max requests / batch | 100,000 (or 256 MB) | 50,000 |
| Quality | Identical to sync — only timing differs | Identical to sync |
| Stacks with caching | Yes | Yes |

**Use it for:** offline evals, dataset enrichment/classification at scale, nightly analytics, content-generation queues, embeddings backfills — anything not in a user's interactive path. **Don't use it for:** chat, anything a human is waiting on.

Anthropic minimal shape (results arrive **unordered** — key by `custom_id`, never by position):

```python
batch = client.messages.batches.create(requests=[
    Request(custom_id="req-1", params=MessageCreateParamsNonStreaming(
        model="claude-haiku-4-5", max_tokens=256,
        messages=[{"role": "user", "content": "Classify: ..."}])),
    # ... up to 100k
])
# poll batches.retrieve(batch.id).processing_status == "ended", then batches.results(batch.id)
```

Full batch mechanics (polling, result handling, batch + caching) live in the **claude-api** skill's `python/claude-api/batches.md` (and `typescript/claude-api/batches.md`).

---

## 4. Stacking the levers

The levers multiply, not add. A RAG pipeline that (a) caches its shared corpus, (b) runs through the batch API, and (c) uses a cheap model for the easy fraction can bill at **a few percent** of the naive rate card:

```
naive:            1.00× base rate
+ cache corpus:   ~0.1× on the cached prefix portion
+ batch 50% off:  ×0.5 on everything
+ Haiku vs Opus:  ×0.2 on the model rate (per MTok, $1/$5 vs $5/$25)
```

Apply them **one at a time and re-measure** (SKILL.md Step 4) so you can attribute each delta — and so that when quality dips you know which lever to back out. Order of operations for a cost-dominated repeated-context workload: **cache first** (biggest, zero quality risk), **diet second** (quality-gated), **route third** (quality-gated), **batch last** (free if latency allows).

Sources: [Anthropic Message Batches (50% async)](https://www.respan.ai/articles/anthropic-message-batches-api) · Anthropic caching economics and per-model thresholds grounded via the bundled **claude-api** skill (`shared/prompt-caching.md`) · [OpenAI prompt caching guide](https://developers.openai.com/api/docs/guides/prompt-caching).
