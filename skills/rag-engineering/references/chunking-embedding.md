# Chunking & Embedding

Two coupled decisions that set the ceiling on everything downstream. Bad chunks or a mismatched
embedding model cannot be recovered by any reranker.

## Contents
- [Chunking strategies](#chunking-strategies)
- [Chunk size & overlap](#chunk-size--overlap)
- [Structure-aware chunking (recommended default)](#structure-aware-chunking-recommended-default)
- [Embedding model selection](#embedding-model-selection)
- [Matching query and document embeddings](#matching-query-and-document-embeddings)
- [Dimensions, cost, storage](#dimensions-cost-storage)
- [Failure modes](#failure-modes)

## Chunking strategies

| Strategy | How | Use when | Cost |
|----------|-----|----------|------|
| Fixed-size | Split every N tokens, fixed overlap | Uniform prose, prototypes | Trivial |
| Recursive character | Split on a priority list of separators (`\n\n` → `\n` → `. ` → ` `) until under size | General text — the sane default splitter | Trivial |
| Structure-aware | Split on document structure: Markdown headings, HTML tags, code blocks, PDF sections | Docs with real structure (most enterprise corpora) | Low |
| Semantic | Embed sentences, cut where adjacent-sentence similarity drops | Dense unstructured text where topics drift mid-page | High (embeds twice) |
| Late chunking | Embed the whole doc, then pool per-chunk from token embeddings | Long-context embedding models; preserves cross-chunk context | Medium |

**Default: recursive character splitting *within* structure-aware boundaries.** Split on headings
first (never merge two sections into one chunk), then recursively subdivide oversized sections.
Semantic chunking sounds better than it usually tests — measure before paying for it.

## Chunk size & overlap

- **Size ~ 300–800 tokens** (start ~500). Too small ⇒ context fragments, the model can't see the
  whole idea, recall suffers. Too large ⇒ one embedding averages many topics, precision suffers and
  you waste context budget. Anthropic's Contextual Retrieval work used ~800-token chunks.
- **Overlap 10–15%** (~50–100 tokens). Overlap keeps a fact that straddles a boundary retrievable
  from either chunk. More overlap = more duplication and cost with diminishing returns.
- **Tune per corpus.** Short FAQ answers want small chunks; legal/technical prose wants larger.
  Sweep {256, 512, 1024} against your retrieval eval (recall@k) — it's a 3-point experiment, not a
  guess.
- **Always attach metadata** to each chunk: `doc_id`, `title`, `section`/heading path, `date`,
  `source_url`. This powers filtering, citations, and Contextual Retrieval.

```python
# Structure-aware + recursive, with metadata. Illustrative (LangChain-style).
from langchain_text_splitters import MarkdownHeaderTextSplitter, RecursiveCharacterTextSplitter

header_splitter = MarkdownHeaderTextSplitter(
    headers_to_split_on=[("#", "h1"), ("##", "h2"), ("###", "h3")]
)
sections = header_splitter.split_text(markdown_doc)  # keeps heading path in metadata

sub = RecursiveCharacterTextSplitter(
    chunk_size=512, chunk_overlap=64,          # tokens if you pass a token length_function
    separators=["\n\n", "\n", ". ", " ", ""],
)
chunks = []
for s in sections:
    for piece in sub.split_text(s.page_content):
        chunks.append({"text": piece, "meta": {**s.metadata, "doc_id": doc_id, "title": title}})
```

## Structure-aware chunking (recommended default)

Rules that prevent the most common recall bugs:

- Never split inside a code block, table, or list item — retrieve them whole.
- Prepend the heading path to each chunk's text (`"Billing > Refunds > ...\n<chunk>"`) so the
  embedding and BM25 both see the topic. This is a poor-man's Contextual Retrieval and nearly free.
- Keep a chunk's parent section id so you can optionally expand to the full section at answer time
  ("small-to-big" / parent-document retrieval): retrieve on small chunks, feed the model the larger
  parent for context.

## Embedding model selection

Do not paste a model ID from memory — the leaderboard moves. Pick by:

1. **Task = retrieval/asymmetric** (short query ↔ long passage), not STS. Check the **retrieval**
   column of MTEB (huggingface.co/spaces/mteb/leaderboard), not the overall average.
2. **Domain & language** — code, legal, biomedical, or multilingual corpora need a model trained
   for them. A general English model on Korean or code will quietly under-retrieve.
3. **Hosted vs self-hosted** — API (OpenAI `text-embedding-3-*`, Voyage `voyage-3.x`, Cohere
   `embed-*`) = zero ops, per-token cost, data leaves your network. Self-hosted (BGE, E5,
   `nomic-embed`, GTE, Jina) = free at scale, private, you run the GPU.
4. **Max sequence length** ≥ your chunk size + the context prefix, or the tail gets truncated
   silently.
5. **Matryoshka / truncatable dims** (e.g. `text-embedding-3-large` supports shortening) let you
   trade recall for storage without re-embedding.

Fetch current hosted model IDs before coding:

```bash
# OpenAI embedding models
curl -s https://api.openai.com/v1/models -H "Authorization: Bearer $OPENAI_API_KEY" \
  | jq -r '.data[].id' | grep embedding
# Voyage / Cohere: check their model docs pages for the current generation.
```

Representative options (verify the generation is current before use):

| Model | Host | Dim | Notes |
|-------|------|-----|-------|
| `text-embedding-3-large` | OpenAI API | up to 3072 (truncatable) | Strong general baseline, dims tunable |
| `text-embedding-3-small` | OpenAI API | 1536 | Cheap, good enough for many apps |
| `voyage-3` family | Voyage API | 1024+ | Top retrieval scores, code/finance/law variants |
| `embed-v3` / multilingual | Cohere API | 1024 | Pairs natively with Cohere Rerank |
| BGE / GTE / E5-large | Self-host | 768–1024 | Open weights, use provided `query:`/`passage:` prefixes |
| `nomic-embed-text` | Self-host / Ollama | 768 | Long context (8k), local-friendly |

## Matching query and document embeddings

The single most common silent embedding bug: **encode queries and documents inconsistently.**

- Use the **same model** for both sides. Mixing models or generations makes cosine similarity
  meaningless.
- If the model is **asymmetric / instruction-tuned**, apply its required prefixes: e.g. E5/BGE want
  `"query: ..."` for queries and `"passage: ..."` for documents; some models take a task
  instruction string. Skipping this can drop recall by 10–20 points.
- Normalize vectors if the model expects cosine (most do) — then inner product == cosine.
- Re-embed the **entire** corpus when you change the model or its prefixes. A half-migrated index is
  worse than either model alone.

## Dimensions, cost, storage

- Storage ≈ `n_chunks × dim × 4 bytes` (float32); HNSW graph adds ~1.5–2×. 1M chunks × 1024 dim ≈
  4 GB raw + index. Budget RAM accordingly (HNSW is memory-resident).
- **Quantize** to cut cost: scalar/int8 (~4× smaller, tiny recall loss) or binary (~32× smaller,
  larger loss, rerank to recover). Most stores support this natively.
- Smaller dims (via Matryoshka truncation) shrink storage and speed search — sweep recall@k to find
  the knee before committing.

## Failure modes

- **Chunks too small** → fragmented ideas, low recall. Enlarge + overlap.
- **Char-count splitting** → sentences cut mid-thought, embeddings noisy. Split on structure.
- **No metadata/heading context** → ambiguous chunks ("it supports X" — what is "it"?). Prepend
  headings; consider Contextual Retrieval (`retrieval-reranking.md`).
- **Model mismatch / missing prefixes** → similarity is noise. One model, correct prefixes, both sides.
- **Chunk > model max length** → silent truncation. Check the tokenizer.
- **Re-embedded only new docs after a model swap** → mixed vector space. Full re-index.
