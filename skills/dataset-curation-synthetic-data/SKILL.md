---
name: dataset-curation-synthetic-data
description: Curate, clean, and synthesize LLM training/eval datasets — quality/toxicity/language filtering, exact + near-duplicate removal (MinHash-LSH), PII scrubbing, balancing, synthetic generation (self-instruct, evol-instruct, distillation) with distilabel/argilla, and building contamination-free eval/golden sets. Use when building a dataset from raw or scraped data, deduplicating a corpus, generating synthetic instructions/preferences, cleaning noisy data, checking train/test leakage, or assembling an eval set. Triggers on dataset curation, synthetic data, eval dataset, data cleaning, deduplication, dedup, MinHash, self-instruct, evol-instruct, distillation, PII, decontamination, golden set. Not for formatting/masking an already-curated SFT or preference set (→ llm-fine-tuning dataset-prep), operating a prompt eval/regression suite (→ prompt-evaluation-regression), or the HF datasets load/map/stream API itself (→ huggingface-model-data).
---

# Dataset Curation & Synthetic Data

Data quality is the ceiling on model quality — no hyperparameter recovers a dirty, duplicated, or
contaminated dataset. This skill covers the three jobs that produce a trustworthy dataset:
**curate** (clean/filter/dedup raw data), **synthesize** (generate new data with LLMs), and
**build eval sets** (representative, leak-free golden sets). It stops at the dataset boundary — see
the handoffs for what happens after.

## Route first

| You want to… | Go to |
|---|---|
| Clean, filter, dedup, or PII-scrub a corpus | **here** (Curation) |
| Generate synthetic instructions / preferences / distill | **here** (Synthetic) |
| Build a representative, contamination-free eval/golden set | **here** (Eval sets) |
| Format `{messages}`, mask prompts, split for an SFT/DPO **run** | `llm-fine-tuning` (dataset-prep) |
| Operate a prompt/model regression suite, LLM-judge, CI gate | `prompt-evaluation-regression` |
| `load_dataset`/`map`/`filter`/`streaming`/`push_to_hub` API details | `huggingface-model-data` |

This skill produces the *data*; `llm-fine-tuning` consumes it for training and
`prompt-evaluation-regression` consumes eval sets for gating. Don't duplicate their work here.

## The three jobs (mental model)

```
raw/scraped data ──CURATE──▶ clean corpus ──┬──▶ (train data → llm-fine-tuning)
  collect                 filter·dedup·PII   │
                                             └──▶ EVAL SET (decontaminate vs train) → prompt-eval
LLM + seeds ──SYNTHESIZE──▶ generated data ──▶ quality-filter ──▶ dedup ──▶ merge into corpus
```

Curation and synthesis both end in the **same filter+dedup gate** — synthetic data is data, and it
duplicates and drifts just like scraped data. Never skip the gate on generated rows.

## Install

```bash
pip install datasets datasketch          # datasets = HF pipeline; datasketch = MinHash-LSH dedup
pip install distilabel                    # synthetic-data pipelines (self-instruct, evol-instruct)
pip install presidio-analyzer presidio-anonymizer   # PII detection/scrubbing (optional)
pip install fasttext-wheel                # language ID + quality classifiers (optional)
```

## Job 1 — Curation: filter, dedup, scrub

### Curation checklist (run in this order)

```
- [ ] Normalize: unicode NFC, strip control chars, collapse whitespace, fix encoding (ftfy)
- [ ] Language filter: keep target langs (fastText lid.176), drop low-confidence
- [ ] Quality filter: length bounds, symbol/word ratio, repetition, perplexity/classifier
- [ ] Toxicity/safety filter: drop or flag (classifier or wordlist for a first pass)
- [ ] PII scrub: detect + redact emails/phones/SSNs/names BEFORE anything leaves your box
- [ ] Exact dedup: hash full text, drop repeats
- [ ] Near-dup dedup: MinHash-LSH (this catches the boilerplate exact-hash misses)
- [ ] Balance: check class/source/length distribution; downsample dominant buckets
- [ ] Decontaminate: if any of this feeds eval, remove train/test overlap (Job 3)
```

Order matters: **PII before dedup** (so you don't leak PII while measuring similarity), and
**dedup before balancing** (duplicates skew every distribution you'd balance on).

### Filtering with `datasets`

```python
from datasets import load_dataset
ds = load_dataset("json", data_files="raw.jsonl", split="train")

def keep(ex):
    t = ex["text"]
    n = len(t.split())
    if not (10 <= n <= 4000):                 return False   # length bounds
    if sum(c in "#@<>{}[]" for c in t) / max(len(t),1) > 0.1: return False   # symbol ratio
    if len(set(t.split())) / max(n,1) < 0.3:  return False   # word-repetition floor
    return True

ds = ds.filter(keep, num_proc=4)
```

Heuristic filters (Gopher/C4-style) catch most junk cheaply; add a fastText/classifier pass for
quality and language only after heuristics thin the volume. Full filter recipes + a fastText
language-ID and quality-classifier example: **[references/curation-filtering.md](references/curation-filtering.md)**.

### Deduplication — exact then near-dup

Exact dedup is a hash set; **near-dup needs MinHash-LSH** because paraphrases and boilerplate share
no exact hash. Grounded default: 64 permutations, word 3-grams (shingles), Jaccard threshold ~0.85.

```python
from datasets import Dataset
from datasketch import MinHash, MinHashLSH

def shingles(text, k=3):
    w = text.split()
    return {" ".join(w[i:i+k]) for i in range(max(len(w)-k+1, 1))}

def minhash(text, num_perm=64):
    m = MinHash(num_perm=num_perm)
    for s in shingles(text): m.update(s.encode())
    return m

lsh = MinHashLSH(threshold=0.85, num_perm=64)   # threshold = Jaccard sim to call a dup
keep_idx, sigs = [], {}
for i, ex in enumerate(ds):
    m = minhash(ex["text"])
    if lsh.query(m):            # a near-dup already indexed → drop this one
        continue
    lsh.insert(str(i), m); sigs[i] = m; keep_idx.append(i)
deduped = ds.select(keep_idx)
print(f"kept {len(keep_idx)}/{len(ds)}")
```

Why 3-gram shingles + threshold 0.85: word 3-grams capture local phrasing so reordered sentences
still collide; 0.85 removes near-identical docs while sparing merely topically-similar ones. Raise to
0.9 to be conservative, lower to 0.7 to be aggressive. For **semantic** dedup (same meaning, different
words) use embedding clustering (SemDeDup) — heavier, covered in the reference. Full dedup math,
scaling to millions of docs, and SemDeDup: **[references/curation-filtering.md](references/curation-filtering.md#deduplication)**.

### PII scrubbing

```python
from presidio_analyzer import AnalyzerEngine
from presidio_anonymizer import AnonymizerEngine
analyzer, anonymizer = AnalyzerEngine(), AnonymizerEngine()

def scrub(text):
    results = analyzer.analyze(text=text, language="en")   # EMAIL, PHONE, PERSON, CREDIT_CARD, ...
    return anonymizer.anonymize(text=text, analyzer_results=results).text   # → <EMAIL_ADDRESS> etc.

ds = ds.map(lambda ex: {"text": scrub(ex["text"])}, num_proc=4)
```

Do this **before** publishing, dedup, or synthesis seeding. A regex-only pass misses names/addresses —
use an NER-backed tool (Presidio) for anything you'll release.

## Job 2 — Synthetic data generation

Generate data when real data is scarce, expensive, or sensitive. Three families:

| Method | Idea | Use when |
|---|---|---|
| **Self-Instruct** | LLM writes new instructions from a few seed tasks, then answers them | Bootstrapping an instruction set from ~175 seeds |
| **Evol-Instruct** | LLM rewrites instructions to be harder/deeper (depth) or more varied (breadth) | You have instructions but need complexity/diversity |
| **Distillation** | Strong teacher model generates targets; weak student trains on them | You can query a better model and want its behavior |

Use **distilabel** (grounded below) — it wires generation → scoring → filtering into a cached,
resumable pipeline instead of a pile of ad-hoc API calls.

```python
from distilabel.pipeline import Pipeline
from distilabel.steps import LoadDataFromDicts
from distilabel.steps.tasks import SelfInstruct
from distilabel.models import OpenAILLM   # or InferenceEndpointsLLM / vLLM for open models

with Pipeline(name="self-instruct") as pipe:
    seeds = LoadDataFromDicts(data=[{"input": "Explain a concept in databases"}])
    gen = SelfInstruct(llm=OpenAILLM(model="gpt-4o-mini"), num_instructions=5)
    seeds >> gen

distiset = pipe.run(use_cache=True)     # cached: re-runs skip completed steps
distiset.push_to_hub("username/synthetic-instructions")
```

**Evol-Instruct** to deepen existing instructions (WizardLM method):

```python
from distilabel.steps.tasks import EvolInstruct
evol = EvolInstruct(llm=OpenAILLM(model="gpt-4o-mini"),
                    num_evolutions=3, generate_answers=True)
```

### Synthetic-data quality gate (non-negotiable)

```
- [ ] Diversify seeds/personas — one prompt template collapses into near-identical rows
- [ ] Temperature ≥0.7 for generation, 0.0 for scoring/judging (deterministic grades)
- [ ] Score + filter: drop low-quality (LLM-judge or DEITA complexity/quality scorer)
- [ ] DEDUP the output (self-instruct produces heavy near-duplicates) — reuse Job 1's MinHash-LSH
- [ ] Decontaminate against any eval set (synthetic rows can echo benchmark questions)
- [ ] Spot-check 30 rows by hand — automated scores miss subtle format/factual rot
```

The #1 synthetic-data failure is **mode collapse** (thousands of rephrasings of the same few
examples). Persona/seed diversification + post-hoc dedup is the fix. Full distilabel pipelines
(self-instruct, evol-instruct, distillation, DEITA scoring+filtering) and argilla review loop:
**[references/synthetic-generation.md](references/synthetic-generation.md)**.

## Job 3 — Build an eval / golden set

An eval set is not "leftover training data." It must be **representative**, cover **edge cases**, and
be **free of train/test contamination** — else your metrics are fiction.

### Eval-set checklist

```
- [ ] Representative: sampled from REAL traffic/distribution, not invented happy-path
- [ ] Edge cases: rare classes, long/short inputs, adversarial/ambiguous, known-hard
- [ ] Balanced coverage: every capability/class you care about has cases
- [ ] Golden answers: human-verified expected outputs (or should/should-not assertions)
- [ ] Decontaminated: NO eval example (or paraphrase) appears in training data
- [ ] Frozen + versioned: snapshot it; changing it silently breaks comparability
- [ ] Sized: 50–200+ for a shipped metric; <20 is noise
```

### Contamination check (train/test leakage)

Leakage = eval examples (or near-paraphrases) present in training data → inflated, fake scores.
Detect with **n-gram overlap** (fast baseline) and back it with embedding/LLM checks for paraphrases:

```python
# n-gram decontamination: drop eval items overlapping training by a long shared n-gram.
def ngrams(text, n=13):                       # GPT-3 uses 13-gram; GPT-4 ~50-char overlap
    w = text.lower().split()
    return {" ".join(w[i:i+n]) for i in range(max(len(w)-n+1, 0))}

train_ngrams = set().union(*(ngrams(ex["text"]) for ex in train_ds))
clean_eval = eval_ds.filter(lambda ex: not (ngrams(ex["text"]) & train_ngrams))
print(f"removed {len(eval_ds)-len(clean_eval)} contaminated eval items")
```

N-gram overlap is cheap but **misses rephrased leakage** — a model trained on paraphrased test items
scores high yet evades n-gram detection. For anything high-stakes, add an embedding-similarity or
LLM-decontaminator pass. Golden-set construction, edge-case taxonomies, and the full decontamination
ladder (n-gram → embedding → LLM-judge): **[references/eval-dataset.md](references/eval-dataset.md)**.

## Tools at a glance

- **distilabel** (Argilla) — code-defined synthetic-data pipelines: generation, scoring, filtering,
  caching, Hub push. Reach for it for any non-trivial synthesis. Grounded in reference.
- **argilla** — human-in-the-loop annotation/review UI; label, correct, and accept/reject rows
  (great for validating synthetic data and building golden sets). Overview in reference.
- **datasets + datasketch** — the load/filter/map backbone + MinHash-LSH dedup. Base layer.
- **Presidio** — PII detection/anonymization. **fastText** — language ID + quality classifiers.

## Common failure modes

- **"Model memorized the eval set / scores too good"** → contamination. Decontaminate train vs eval;
  n-gram alone won't catch paraphrases.
- **Synthetic data all sounds the same** → mode collapse. Diversify seeds/personas, raise temperature,
  dedup the output.
- **Dedup removed too much / too little** → tune MinHash threshold (0.7 aggressive ↔ 0.9 conservative)
  and shingle size; exact-hash-only misses near-dups entirely.
- **PII leaked into a published set** → regex-only scrub; use NER (Presidio) and scrub before release.
- **Filters nuked good data** → check the *dropped* pile, not just the kept pile; loosen thresholds.
- **Class imbalance tanks training** → balance after dedup, not before (dups distort the counts).

## References

- **[references/curation-filtering.md](references/curation-filtering.md)** — normalization, heuristic + classifier filters (language/quality/toxicity), full MinHash-LSH dedup + scaling + SemDeDup, PII with Presidio, balancing.
- **[references/synthetic-generation.md](references/synthetic-generation.md)** — distilabel pipelines (self-instruct, evol-instruct, distillation), DEITA scoring+filtering, persona/seed diversification, quality gating, argilla review loop.
- **[references/eval-dataset.md](references/eval-dataset.md)** — representative sampling, edge-case taxonomy, golden-answer construction, the decontamination ladder (n-gram → embedding → LLM-decontaminator), freezing/versioning.

## Resources

- distilabel: https://distilabel.argilla.io · argilla: https://docs.argilla.io
- datasketch (MinHash-LSH): https://ekzhu.com/datasketch · Presidio: https://microsoft.github.io/presidio
- Self-Instruct: https://arxiv.org/abs/2212.10560 · Evol-Instruct/WizardLM: https://arxiv.org/abs/2304.12244
