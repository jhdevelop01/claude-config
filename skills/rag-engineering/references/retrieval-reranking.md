# Retrieval, Reranking & Advanced Techniques

Retrieval is where most RAG quality is won or lost. Order of leverage: **hybrid > rerank > query
rewriting > contextual retrieval > graph**. Add each only against a measured gap.

## Contents
- [Dense vs hybrid retrieval](#dense-vs-hybrid-retrieval)
- [Hybrid fusion (RRF)](#hybrid-fusion-rrf)
- [Reranking](#reranking)
- [MMR — diversity](#mmr--diversity)
- [Query rewriting, HyDE, multi-query](#query-rewriting-hyde-multi-query)
- [Anthropic Contextual Retrieval](#anthropic-contextual-retrieval)
- [GraphRAG overview](#graphrag-overview)
- [Putting it together](#putting-it-together)

## Dense vs hybrid retrieval

- **Dense** (vector similarity): matches meaning, robust to paraphrase, but misses exact tokens it
  never learned to embed distinctly — error codes, SKUs, proper nouns, rare acronyms.
- **Sparse / lexical** (BM25): exact term matching, unbeatable on identifiers and keywords, but
  blind to synonyms and paraphrase.
- **Hybrid** = run both, fuse the results. Strictly dominates either alone on most real corpora
  because query intent is mixed. **Make hybrid your default**, not an optimization.

Evidence: Anthropic's Contextual Retrieval experiments — dense-only retrieval failed **5.7%** of the
time; adding BM25 (hybrid) cut failures to **2.9%** (a 49% reduction vs the contextual-embeddings
baseline path); adding a reranker took it to **1.9%** (67% reduction). Hybrid and rerank are the two
cheapest large wins.

## Hybrid fusion (RRF)

Reciprocal Rank Fusion combines ranked lists without needing to calibrate score scales between BM25
and cosine (their scores aren't comparable — never just add them).

```python
def rrf(dense_ranked, sparse_ranked, k=60, top_n=50):
    # each *_ranked: list of doc_ids in best-first order
    scores = {}
    for ranking in (dense_ranked, sparse_ranked):
        for rank, doc_id in enumerate(ranking):
            scores[doc_id] = scores.get(doc_id, 0) + 1.0 / (k + rank + 1)
    return sorted(scores, key=scores.get, reverse=True)[:top_n]
```

`k=60` is the standard constant. Many vector stores (Qdrant, Weaviate, pgvector via extensions,
Elasticsearch/OpenSearch) offer hybrid + RRF natively — prefer the built-in when available. Retrieve
~50–100 candidates from *each* retriever before fusing; you'll rerank them next.

## Reranking

A cross-encoder scores each (query, chunk) **pair jointly** — far more accurate than the
bi-encoder cosine that vector search uses, because it attends across query and chunk together. It's
too slow to run over the whole corpus, so the pattern is fixed: **retrieve wide, rerank narrow.**

```
retrieve top-50..150 (hybrid)  →  rerank  →  keep top-5..20 for the LLM
```

| Reranker | Type | Notes |
|----------|------|-------|
| Cohere Rerank (`rerank-v3.x`) | Hosted API | Strong, multilingual, trivial to call; per-query cost |
| `bge-reranker-v2-m3` / large | Self-host cross-encoder | Open weights, GPU; excellent quality |
| Jina / Voyage rerank | Hosted API | Competitive alternatives |
| `ms-marco-MiniLM` cross-encoder | Self-host, small | Cheap/CPU-ok baseline |

```python
# Cohere Rerank — verify the current model id before use.
import cohere
co = cohere.Client(api_key)
hits = hybrid_retrieve(query, top_n=100)          # wide
r = co.rerank(model="rerank-v3.5", query=query,
              documents=[h.text for h in hits], top_n=8)
reranked = [hits[x.index] for x in r.results]     # narrow, reordered
```

```python
# Self-hosted cross-encoder (sentence-transformers)
from sentence_transformers import CrossEncoder
ce = CrossEncoder("BAAI/bge-reranker-v2-m3")
scores = ce.predict([(query, h.text) for h in hits])
reranked = [h for _, h in sorted(zip(scores, hits), key=lambda x: -x[0])][:8]
```

Anthropic's setup: rerank top **150 → 20**. Rerank almost always pays for itself on user-facing RAG;
it's the highest-leverage single addition after hybrid.

## MMR — diversity

Maximal Marginal Relevance trades relevance against novelty so you don't feed the model five
near-identical chunks. Useful for broad/summarization queries; skip for precise factoid lookups
(you *want* the redundant confirmations there).

`MMR = argmax[ λ·sim(q, d) − (1−λ)·max_{d'∈S} sim(d, d') ]`, λ≈0.5–0.7. Most frameworks expose it as
a search type (`search_type="mmr"`). Use it *before* or *instead of* rerank when redundancy, not
ordering, is the problem.

## Query rewriting, HyDE, multi-query

When recall is low because the *query* is the problem — terse, conversational, or using different
vocabulary than the corpus — transform it before retrieving.

- **Query rewriting / expansion**: an LLM rewrites the raw query into a fuller search query;
  essential for multi-turn chat (resolve "it"/"that" against history into a standalone query).
- **Multi-query**: generate 3–5 paraphrases, retrieve for each, union + dedup (then RRF/rerank).
  Cheap recall boost for ambiguous questions.
- **HyDE** (Hypothetical Document Embeddings): ask an LLM to *draft a hypothetical answer*, embed
  **that** (not the question), and retrieve against it — a fake answer sits closer in embedding
  space to real answer passages than a short question does. Wins when questions and passages have a
  vocabulary gap; costs one extra LLM call and can drift on niche topics.

```python
def hyde_retrieve(query, llm, embed, search):
    hypo = llm(f"Write a short passage that answers: {query}")  # may be wrong; that's fine
    return search(embed(hypo), top_n=50)
```

Cost/latency is real (extra LLM calls on the query path) — gate these behind eval showing a recall
gap, don't enable by default.

## Anthropic Contextual Retrieval

Problem: a chunk like *"The revenue grew 3%"* loses its referent (which company? which quarter?)
once separated from its document, so both embeddings and BM25 fail to match it. Fix: **prepend a
short, LLM-generated context blurb to each chunk before indexing.**

Method (per Anthropic, anthropic.com/news/contextual-retrieval):
1. For each chunk, prompt a cheap model (they used Claude 3 Haiku) with the **whole document** + the
   chunk: *"Please give a short succinct context to situate this chunk within the overall document
   for the purposes of improving search retrieval. Answer only with the succinct context and nothing
   else."*
2. It returns **50–100 tokens** situating the chunk (e.g. *"This chunk is from ACME's Q2 2023 10-Q,
   discussing YoY revenue…"*).
3. Prepend that to the chunk text, then **embed it AND index it in BM25** → "Contextual Embeddings"
   + "Contextual BM25".

Results (retrieval failure rate, lower is better): Contextual Embeddings alone **−35%** (5.7%→3.7%);
+ Contextual BM25 **−49%** (→2.9%); + reranking **−67%** (→1.9%).

Cost is manageable via **prompt caching**: cache the document once, reuse across all its chunks →
≈ **$1.02 per million document tokens** to contextualize (800-token chunks, 8k-token docs, ~100
tokens context each). Retrieve **top-20** for best results (beat top-5/top-10).

```python
CTX_PROMPT = (
  "<document>{doc}</document>\n"
  "Here is a chunk we want to situate within the whole document:\n"
  "<chunk>{chunk}</chunk>\n"
  "Please give a short succinct context to situate this chunk within the overall "
  "document for the purposes of improving search retrieval of the chunk. "
  "Answer only with the succinct context and nothing else."
)
# Use provider prompt caching on {doc} so all chunks of a document reuse the cached prefix.
context = llm(CTX_PROMPT.format(doc=doc_text, chunk=chunk_text))
indexed_text = context + "\n\n" + chunk_text   # embed this AND feed to BM25
```

When to use: documents where chunks lose critical referents (financial filings, technical manuals,
codebases). It's a preprocessing cost paid once at index time — high ROI when you're already running
hybrid + rerank.

## GraphRAG overview

Flat chunk retrieval can't answer questions whose evidence is **spread across many documents** or
needs **multi-hop** reasoning ("How is person X connected to project Y?", "What are the themes across
all incident reports?"). GraphRAG (Microsoft's variant is the reference) instead:

1. Uses an LLM to extract **entities + relationships** from chunks → a knowledge graph.
2. **Community detection** (e.g. Leiden) clusters the graph; the LLM writes summaries per community.
3. At query time: **local** search traverses the graph around relevant entities; **global** search
   maps/reduces over community summaries for corpus-wide questions.

Trade-off: much higher indexing cost (many LLM calls to build the graph) and complexity. Reach for
it only when questions are genuinely relational/global and you've confirmed vector+hybrid RAG can't
answer them. For most Q&A over docs, it's overkill — hybrid + rerank + contextual retrieval covers it.

## Putting it together

```python
def retrieve(query, *, use_hyde=False):
    q = rewrite_with_history(query)                      # multi-turn → standalone
    q_emb = embed(hyde_answer(q) if use_hyde else q)     # HyDE only if eval justifies it
    dense  = vector_search(q_emb, top_n=100)
    sparse = bm25_search(q, top_n=100)
    fused  = rrf([h.id for h in dense], [h.id for h in sparse], top_n=100)
    reranked = rerank(query, fetch(fused))               # cross-encoder / Cohere
    return reranked[:8]                                  # → context assembly (SKILL.md stage 7)
```

Build this, then A/B each stage against `references/evaluation-ragas.md` metrics. Turn off any stage
that doesn't move recall@k / faithfulness on your gold set — complexity you can't measure is
complexity that will rot.
