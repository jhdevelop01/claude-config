# Model Routing & Cascades

Detail for SKILL.md Step 2 lever 3. The idea: **not every request needs your best model.** Send easy work to a cheap/fast model, reserve the expensive one for the hard fraction. Done well, this cuts cost 50–85% at near-parity quality; done blindly, it silently degrades answers. This file covers the patterns, how to set the threshold, and how to measure the tradeoff.

## Table of contents
- [Why routing works](#why-routing-works)
- [Pattern A — difficulty-based routing (route once)](#pattern-a--difficulty-based-routing-route-once)
- [Pattern B — cascade (try cheap, escalate on failure)](#pattern-b--cascade-try-cheap-escalate-on-failure)
- [RouteLLM and router types](#routellm-and-router-types)
- [Measuring the quality–cost tradeoff](#measuring-the-qualitycost-tradeoff)
- [Thresholds, fallbacks, and pitfalls](#thresholds-fallbacks-and-pitfalls)

---

## Why routing works

Request difficulty is **heavily skewed**: in most production traffic, a large fraction of queries ("what's your return policy", "summarize this paragraph") are trivial and a small fraction ("reconcile these three conflicting contracts") are hard. A single strong model pays the strong-model price on every request including the trivial majority. Routing pays it only on the hard minority.

The price gap is large enough to matter: Anthropic Haiku 4.5 is `$1/$5` per MTok vs Opus `$5/$25` — **5×** on input, 5× on output. If 70% of traffic can go to Haiku at equal quality, the blended rate drops toward Haiku's.

## Pattern A — difficulty-based routing (route once)

A cheap classifier decides *up front* which model handles the request; the chosen model answers once. No wasted strong-model calls, but a misroute sends a hard query to the weak model and you eat a bad answer (mitigate with the quality gate below).

The router can be:
- **A tiny/cheap LLM or a fine-tuned classifier** that scores difficulty and picks a tier.
- **Cheap heuristics** as a first cut: input length, presence of code/math, tool-use required, retrieved-context size, an explicit "complexity" field from the caller.
- **A learned router** (RouteLLM-style, below) trained on preference data.

```python
def route(query, context):
    if needs_strong_model(query, context):   # classifier or heuristic
        return "claude-opus-4-8"
    return "claude-haiku-4-5"

resp = client.messages.create(model=route(q, ctx), max_tokens=1024,
                              messages=[{"role": "user", "content": q}])
```

## Pattern B — cascade (try cheap, escalate on failure)

Answer with the cheap model first; **escalate to the strong model only when the cheap answer is inadequate.** No up-front classifier needed — the escalation signal *is* the router. Costs a wasted cheap call on escalated requests, but never sends a hard query to a weak model blind.

Escalation signals, cheapest first:
- **Self-reported low confidence** — ask the cheap model to answer *and* rate its confidence; escalate below a threshold.
- **A deterministic check fails** — output doesn't parse, fails a schema/validator, misses required fields, or a verifier disagrees.
- **A judge disagrees** — a cheap LLM-judge scores the answer; escalate on low score. (Adds a call — worth it only when a wrong answer is expensive.)

```python
draft = ask(cheap_model, q)
if confidence(draft) < THRESHOLD or not passes_checks(draft):
    answer = ask(strong_model, q)   # escalate the hard fraction only
else:
    answer = draft
```

**A ↔ B choice:** Pattern A when you have a good cheap difficulty signal and want to avoid ever double-paying. Pattern B when misroutes are costly and you'd rather waste a cheap call than ship a weak answer. Hybrid: a fast up-front route (A) with a cascade (B) as the safety net on the cheap tier.

## RouteLLM and router types

[RouteLLM](https://www.lmsys.org/blog/2024-07-01-routellm/) (LMSYS, ICLR 2025) is an open framework that learns to route between a strong and a weak model from preference data. Its headline results quantify how much routing can save at fixed quality:

- The **matrix-factorization router** reached **95% of GPT-4 quality using only 26% strong-model calls** (~48% cheaper than random routing at that quality).
- With LLM-judge data augmentation, the same router hit **95% quality at just 14% strong-model calls — a ~75% cost reduction.**
- Across benchmarks: **>85% cost savings on MT-Bench, ~45% on MMLU, ~35% on GSM8K** vs GPT-4-only, all at 95% of GPT-4 quality; reported cost savings **up to 3.66×**.

Router families, in rough order of build cost:
- **Heuristic** (length/keyword/complexity rules) — zero training, weakest accuracy; a fine first cut.
- **Similarity / embedding** — route by nearest labeled examples; cheap to build.
- **Classifier / BERT-style** — a small model trained to predict "needs strong model"; good accuracy, needs labels.
- **Matrix factorization / learned preference** (RouteLLM) — best-performing in their study; needs preference data.

You don't have to adopt RouteLLM to benefit — the takeaway is that **most traffic doesn't need the strong model, and a modest router captures most of the savings.** Start with heuristics, measure, and only invest in a learned router if the heuristic leaves money on the table.

## Measuring the quality–cost tradeoff

Routing is a **quality bet** — you can't tune it without measuring both axes on a representative eval set:

1. Build an eval set that mirrors production difficulty distribution (→ **prompt-evaluation-regression**).
2. For each candidate config (all-strong, all-weak, and your router at several thresholds), record **quality** (task accuracy / judge score) and **cost** (blended $/request).
3. Plot the quality–cost curve. Pick the threshold at your quality floor — the leftmost (cheapest) point that still clears the bar. RouteLLM reports this as APGR / "call-performance threshold"; you just need the point where quality stops being acceptable.
4. Re-check after any model or prompt change — the curve moves.

Track the live **strong-model call rate** and blended cost in production (→ **llmops-evaluation-tracing**); a drifting call rate means the difficulty distribution or the router shifted.

## Thresholds, fallbacks, and pitfalls

- **Set the threshold from data, not vibes.** Too aggressive → quality regressions the token bill hides; too timid → you barely save. The eval curve above is how you pick it.
- **Always have a fallback.** If the cheap model errors, times out, or refuses, fall back to the strong model rather than failing the request.
- **Cascades interact with caching.** Two models = two separate caches (caches are model-scoped). An escalation pays a cold prefill on the strong model — factor that into the cascade's break-even.
- **The router itself has a cost and latency.** An LLM-based router adds a call; keep it tiny (Haiku-class or a fine-tuned classifier) or it eats the savings. A heuristic router is free.
- **Don't route on the user's say-so alone.** "This is easy" from the caller is a hint, not a decision — validate against a real difficulty signal.
- **Gate every routing change.** A routing table is a silent-regression surface; put it behind the same eval gate as a prompt change → **prompt-evaluation-regression**.

Sources: [RouteLLM (LMSYS blog)](https://www.lmsys.org/blog/2024-07-01-routellm/) · [RouteLLM paper (arXiv 2406.18665)](https://arxiv.org/html/2406.18665v4) · Anthropic model pricing grounded via the bundled **claude-api** skill (`shared/models.md`).
