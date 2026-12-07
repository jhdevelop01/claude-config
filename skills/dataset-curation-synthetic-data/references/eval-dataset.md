# Building Eval / Golden Sets

An eval set decides whether you can trust every future quality number. If it's unrepresentative or
contaminated, your metrics lie. This file covers representative sampling, edge-case coverage,
golden-answer construction, and the decontamination ladder.

## Table of contents
- [What makes an eval set trustworthy](#what-makes-an-eval-set-trustworthy)
- [Representative sampling](#representative-sampling)
- [Edge-case taxonomy](#edge-case-taxonomy)
- [Golden answers](#golden-answers)
- [Contamination — why it fakes your scores](#contamination--why-it-fakes-your-scores)
- [The decontamination ladder](#the-decontamination-ladder)
  - [1. N-gram overlap](#1-n-gram-overlap)
  - [2. Embedding similarity](#2-embedding-similarity)
  - [3. LLM decontaminator](#3-llm-decontaminator)
- [Freezing and versioning](#freezing-and-versioning)
- [Full checklist](#full-checklist)

## What makes an eval set trustworthy

Three properties, all required:
1. **Representative** — drawn from the real input distribution, not invented happy-path cases.
2. **Covering** — includes edge cases and every capability you claim to measure.
3. **Leak-free** — no example (or paraphrase) appears in training data.

Miss any one and a green dashboard hides a real regression. Building the eval set is the highest-
leverage data work you do.

## Representative sampling

Sample from **real traffic/logs**, not your imagination. Stratify so the eval mirrors production:

```python
# Stratified sample: preserve the production mix across a key axis (intent/source/language).
from collections import defaultdict
import itertools
buckets = defaultdict(list)
for ex in production_logs: buckets[ex["intent"]].append(ex)

target_n = 200
total = sum(len(v) for v in buckets.values())
sample = []
for intent, rows in buckets.items():
    k = max(1, round(target_n * len(rows) / total))   # proportional allocation
    sample.extend(rows[:k])                             # (shuffle first in real code)
```

If you have no logs yet, hand-write cases but explicitly enumerate the distribution you're
approximating, and revisit once real traffic exists.

## Edge-case taxonomy

Happy-path-only eval sets pass while the model fails in production. Deliberately include:

```
- [ ] Rare classes / long-tail intents (the 5% that break things)
- [ ] Boundary lengths: empty-ish, very short, very long (near context limit)
- [ ] Ambiguous / underspecified inputs (does it ask vs hallucinate?)
- [ ] Adversarial / injection attempts (if user-facing)
- [ ] Known-hard cases from past incidents / bug reports
- [ ] Negative cases: inputs where the RIGHT answer is "I don't know" / refuse
- [ ] Multilingual / encoding edge cases if you serve them
- [ ] Format stress: inputs that tempt the model to break output schema
```

Tag each case with its category — later you can read pass-rate *per category* and see exactly which
capability regressed.

## Golden answers

Each eval case needs a verifiable expectation. Two styles:
- **Golden output** — a human-verified expected answer (for exact/semantic-match or LLM-judge-vs-
  reference). Best for closed-form tasks.
- **Should / should-not assertions** — properties the answer must (not) have (contains X, is valid
  JSON, ≤N words, doesn't mention Y). Best for open-ended tasks where one "correct" text doesn't exist.

```jsonl
{"input": "refund a $0 order", "category": "edge-negative", "should_not": ["process refund"], "should": ["cannot", "zero"]}
{"input": "capital of France", "category": "happy", "golden": "Paris"}
```

Have golden answers **human-verified**, not model-generated — a model-written golden set just measures
agreement with that model. The assertions/judging themselves are operated by
`prompt-evaluation-regression`; this skill builds the cases + goldens.

## Contamination — why it fakes your scores

Leakage = an eval example (or a paraphrase) is present in training data. The model then *memorizes*
rather than *generalizes*, so eval scores are inflated and don't predict production. Documented
severity: a model trained on **rephrased** test items reached 85.9 on MMLU while evading n-gram
detection. Contamination is the single most common cause of "great eval, bad production."

## The decontamination ladder

Run cheap→expensive; stop when your stakes are covered. Do this whenever the training corpus and eval
set share provenance (both scraped, or eval carved from the same pool).

### 1. N-gram overlap

Fast baseline. GPT-3 flags **13-gram** overlap; GPT-4 uses a **~50-character** overlap signal. Drop
eval items sharing a long n-gram with any training doc:

```python
def ngrams(text, n=13):
    w = text.lower().split()
    return {" ".join(w[i:i+n]) for i in range(max(len(w)-n+1, 0))}

train_ngrams = set()
for ex in train_ds: train_ngrams |= ngrams(ex["text"])      # build once (or shard for scale)

def clean(ex): return not (ngrams(ex["text"]) & train_ngrams)
clean_eval = eval_ds.filter(clean)
print(f"dropped {len(eval_ds)-len(clean_eval)} contaminated items")
```

Cheap and high-precision, but **misses paraphrases** — necessary, not sufficient.

### 2. Embedding similarity

Catches reworded leakage n-grams miss. Embed eval + train, flag eval items whose nearest training
neighbor exceeds a cosine threshold:

```python
from sentence_transformers import SentenceTransformer
import numpy as np
m = SentenceTransformer("all-MiniLM-L6-v2")
te = m.encode([e["text"] for e in eval_ds], normalize_embeddings=True)
tt = m.encode([e["text"] for e in train_ds], normalize_embeddings=True)
sim = te @ tt.T                                  # cosine (both normalized)
flagged = [i for i in range(len(eval_ds)) if sim[i].max() > 0.9]   # tune threshold on inspection
```

Tune the threshold by eyeballing flagged pairs — too low floods false positives (merely similar
topics), too high misses real paraphrases. For big train sets, use an ANN index (FAISS) instead of the
full matrix.

### 3. LLM decontaminator

Highest recall on paraphrases/translations. For each high-similarity candidate pair, ask a strong LLM
"are these the same underlying question/answer?" — this catches rephrased and translated leakage that
both prior methods miss. Expensive, so run it only on embedding-flagged candidates, not all pairs.

```
Prompt: "Item A: {eval}\nItem B: {train}\nAre these the same test question rephrased? yes/no."
```

Ladder rule: n-gram on everything → embedding on the survivors → LLM only on embedding-flagged pairs.

## Freezing and versioning

```
- [ ] Snapshot the eval set to a versioned file/commit (eval_v1.jsonl) — never edit in place
- [ ] Any change → new version; record what changed and why
- [ ] Keep the decontamination artifacts (what was removed) for audit
- [ ] Re-decontaminate whenever the training corpus grows
```

Silently editing an eval set destroys comparability across runs — yesterday's 82% and today's 85% mean
nothing if the set changed underneath them. Treat it like a frozen test fixture.

## Full checklist

```
- [ ] Sampled from real distribution (stratified), not invented happy-path
- [ ] Edge cases + negative ("should refuse") cases included and tagged by category
- [ ] Golden answers human-verified (not model-generated)
- [ ] Decontaminated: n-gram → embedding → LLM on the survivors
- [ ] Sized 50–200+ (per capability, if you report per-category)
- [ ] Frozen + versioned; removal log kept
- [ ] Handed to prompt-evaluation-regression for assertion/judge operation + CI gating
```
