# Evaluation: RAGAS + Retrieval Metrics

You have two systems to measure separately: **retrieval** (did we fetch the right chunks?) and
**generation** (did we answer well from them?). Measuring only end-to-end answer quality hides
*where* the failure is. Always split them.

## Contents
- [The two-axis model](#the-two-axis-model)
- [Retrieval metrics (deterministic, cheap)](#retrieval-metrics-deterministic-cheap)
- [RAGAS generation metrics](#ragas-generation-metrics)
- [RAGAS: current API](#ragas-current-api)
- [Building a gold set](#building-a-gold-set)
- [CI gating](#ci-gating)
- [Debugging triage tree](#debugging-triage-tree)

## The two-axis model

| Axis | Question | Metrics | Needs an LLM judge? |
|------|----------|---------|---------------------|
| Retrieval | Did the right chunks come back, ranked well? | recall@k, precision@k, MRR, nDCG@k | No — deterministic vs labeled relevant IDs |
| Generation | Given the context, is the answer grounded & on-point? | faithfulness, answer relevancy, context precision/recall | Yes — RAGAS uses an LLM |

Run retrieval metrics on **every** change (they're fast and free). Run RAGAS on a fixed sample
(LLM-judge calls cost money and add variance). Diagnose with the pair: **low context recall ⇒
retrieval bug; high recall but low faithfulness ⇒ generation/prompt bug.**

## Retrieval metrics (deterministic, cheap)

Given a gold set mapping each query → set of relevant chunk IDs:

- **recall@k** — fraction of relevant chunks that appear in the top-k. *The* number to watch: if the
  right chunk isn't retrieved, no downstream stage can recover. Track recall@5, @10, @20.
- **precision@k** — fraction of top-k that are relevant. Low precision = noisy context = "lost in the
  middle" risk.
- **MRR** (Mean Reciprocal Rank) — `1/rank` of the first relevant hit, averaged. Rewards getting a
  good chunk to the top; good proxy for "did rerank help?".
- **nDCG@k** — rank-discounted gain; the right metric when relevance is **graded** (highly/somewhat
  relevant), not binary. Best all-round ranking-quality number.

```python
import math

def recall_at_k(retrieved, relevant, k):
    top = retrieved[:k]
    return len(set(top) & set(relevant)) / max(1, len(relevant))

def mrr(retrieved, relevant):
    for i, doc in enumerate(retrieved):
        if doc in relevant:
            return 1.0 / (i + 1)
    return 0.0

def ndcg_at_k(retrieved, rel_grades, k):   # rel_grades: {doc_id: grade}
    dcg = sum(rel_grades.get(d, 0) / math.log2(i + 2) for i, d in enumerate(retrieved[:k]))
    ideal = sorted(rel_grades.values(), reverse=True)[:k]
    idcg = sum(g / math.log2(i + 2) for i, g in enumerate(ideal))
    return dcg / idcg if idcg else 0.0

# Aggregate across the gold set → mean recall@k / MRR / nDCG@k. These gate your CI.
```

## RAGAS generation metrics

RAGAS scores answer quality with an LLM judge. The four core RAG metrics:

- **faithfulness** — are all claims in the answer inferable from the retrieved context? Your
  **hallucination detector**. Low faithfulness = the model invented or over-reached beyond context.
- **answer relevancy** — does the answer actually address the question (not evasive/partial/padded)?
- **context precision** — are the retrieved contexts relevant and are relevant ones ranked high?
  (signal-to-noise + ordering of retrieval). Has a with-reference and a `WithoutReference` variant.
- **context recall** — do the retrieved contexts contain everything the reference answer needs?
  Requires a ground-truth reference answer. **The retrieval-completeness metric.**

Each is in [0, 1], higher better. Interpret them **together**: e.g. high answer relevancy + low
faithfulness = fluent but unsupported (dangerous); low context recall = retrieval didn't fetch enough.

## RAGAS: current API

RAGAS moved to PascalCase metric classes + `SingleTurnSample`/`EvaluationDataset` and requires you to
pass a wrapped LLM (and embeddings for some metrics). The legacy flat symbols (`faithfulness`,
`answer_relevancy`) still import but confirm the current surface via context7
(`resolve-library-id "ragas"` → `query-docs`) before coding — it rev's often.

```python
# Batch evaluation over a dataset (current-style API)
from ragas import evaluate, EvaluationDataset
from ragas.metrics import Faithfulness, ResponseRelevancy, LLMContextPrecisionWithReference, LLMContextRecall
from ragas.llms import LangchainLLMWrapper
from ragas.embeddings import LangchainEmbeddingsWrapper
from langchain_openai import ChatOpenAI, OpenAIEmbeddings

evaluator_llm = LangchainLLMWrapper(ChatOpenAI(model="gpt-4o-mini"))
evaluator_emb = LangchainEmbeddingsWrapper(OpenAIEmbeddings())

# each row: user_input, response, retrieved_contexts (list[str]), reference (ground-truth answer)
dataset = EvaluationDataset.from_list(rows)

result = evaluate(
    dataset=dataset,
    metrics=[
        Faithfulness(llm=evaluator_llm),
        ResponseRelevancy(llm=evaluator_llm, embeddings=evaluator_emb),
        LLMContextPrecisionWithReference(llm=evaluator_llm),
        LLMContextRecall(llm=evaluator_llm),
    ],
)
print(result)                 # aggregate scores
df = result.to_pandas()       # per-sample; sort by faithfulness asc to find hallucinations
```

```python
# Single-sample scoring (fast iteration / unit-test style)
from ragas.dataset_schema import SingleTurnSample
from ragas.metrics import Faithfulness
sample = SingleTurnSample(
    user_input="When was the first Super Bowl?",
    response="The first Super Bowl was held on Jan 15, 1967.",
    retrieved_contexts=["The First AFL–NFL World Championship Game was played on January 15, 1967 ..."],
)
score = await Faithfulness(llm=evaluator_llm).single_turn_ascore(sample)
```

Notes: `context_recall` and reference-based `context_precision` need a `reference`; the
`WithoutReference` precision variant judges relevance to the query alone. Pin the judge model and
version — changing it shifts scores and breaks comparability across runs.

Alternatives to be aware of: **DeepEval** (pytest-native, RAG + agent metrics), **TruLens**,
**promptfoo** (config-driven, good for CI red-teaming), LlamaIndex's evaluators. RAGAS is the most
common RAG-specific choice; pick one and keep the judge fixed.

## Building a gold set

The eval is only as good as its data. Aim for **30–100 items** to start, grown from reality:

1. **Source from real query logs**, not invented questions — representativeness beats volume.
2. Each item: `question`, `reference` answer (for recall/precision-with-reference), and the set of
   `relevant_chunk_ids` (for retrieval metrics). Label relevance graded (0/1/2) if you can — unlocks
   nDCG.
3. Cover the distribution: easy lookups, multi-hop, out-of-scope (the system should *abstain* — add
   "should refuse" cases), and known past failures (regression cases).
4. Freeze it, version it in git. Re-label when the corpus changes materially.
5. Consider RAGAS/LlamaIndex **synthetic test-set generation** to bootstrap, then human-review — never
   ship a fully synthetic gold set unaudited.

## CI gating

Make quality a merge gate so no chunking/model/prompt change silently regresses:

```
Eval-in-CI checklist:
- [ ] Retrieval metrics (recall@k, nDCG) computed on every PR — fast, deterministic, no LLM cost
- [ ] RAGAS on a fixed sample (e.g. 50 items), pinned judge model + version
- [ ] Thresholds fail the build (e.g. recall@10 ≥ 0.85, faithfulness ≥ 0.90) — tune to your baseline
- [ ] Report per-metric deltas vs main; block on regressions beyond noise
- [ ] Repeat LLM-judged metrics 2–3× and average — RAGAS scores have run-to-run variance
- [ ] Log the failing samples, not just the aggregate, so the diff is actionable
```

## Debugging triage tree

Start from the symptom; the metrics localize the stage.

```
Bad answers?
├─ Measure context recall (RAGAS) / recall@k (gold set)
│   ├─ LOW  → RETRIEVAL problem — the answer text was never fetched:
│   │        • dense-only? → add BM25 (hybrid + RRF)
│   │        • chunks too small / missing referent? → bigger chunks, Contextual Retrieval
│   │        • wrong embedding model or missing query/passage prefixes? → fix & re-index
│   │        • ANN recall capped? → raise ef_search/nprobe, check index params
│   └─ HIGH → retrieval is fine; look downstream ↓
├─ Faithfulness LOW (recall HIGH) → GENERATION problem — model ignores/oversteps context:
│        • context too long / key chunk buried? → rerank, cut top-k, reorder (strong first & last)
│        • prompt doesn't instruct "answer only from context & cite"? → fix the prompt
│        • too many near-duplicate chunks crowding out the answer? → dedup / MMR
├─ Answer relevancy LOW → question misread or query rewriting mangled it → check rewrite/HyDE step
└─ Context precision LOW (recall OK) → too much noise → rerank harder, lower top-k, add MMR
```

Golden rule: **never tune the prompt to fix what is actually a recall problem.** Confirm the evidence
is in the context first (context recall), *then* work on generation.
