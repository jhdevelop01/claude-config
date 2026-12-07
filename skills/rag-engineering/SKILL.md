---
name: rag-engineering
description: >-
  Design, build, debug, and evaluate production RAG (Retrieval-Augmented Generation) pipelines.
  Use when the user is: (1) chunking documents, choosing an embedding model, or picking a vector
  store (pgvector, Qdrant, Chroma, FAISS, Weaviate, Milvus); (2) building retrieval — dense vs
  hybrid (BM25 + dense), reranking (cross-encoder, Cohere Rerank), MMR, query rewriting, HyDE,
  Contextual Retrieval, or GraphRAG; (3) assembling context under a token budget with citations;
  (4) evaluating retrieval or generation quality (RAGAS faithfulness/answer-relevancy/context
  precision & recall, recall@k, MRR, nDCG); (5) debugging bad answers, hallucination, "lost in the
  middle", or poor recall. Not for general prompt/model regression testing (see prompt-evaluation-regression) or agent trajectory eval (agent-evaluation-harness). Triggers on: "RAG", "retrieval augmented", "chunking", "embeddings",
  "vector store", "vector database", "semantic search", "hybrid search", "BM25", "reranker",
  "rerank", "RAGAS", "recall@k", "HyDE", "contextual retrieval", "GraphRAG", "why is my RAG
  hallucinating", "improve retrieval quality".
---

# RAG Engineering

Build retrieval pipelines that put the *right* text in front of the model. Most "the LLM is
hallucinating" bugs are retrieval bugs: the answer was never in the context window. Fix retrieval
first, prompt second.

## Critical: verify APIs against current docs

Embedding model IDs, RAGAS class names, and vector-store client APIs change often and your memory
is stale. Before writing code that names a model or calls a library, confirm it:

- **Embedding models / rerankers**: fetch the current model list (OpenAI, Voyage, Cohere) — do not
  paste a model ID from memory. See `references/chunking-embedding.md`.
- **RAGAS / LlamaIndex / vector clients**: use context7 MCP (`resolve-library-id` → `query-docs`)
  or the library's own docs. RAGAS renamed most metrics to PascalCase classes and a
  `SingleTurnSample` / `EvaluationDataset` API — the old flat `faithfulness` symbols still import
  but the class API is current. See `references/evaluation-ragas.md`.

## The pipeline, and where each decision lives

```
Documents → [1] Chunk → [2] Embed → [3] Index (vector store)
Query → [4] (rewrite/HyDE) → [5] Retrieve (dense/hybrid) → [6] Rerank → [7] Assemble context → LLM
                                                                                    ↓
                                                                    [8] Evaluate (offline + online)
```

| Stage | Decision | Default that rarely bites you | Deep dive |
|-------|----------|-------------------------------|-----------|
| 1 Chunk | size / strategy | Structure-aware split, ~500 tokens, 10–15% overlap | `references/chunking-embedding.md` |
| 2 Embed | which model | A current top-MTEB retrieval model; match query & doc encoders | `references/chunking-embedding.md` |
| 3 Index | which store | pgvector if you have Postgres; Qdrant if you don't | `references/vector-stores.md` |
| 4 Query | rewrite? | Skip until eval shows recall gaps; then HyDE/multi-query | `references/retrieval-reranking.md` |
| 5 Retrieve | dense vs hybrid | Hybrid (BM25 + dense) — it beats dense-only on most corpora | `references/retrieval-reranking.md` |
| 6 Rerank | cross-encoder? | Yes for anything user-facing: retrieve 50–150, rerank to 5–20 | `references/retrieval-reranking.md` |
| 7 Assemble | token budget | Best chunk first AND last; dedup; always attach source IDs | below |
| 8 Evaluate | which metrics | RAGAS (gen) + recall@k/nDCG (retrieval), on a fixed gold set | `references/evaluation-ragas.md` |

## Start here: a strong default pipeline

Build this first, measure it, then improve the stage your eval flags. Do **not** hand-tune all
eight stages up front — you'll optimize blind.

```
Baseline RAG checklist:
- [ ] Structure-aware chunks, ~500 tokens, 10–15% overlap, each carries doc title + section metadata
- [ ] One current retrieval embedding model; SAME model for docs and queries
- [ ] Vector store with a metadata filter column (tenant/doc_id/date)
- [ ] Hybrid retrieval: BM25 (lexical) + dense (semantic), fused with RRF
- [ ] Cross-encoder or Cohere reranker: retrieve top-50, rerank to top-5..10
- [ ] Context assembled with citations; token budget enforced; highest-scored chunk NOT buried in the middle
- [ ] A gold eval set (30–100 Q/A/context triples) + RAGAS + recall@k in CI
```

Why hybrid + rerank as the *default*, not an "advanced" add-on: dense retrieval misses exact terms
(error codes, SKUs, names, acronyms); BM25 catches them. A reranker fixes the ordering that top-k
vector similarity gets wrong. Anthropic's Contextual Retrieval study measured the stack directly:
dense-only failed 5.7% of the time → hybrid dropped it to 2.9% → hybrid + rerank to 1.9% (a 67%
reduction). Reranking is the single highest-leverage stage. (`references/retrieval-reranking.md`.)

## Stage 7: context assembly (the part people skip)

Retrieval done well still fails if you dump chunks into the prompt carelessly.

- **Token budget.** Reserve room for the system prompt, the question, and the answer. Count tokens
  (tiktoken / the provider's tokenizer), don't guess by characters. If chunks overflow, drop the
  lowest-reranked ones — never truncate mid-chunk into garbage.
- **Order against "lost in the middle."** LLMs attend most to the start and end of long contexts
  and neglect the middle (Liu et al., 2023). Put the top-ranked chunk first; place the 2nd-best
  **last**; fill the middle with the rest. Don't paste chunks in pure similarity order.
- **Deduplicate.** Overlapping chunks repeat sentences; near-duplicates waste budget and bias the
  model. Dedup by hash or cosine before assembly.
- **Always carry citations.** Attach `[doc_id / title / section]` to each chunk in the prompt and
  instruct the model to cite the ID it used. This is what makes answers auditable and is the hook
  your faithfulness eval needs.

```python
def assemble_context(chunks, max_tokens, count_tokens):
    # chunks: reranked, highest relevance first
    picked, used = [], 0
    for c in chunks:
        t = count_tokens(c.text)
        if used + t > max_tokens:
            break
        picked.append(c); used += t
    # anti "lost in the middle": strongest chunk first, 2nd-strongest last
    if len(picked) > 2:
        picked = [picked[0]] + picked[2:] + [picked[1]]
    return "\n\n".join(
        f"[{c.doc_id}#{c.section}] {c.text}" for c in picked
    )
```

## Advanced techniques — reach for these when eval says to

Add complexity only against a measured gap, not on spec. Rough order of leverage:

1. **Reranking** (biggest, cheapest win) → `references/retrieval-reranking.md`
2. **Anthropic Contextual Retrieval** — prepend an LLM-generated 50–100 token blurb situating each
   chunk in its document *before* embedding & BM25 indexing. Cuts retrieval failures ~35% (embeddings)
   / ~49% (with BM25) on its own. Prompt-cache the document so contextualizing ~800-token chunks
   costs ≈ $1.02 / M doc tokens. → `references/retrieval-reranking.md`
3. **Query rewriting / HyDE / multi-query** — when questions are terse, conversational, or
   vocabulary-mismatched to the corpus. → `references/retrieval-reranking.md`
4. **GraphRAG** — when answers require multi-hop reasoning across entities ("what connects X and
   Y?") that flat chunk retrieval can't stitch. Heavier to build; overview + when-to-use in
   `references/retrieval-reranking.md`.

## Common failure modes → fixes

| Symptom | Likely cause | Fix |
|---------|--------------|-----|
| Confident but wrong answers | Answer not in retrieved context | Measure **context recall** first; fix retrieval (hybrid + rerank) before touching the prompt |
| Misses exact terms (codes, names, SKUs) | Dense-only retrieval | Add BM25 → hybrid + RRF |
| Right doc retrieved, wrong answer | "Lost in the middle" / too many chunks | Rerank, cut top-k, reorder (strongest first & last) |
| Recall good, precision bad (noisy context) | top-k too high, no rerank | Retrieve wide, rerank narrow (50→5) |
| Query & doc embeddings mismatched | Different or asymmetric models | One model family; use its query/document prefixes if it has them |
| Answers span sections but chunks don't | Chunks too small / no overlap / structure ignored | Larger structure-aware chunks + overlap; Contextual Retrieval |
| Good chunks, bad boundaries (cut mid-sentence) | Fixed-size char split | Split on structure (headings/sentences), not raw character counts |
| Metric says great, users unhappy | Eval set unrepresentative | Rebuild gold set from real query logs; add online feedback |

Full triage tree with diagnostics in `references/evaluation-ragas.md`.

## Evaluate — or you're flying blind

You cannot improve what you don't measure, and RAG has **two** things to measure separately:

- **Retrieval** (did we fetch the right chunks?): recall@k, precision@k, MRR, nDCG@k against a gold
  set of (query → relevant chunk IDs). Cheap, deterministic, run on every change.
- **Generation** (did we answer well from what we fetched?): RAGAS —
  - **faithfulness**: is every claim grounded in the retrieved context? (hallucination detector)
  - **answer relevancy**: does the answer address the question?
  - **context precision**: are the retrieved chunks relevant / well-ranked?
  - **context recall**: did retrieval get everything the reference answer needs?

The **faithfulness ↓ + context recall ↓** combination localizes the bug: low recall ⇒ retrieval
problem; high recall but low faithfulness ⇒ generation/prompt problem. Setup, code, and CI wiring in
`references/evaluation-ragas.md`.

## References

- `references/chunking-embedding.md` — chunking strategies (fixed / recursive / semantic /
  structure-aware) with code, chunk-size guidance, embedding model selection & matching, dimensions
  vs cost.
- `references/retrieval-reranking.md` — dense vs hybrid (BM25 + RRF), reranking (cross-encoder /
  Cohere), MMR diversity, query rewriting / HyDE / multi-query, Contextual Retrieval, GraphRAG.
- `references/vector-stores.md` — pgvector / Qdrant / Chroma / FAISS / Weaviate / Milvus comparison,
  HNSW vs IVF indexing, filtering, decision table, starter code.
- `references/evaluation-ragas.md` — RAGAS metrics & current API, retrieval metrics (recall@k / MRR /
  nDCG) with code, building a gold set, CI gating, the debugging triage tree.
