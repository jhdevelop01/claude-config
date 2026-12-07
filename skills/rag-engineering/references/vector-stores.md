# Vector Stores

Pick the store that fits your *operational* reality (existing infra, scale, team), not the one with
the flashiest benchmark. For most teams the answer is "the database you already run."

## Contents
- [Decision table](#decision-table)
- [The four you'll actually consider](#the-four-youll-actually-consider)
- [Indexing: HNSW vs IVF vs flat](#indexing-hnsw-vs-ivf-vs-flat)
- [Metadata filtering](#metadata-filtering)
- [Starter code](#starter-code)
- [Operational gotchas](#operational-gotchas)

## Decision table

| Store | Best when | Deployment | Filtering | Hybrid built-in | Watch out |
|-------|-----------|------------|-----------|-----------------|-----------|
| **pgvector** | You already run Postgres; want one system of record + transactions | Postgres extension | Full SQL `WHERE` (excellent) | Via `pg_search`/`tsvector` + RRF (manual-ish) | Tune `hnsw` params; huge scale needs partitioning |
| **Qdrant** | Dedicated vector DB, no Postgres; rich filtering + hybrid | Docker / cloud / embedded | Rich payload filters (excellent) | Yes (sparse+dense, RRF) | Another service to run |
| **Chroma** | Prototyping, local dev, small corpora | Embedded / local server | Metadata `where` (good) | Limited | Not for large-scale production |
| **FAISS** | Library, max control, offline/batch, research | In-process library | None natively (bolt on) | No | You build persistence, filtering, serving yourself |
| **Weaviate** | Want modules (built-in vectorizers, hybrid, GraphQL) | Docker / cloud | GraphQL filters (good) | Yes (native BM25+dense) | Heavier footprint |
| **Milvus** | Billion-scale, GPU indexing, many index types | Cluster (k8s) / Zilliz cloud | Good | Yes | Operationally heavy for small teams |

## The four you'll actually consider

**pgvector** — the default when Postgres is already in your stack. One backup story, one auth model,
real transactions, and you can `JOIN` embeddings against business tables. Filtering is just SQL, so
it's the best when queries mix metadata + vectors. Scales to millions of rows comfortably with HNSW;
beyond ~tens of millions you'll partition or shard. Enable: `CREATE EXTENSION vector;`

**Qdrant** — the default when you *don't* have Postgres and want a purpose-built vector DB. First-class
payload filtering (filters applied *during* HNSW traversal, not naively post-hoc), native hybrid
search with sparse vectors + RRF, quantization built in, an embedded mode for tests. Rust, fast,
predictable memory.

**Chroma** — the default for prototypes and notebooks. `pip install chromadb`, runs in-process,
zero config. Great DX for building/evaluating a pipeline locally. Don't ship it as your
high-traffic production store — graduate to pgvector/Qdrant.

**FAISS** — a *library*, not a database. Fastest raw ANN and the most index variety, but it gives you
vectors-in-memory and nothing else: no metadata filtering, no persistence, no server, no updates
without rebuild. Use it for batch/offline similarity, research, or as the ANN core inside your own
service. For app-level RAG, prefer a real store.

## Indexing: HNSW vs IVF vs flat

ANN indexes trade recall for speed. Know the two knobs:

- **Flat (brute force)** — exact, 100% recall, O(n) per query. Fine up to ~10k–100k vectors or for a
  ground-truth baseline in eval.
- **HNSW** (graph) — the modern default. Fast, high recall, incremental inserts. Memory-resident and
  RAM-hungry. Knobs: `m` (graph degree, 16–64), `ef_construction` (build quality, 100–400), and the
  **query-time** `ef_search`/`hnsw.ef` (higher = better recall, slower). Tune `ef_search` against
  your recall@k target — this is the recall/latency dial you'll actually turn.
- **IVF / IVF-PQ** (inverted lists + optional product quantization) — trains clusters, probes
  `nprobe` of them per query. Lower memory (esp. with PQ), needs a training step and periodic
  retraining as data grows. Good for very large corpora where HNSW RAM is prohibitive.

Rule of thumb: **HNSW** for <~10M vectors and low latency; **IVF-PQ** or Milvus/GPU for hundreds of
millions+. Always benchmark recall@k on *your* data — default index params often sit at ~0.9 recall,
which silently caps your whole pipeline.

## Metadata filtering

Non-negotiable for real apps: filter by `tenant_id` (multi-tenancy/security), `doc_id`, `date`,
`language`, `access_level`. Two ways it's implemented, and the difference matters:

- **Pre/inline filtering** (Qdrant, pgvector via SQL): the filter constrains the ANN search itself —
  correct results even when the filter is very selective.
- **Post-filtering** (naive): retrieve top-k then drop non-matching → can return **fewer than k** (or
  zero) when the filter is selective. Avoid stores/paths that only post-filter for tight filters.

Index your filter columns. In pgvector, a partial or composite index on the filter + the HNSW index
together keeps selective tenant queries fast.

## Starter code

```python
# pgvector — schema + HNSW + hybrid-ready
# CREATE EXTENSION IF NOT EXISTS vector;
# CREATE TABLE chunks (
#   id bigserial PRIMARY KEY, doc_id text, section text, text text,
#   ts tsvector, embedding vector(1024)
# );
# CREATE INDEX ON chunks USING hnsw (embedding vector_cosine_ops)
#   WITH (m = 16, ef_construction = 200);
# CREATE INDEX ON chunks USING gin (ts);      -- for BM25-ish lexical side
# SET hnsw.ef_search = 100;                    -- query-time recall knob

import psycopg
def search(conn, q_emb, tenant, k=50):
    return conn.execute(
        "SELECT id, doc_id, section, text "
        "FROM chunks WHERE doc_id = ANY(%s) "     # inline metadata filter
        "ORDER BY embedding <=> %s LIMIT %s",     # <=> = cosine distance
        (tenant_docs(tenant), q_emb, k),
    ).fetchall()
```

```python
# Qdrant — collection + filtered search
from qdrant_client import QdrantClient, models
c = QdrantClient(url="http://localhost:6333")
c.create_collection(
    "chunks",
    vectors_config=models.VectorParams(size=1024, distance=models.Distance.COSINE),
)
hits = c.query_points(
    "chunks", query=q_emb, limit=50,
    query_filter=models.Filter(must=[                     # applied during search
        models.FieldCondition(key="tenant", match=models.MatchValue(value=tenant))
    ]),
).points
```

```python
# Chroma — prototyping
import chromadb
col = chromadb.Client().create_collection("chunks")
col.add(ids=ids, embeddings=embs, documents=texts, metadatas=metas)
col.query(query_embeddings=[q_emb], n_results=50, where={"tenant": tenant})
```

Verify current client method names via context7 (`resolve-library-id` → `query-docs`) before
committing — these clients rev their APIs.

## Operational gotchas

- **Recall is a config, not a given.** Default HNSW/IVF params often yield ~0.9 recall. Measure
  recall@k vs a flat/brute-force baseline on your data and raise `ef_search`/`nprobe` until it's
  where you need it.
- **RAM.** HNSW holds the graph in memory; size the box for `vectors + index (~1.5–2×)`. Quantize
  (int8/binary) to fit, then rerank to recover the lost recall.
- **Updates.** HNSW inserts are cheap; deletes often just tombstone → rebuild/compact periodically.
  IVF needs retraining as the distribution shifts.
- **Distance metric must match the embedding model** (cosine for normalized embeddings, usually).
  Mismatch silently degrades ranking.
- **Don't over-provision early.** Start on pgvector/Qdrant single-node; migrate to Milvus/sharding
  only when metrics (latency p99, RAM, corpus size) force it.
