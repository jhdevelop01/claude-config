# Synthetic Data Generation with distilabel

Code-defined pipelines for generating, scoring, and filtering synthetic data. Grounded in distilabel
(Argilla). Every pipeline ends in the quality gate + dedup from SKILL.md/curation — synthetic rows are
data and must pass the same filters.

## Table of contents
- [Why distilabel over ad-hoc API calls](#why-distilabel-over-ad-hoc-api-calls)
- [Pipeline anatomy](#pipeline-anatomy)
- [Self-Instruct](#self-instruct)
- [Evol-Instruct (and Evol-Quality)](#evol-instruct-and-evol-quality)
- [Distillation (teacher → student)](#distillation-teacher--student)
- [Preference data (chosen/rejected)](#preference-data-chosenrejected)
- [Scoring + filtering (DEITA)](#scoring--filtering-deita)
- [Diversity: seeds and personas](#diversity-seeds-and-personas)
- [argilla review loop](#argilla-review-loop)
- [Quality gate before use](#quality-gate-before-use)

## Why distilabel over ad-hoc API calls

Rolling your own `for row in seeds: call_api(...)` loses caching, retries, parallelism, and lineage.
distilabel gives you a **cached, resumable, parallel** DAG of steps (`use_cache=True` skips completed
steps on re-run) and a `Distiset` you can `push_to_hub`. Reach for it for anything beyond a one-off.

## Pipeline anatomy

```python
from distilabel.pipeline import Pipeline
from distilabel.steps import LoadDataFromDicts, KeepColumns
from distilabel.steps.tasks import SelfInstruct
from distilabel.models import OpenAILLM        # or InferenceEndpointsLLM, vLLM, LiteLLM, etc.

with Pipeline(name="demo") as pipe:
    load = LoadDataFromDicts(data=[{"input": "database indexing"}])
    gen  = SelfInstruct(llm=OpenAILLM(model="gpt-4o-mini"), num_instructions=5)
    keep = KeepColumns(columns=["input", "instructions"])
    load >> gen >> keep        # `>>` wires step outputs → next step inputs

distiset = pipe.run(use_cache=True)
distiset.push_to_hub("username/dataset")
```

- **Steps** = data ops (load, filter, keep-columns, group). **Tasks** = LLM ops (generate, evolve,
  score, judge). **LLMs** = backends (OpenAI, HF Inference Endpoints, vLLM for local open models).
- `>>` sets edges; a step can fan out/in. `pipe.run(parameters={...})` overrides per-step config
  (model, temperature, thresholds) without editing the graph.

## Self-Instruct

Bootstraps novel instructions from seed topics, then (optionally) answers them. The classic
few-seeds → many-instructions expansion.

```python
from distilabel.steps.tasks import SelfInstruct
gen = SelfInstruct(
    llm=OpenAILLM(model="gpt-4o-mini"),
    num_instructions=5,                 # instructions to generate per input
    # criteria_for_query_generation=... # optional: steer style/domain of generated instructions
)
```

Feed it **diverse seed topics** (see Diversity) — a narrow seed set yields a narrow, repetitive
dataset. Generate at `temperature≈0.8–1.0`.

## Evol-Instruct (and Evol-Quality)

Evol-Instruct (WizardLM) rewrites existing instructions to increase **complexity/depth** or
**breadth/diversity**. Evol-Quality does the same for responses. Use when you *have* instructions but
they're too easy or too uniform.

```python
from distilabel.steps.tasks import EvolInstruct, EvolQuality
evol_i = EvolInstruct(
    llm=OpenAILLM(model="gpt-4o-mini"),
    num_evolutions=3,                   # rounds of rewriting (deeper each round)
    store_evolutions=True,              # keep intermediate steps
    generate_answers=True,              # also produce answers to evolved instructions
    include_original_instruction=True,
)
evol_q = EvolQuality(llm=OpenAILLM(model="gpt-4o-mini"), num_evolutions=2)  # evolve responses
```

Each evolution round tends to add complexity but also failure modes (over-long, off-topic) — cap
`num_evolutions` at 3–4 and score/filter afterward.

## Distillation (teacher → student)

Query a strong "teacher" model to produce targets, then train a weaker "student" on them. In
distilabel this is just generation with a strong LLM, optionally judged/scored, then exported as SFT
data. Respect the teacher model's terms of service for training use.

```python
from distilabel.steps.tasks import TextGeneration
teacher = TextGeneration(llm=OpenAILLM(model="gpt-4o"))   # strong teacher generates answers
# load prompts >> teacher >> (score/filter) >> push_to_hub  →  student trains via llm-fine-tuning
```

## Preference data (chosen/rejected)

For DPO/ORPO you need ranked pairs. Generate multiple responses, then judge/rank them
(UltraFeedback-style) to label `chosen`/`rejected`:

```python
from distilabel.steps.tasks import UltraFeedback
# generate N responses per prompt >> UltraFeedback(llm=judge) rates them >> keep best/worst as chosen/rejected
judge = UltraFeedback(llm=OpenAILLM(model="gpt-4o"), aspects=["overall-rating"])
```

The resulting `{prompt, chosen, rejected}` set is consumed by **`llm-fine-tuning`** (DPO). This skill
produces the pairs; it does not run the alignment.

## Scoring + filtering (DEITA)

Generation without filtering yields a noisy set. DEITA scores each row for **complexity** and
**quality**, then filters to a diversity-aware budget — keep the best N while avoiding near-duplicates:

```python
distiset = pipe.run(parameters={
    "evol_instruction_complexity": {"llm": {"generation_kwargs": {"temperature": 0.7, "max_new_tokens": 512}}},
    "instruction_complexity_scorer": {"llm": {"generation_kwargs": {"temperature": 0.0}}},   # deterministic scoring
    "response_quality_scorer":       {"llm": {"generation_kwargs": {"temperature": 0.0}}},
    "deita_filtering": {"data_budget": 500, "diversity_threshold": 0.04},   # keep 500 best, drop near-dups
})
```

- **Generation temperature high (0.7–1.0), scoring temperature 0.0** — you want varied data but
  stable, repeatable grades.
- `data_budget` caps the kept set; `diversity_threshold` enforces variety (higher = stricter diversity).

## Diversity: seeds and personas

Mode collapse — thousands of rephrasings of the same few examples — is the dominant synthetic-data
failure. Force variety at the input:

```python
personas = ["a beginner student", "a senior DBA", "a data scientist", "a skeptical auditor"]
topics   = ["indexing", "transactions", "replication", "query planning", "sharding"]
seeds = [{"input": f"As {p}, ask about {t}"} for p in personas for t in topics]   # 20 diverse seeds
```

Also vary: difficulty level, output format, phrasing templates, and language. More orthogonal axes =
less collapse. Then **dedup the output** (curation MinHash-LSH) — diversification reduces but does not
eliminate near-duplicates.

## argilla review loop

For human-in-the-loop validation (essential for high-stakes or golden data), push records to
**argilla**, have annotators accept/correct/reject, and pull the curated set back:

```python
import argilla as rg
client = rg.Argilla(api_url="http://localhost:6900", api_key="...")
# define a dataset with fields (prompt, response) + questions (rating, corrected_response),
# log synthetic rows, review in the UI, then export accepted records back to a HF dataset.
```

Use argilla when automated scores aren't trustworthy enough (safety data, factual QA, golden eval
sets). For pure-throughput synthesis, LLM-judge scoring (DEITA/UltraFeedback) is usually enough.

## Quality gate before use

```
- [ ] Diversified seeds/personas at input
- [ ] Generation temp ≥0.7; scoring/judge temp 0.0
- [ ] Scored + filtered (LLM-judge, DEITA, or UltraFeedback)
- [ ] Deduplicated (MinHash-LSH — self-instruct output is heavily near-dup)
- [ ] Decontaminated vs every eval set (synthetic rows can echo benchmark items)
- [ ] PII-scrubbed if seeded from real data
- [ ] 30-row manual spot-check (format drift, subtle factual errors, refusals)
- [ ] Licensing: teacher model ToS permits training use
```

Skipping dedup+decontamination is the most common way synthetic data quietly wrecks a model or fakes
an eval score. Route the cleaned output to `llm-fine-tuning` (training format) or
`prompt-evaluation-regression` (if it's an eval set).
