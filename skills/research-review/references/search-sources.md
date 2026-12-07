# Search Sources — APIs, Queries, Citation-Graph Walking

Concrete query syntax, live API endpoints, rate limits, and a multi-source protocol. Verify any
result you cite against the live record — this file gives you *how to fetch*, not cached facts.

## Contents
- [Multi-source protocol](#multi-source-protocol) — the order to search in
- [arXiv API](#arxiv-api) — preprint full-text query
- [Semantic Scholar Graph API](#semantic-scholar-graph-api) — citation graph, tldr, bulk
- [OpenReview API](#openreview-api) — peer reviews & scores
- [Google Scholar](#google-scholar) — widest recall, no official API
- [Papers with Code — DEAD](#papers-with-code--dead-use-the-archive) — shutdown + alternatives
- [Citation-graph walking](#citation-graph-walking) — backward & forward
- [Dedup & bookkeeping](#dedup--bookkeeping)

## Multi-source protocol

Run these in order; each covers a blind spot of the others.

```
1. Scope     → write 2–3 query variants (synonyms across communities: "retrieval-augmented" vs
               "memory-augmented" vs "open-book"). List candidate arXiv categories (cs.CL, cs.LG, cs.AI).
2. Broad     → arXiv full-text + Semantic Scholar relevance search. Collect top ~20–40 each.
3. Surveys   → explicitly find review/survey papers ("a survey", "a review", "systematic review").
               A recent good survey is a pre-built, curated candidate set — mine its references.
4. Anchors   → pick 1–3 anchor papers (seminal or highest influentialCitationCount).
5. Graph     → walk backward (references) + forward (citations) from each anchor (see below).
6. Authors   → pull anchor authors; scan their last ~2 yrs of papers (S2 author endpoint).
7. Reviews   → for venue papers, pull OpenReview reviews — free expert critique + weaknesses.
8. Dedup     → merge by arXiv-id / DOI / normalized title. Record citation count + venue + year.
9. Saturate  → repeat 5 until a hop yields only papers you already have. THEN stop. Log what you capped.
```

## arXiv API

Base: `http://export.arxiv.org/api/query` — returns **Atom XML**. Best for the newest ML/CS preprints
and full-text field search. No citation counts (pair with Semantic Scholar for those).

Query params: `search_query`, `id_list`, `start`, `max_results`, `sortBy` (`relevance` |
`lastUpdatedDate` | `submittedDate`), `sortOrder`.

Field prefixes in `search_query`: `ti:` title, `abs:` abstract, `au:` author, `cat:` category,
`all:` everything. Booleans: `AND`, `OR`, `ANDNOT`; group with `%28 %29`; phrase with `%22...%22`.

```bash
# Recent LLM-agent papers in cs.CL, newest first
curl -s 'http://export.arxiv.org/api/query?search_query=cat:cs.CL+AND+abs:%22language+model+agent%22&sortBy=submittedDate&sortOrder=descending&max_results=25'

# Fetch specific papers by id (mixes new + versioned ids fine)
curl -s 'http://export.arxiv.org/api/query?id_list=2005.11401,1706.03762'
```

- Be polite: ~1 request / 3s; page with `start`/`max_results` (cap ~2000/query).
- Python wrapper `arxiv` (PyPI, `lukasschwab/arxiv.py`) handles paging/parsing if you prefer.
- arXiv id ↔ everything: use the id to cross-look-up citation counts on Semantic Scholar
  (`arXiv:2005.11401` is a valid S2 paper id).

## Semantic Scholar Graph API

Base: `https://api.semanticscholar.org/graph/v1`. 225M+ papers, 2.8B+ citation edges. This is your
citation-graph engine and the source for `tldr` (auto one-line summary) and `influentialCitationCount`
(better novelty/impact signal than raw citations). Free API key raises limits; get one from their site.

Key endpoints:
- `GET /paper/search?query=...&fields=...&limit=` — relevance search, up to 1,000 results.
- `GET /paper/search/bulk?query=...` — boolean-filter bulk, up to 10M, sortable by citations/date,
  paginated (no relevance ranking — use for exhaustive sweeps).
- `GET /paper/{id}?fields=...` — one paper. `id` can be S2 id, `arXiv:XXXX`, `DOI:XXXX`, `CorpusId:N`.
- `GET /paper/{id}/citations?fields=...` — **forward** graph (papers citing this).
- `GET /paper/{id}/references?fields=...` — **backward** graph (papers this cites).
- `POST /paper/batch` (body `{"ids":[...]}`, `?fields=...`) — up to many papers at once; now has
  parity with the single-paper endpoint incl. `citations`,`references`,`authors`.
- `GET /author/{id}/papers?fields=...` and `POST /author/batch` — author publication lists.

Useful `fields`: `title,year,venue,citationCount,influentialCitationCount,isOpenAccess,openAccessPdf,externalIds,abstract,tldr,authors,publicationDate,fieldsOfStudy`.

```bash
# Search + get the fields that matter for a survey table
curl -s 'https://api.semanticscholar.org/graph/v1/paper/search?query=retrieval+augmented+generation&limit=20&fields=title,year,venue,citationCount,influentialCitationCount,tldr,openAccessPdf'

# Forward citations of an anchor (who built on it) — the path to current SOTA
curl -s 'https://api.semanticscholar.org/graph/v1/paper/arXiv:2005.11401/citations?fields=title,year,venue,citationCount&limit=100'
```

- Rate limit: unauthenticated ~1 req/s (shared pool, throttled); space calls ≥1.1s. With a key you get
  a dedicated higher quota.
- Python: `semanticscholar` package wraps these (`search_paper`, `get_paper_citations`, `bulk=True`).

## OpenReview API

For venues on OpenReview (ICLR, NeurIPS, COLM, many workshops): fetch the **reviews and scores**, not
just the PDF. Reviewers already did soundness/novelty/reproducibility work — read it before you redo it,
and it reveals the weaknesses authors downplay. API v2 base `https://api2.openreview.net`; Python
client `openreview-py` (`openreview.api.OpenReviewClient`, `get_notes(forum=<id>)`). Note rebuttals and
final decisions — they show which criticisms held up.

## Google Scholar

Widest recall (includes theses, tech reports, non-arXiv venues) and the most complete "Cited by" links.
**No official API.** Options: manual browser search; the `scholarly` Python package (unofficial,
brittle, aggressively rate-limited/CAPTCHA'd — never build a pipeline that depends on it). Use Scholar
to *sanity-check recall* ("did my API sweep miss a highly-cited paper?"), not as a programmatic source.

## Papers with Code — DEAD, use the archive

**Meta sunset Papers with Code in July 2025** (≈July 24–25). `paperswithcode.com` now redirects to
Hugging Face; the leaderboard API and the 9,327 benchmark leaderboards are no longer served. **Do not
instruct the user to check Papers with Code.** For historical SOTA leaderboards:

- **Community archive** — JSON dumps at `github.com/paperswithcode/paperswithcode-data` (frozen, not
  updated) and the `pwc-archive` mirror on Hugging Face.
- **Live alternatives** — Hugging Face Trending Papers + specific leaderboards (Open LLM Leaderboard);
  CodeSOTA (independently-verified, narrower coverage); per-benchmark official leaderboards
  (e.g. the benchmark's own GitHub/site). For paper→code links, GitHub search + the arXiv "Code" tab.

## Citation-graph walking

Two directions, two purposes — do both from each anchor:

- **Backward (references)** → the intellectual *foundations*. Tells you what the field takes as given
  and surfaces the seminal papers you must cite. `/paper/{id}/references`.
- **Forward (citations)** → the *follow-ups and current SOTA*. Starting from a seminal paper and
  walking forward is how you reach today's state without knowing today's keywords.
  `/paper/{id}/citations`, sort/filter by `year` and `citationCount`.

Prioritize nodes with high `influentialCitationCount` (S2's measure of citations that actually build on
the work, not perfunctory mentions) — they're the load-bearing papers. Two hops usually saturate a
focused topic; stop when hops return only papers you already have.

## Dedup & bookkeeping

Keep a running table (this becomes the survey's comparison table). Minimum columns:

```
arxiv_id | title | year | venue | citations | influential | code? | source(how found) | status
```

- Dedup key: arXiv-id → DOI → normalized(lowercased, punctuation-stripped) title.
- Record **how** each paper was found (keyword / forward-cite of X / author-scan) — reveals coverage gaps.
- **Log every cap and skip** ("took top 40 by relevance", "did not walk hop-3"). An unlogged truncation
  makes a partial sweep look exhaustive — the exact illusion a survey must avoid.
