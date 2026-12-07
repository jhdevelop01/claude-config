---
name: research-review
description: >-
  Survey and critically review ML/LLM research literature — find the right papers, read them
  structurally, synthesize a related-work / survey section, and judge a paper's claims. Use when the
  user is: (1) searching for papers or prior art (arXiv, Semantic Scholar, Google Scholar, OpenReview,
  the Papers-with-Code archive) and needs queries, filters, or a citation-graph strategy; (2) reading
  or summarizing a paper and wants a problem/contribution/method/experiments/limitations/reproducibility
  breakdown; (3) writing a literature survey or related-work section — clustering by theme, tracing a
  method's lineage, building a comparison table; (4) reviewing or refereeing a paper for soundness,
  novelty, reproducibility, and baseline fairness. Triggers on "literature review", "survey papers",
  "related work", "find papers on", "prior art", "read this paper", "summarize this paper", "review
  this paper", "is this paper sound", "arxiv", "semantic scholar", "citation graph", "논문 리뷰",
  "문헌 조사", "선행연구". Not for generating new research ideas or designing experiments (see
  research-ideation-experiment-design), and not for running quantitative model/prompt/agent evaluation
  — that is prompt-evaluation-regression and agent-evaluation-harness. Reach for this whenever someone needs to round up, 조사, or make sense of
  the papers on a topic — even if they don't call it a "literature review" or "survey" — before
  reading a stack of papers by hand; a structured pass extracts more and misses less.
---

# Research Review — Literature Survey · Paper Review

Turn a pile of papers into a defensible understanding: **find** the right ones, **read** each one
structurally, **synthesize** across them, and **judge** what to trust. The failure mode this skill
prevents is the confident summary built from abstracts and a skimmed intro — it inherits the paper's
own framing, misses the caveats buried in §5, and cites a "SOTA" number measured under a different
protocol.

Four jobs, do them in order for a survey; jump straight to one for a single paper:

| Job | You have | You want | Section |
|-----|----------|----------|---------|
| **Search** | a topic / question | a ranked, deduped candidate set | [below](#1-search--build-the-candidate-set) + `references/search-sources.md` |
| **Read** | one paper | a structured extraction you can cite | [below](#2-read--structured-extraction) + `references/paper-reading-template.md` |
| **Synthesize** | N papers read | clusters, a lineage, a comparison table | [below](#3-synthesize--survey--related-work) |
| **Review** | one paper + a decision | a scored verdict with evidence | [below](#4-review--critical-appraisal) + `references/review-rubric.md` |

## Critical: verify every source before you cite it

Your memory of the literature is stale and lossy — dates, author lists, venues, and especially
**benchmark numbers** drift or are misremembered. Two hard rules:

- **Never state a paper's result, year, or venue from memory.** Fetch it. A wrong number in a survey
  propagates. Pull the abstract/PDF (arXiv, Semantic Scholar) or the metadata record before writing it down.
- **Papers with Code is gone.** Meta sunset it in July 2025; `paperswithcode.com` now redirects to
  Hugging Face and the leaderboard API is dead. Do not tell the user to "check Papers with Code" —
  use the community archive or live alternatives listed in `references/search-sources.md`.

Use WebSearch/WebFetch for live records, and context7 for a library's own docs when a paper ships code.

## 1. Search — build the candidate set

Don't run one query and stop. Recall is the whole game at this stage: a paper you never retrieve is a
gap in the survey you can't see. Search **multiply and by different mechanisms**, then dedup.

```
Search checklist:
- [ ] Keyword search on 2+ engines (arXiv full-text, Semantic Scholar relevance) with 2–3 query variants
- [ ] Find 1–3 "anchor" papers (highly-cited or the obvious seminal work), then walk the citation graph:
      backward (their references = foundations) AND forward (who cites them = follow-ups / SOTA)
- [ ] Pull each anchor's key authors; scan their recent publication list (methods travel with people)
- [ ] Filter by venue + year; note survey/review papers first — they are pre-built candidate sets
- [ ] Deduplicate by title/DOI/arXiv-id; record citation count + venue for each survivor
- [ ] Log what you searched and what you capped/skipped — silent truncation reads as "complete coverage"
```

**Why citation-graph walking, not just keywords:** terminology fragments across communities (the same
idea is "retrieval-augmented", "memory-augmented", "open-book"). Keyword search misses synonym silos;
the citation graph crosses them because authors cite the idea regardless of what they named it. Forward
citations (who cites this anchor) are how you find the *current* state from a *seminal* paper —
Semantic Scholar's `citations` field and OpenReview's citing lists give you this directly.

**Engine cheat-sheet** (queries, fields, rate limits, and the citation-graph API calls in
`references/search-sources.md`):

| Source | Best for | Note |
|--------|----------|------|
| **arXiv API** (`export.arxiv.org/api/query`) | ML/CS preprints, full-text query, newest work | No citation counts; Atom XML; `cat:cs.CL` etc. |
| **Semantic Scholar Graph API** | citation graph, `tldr`, influentialCitationCount, bulk | 225M+ papers; free key; `/paper/search` + `/paper/{id}/citations` |
| **OpenReview API** | peer reviews + scores for ICLR/NeurIPS | Read the *reviews*, not just the paper — free critique |
| **Google Scholar** | widest recall, grey literature, "cited by" | No official API; manual / `scholarly` (fragile, rate-limited) |
| **Papers-with-Code archive** | historical SOTA leaderboards (frozen ≤2025) | Live site dead — see archive links in reference |

**When to stop:** you're done searching when new queries and one more citation-hop return only papers
you've already got (saturation), not when you hit a paper count. A survey that stopped at "top 10 by
keyword" has an unmeasured recall hole.

## 2. Read — structured extraction

Read to **extract**, not to absorb. Fill the six-slot template below for every paper — the slots force
you to find the parts authors bury (limitations, the baseline they didn't run). Full template with
prompts per slot, plus the fast **three-pass method** (5 min triage → 1 hr structure → deep re-implement),
is in `references/paper-reading-template.md`.

The six slots — never skip Limitations or Reproducibility, they're where over-claims hide:

1. **Problem & motivation** — what gap, why it matters, who cares. One sentence.
2. **Core contribution** — the *one* new thing (method / dataset / analysis / theory). If you can't
   name it in a sentence, you haven't found it yet.
3. **Method** — how it works, mechanistically. Sketch the pipeline; name the key equation/algorithm.
4. **Experiments** — datasets, baselines, metrics, main result. **Which baselines, under what protocol.**
5. **Limitations** — author-stated *and* the ones you inferred (unreported cost, cherry-picked tasks,
   missing ablation). Read §"Limitations"/appendix; if absent, that itself is a flag.
6. **Reproducibility** — code? weights? data? seeds? compute reported? Rate confirmed / partial / none.

**Read actively against the claims.** For every headline result ask: compared to *what* baseline, on
*whose* split, tuned how? The gap between "SOTA" and "SOTA vs. an under-tuned baseline on a favorable
split" is the single most common way papers mislead — and it's invisible from the abstract.

## 3. Synthesize — survey / related-work

A survey is not N summaries concatenated. It's a **structure over the papers** that a reader couldn't
get from reading them serially. Three moves:

- **Cluster by theme, not chronology.** Group papers by the axis that matters (approach family, problem
  variant, assumption). Name each cluster. A related-work section is these clusters as paragraphs; a
  survey is these clusters as sections. Chronological lists are the beginner tell — they show reading
  order, not understanding.
- **Trace the lineage.** Within a cluster, order by *what-builds-on-what* (from your citation-graph
  walk): seminal → key improvements → current SOTA → open problems. This is the narrative spine.
- **Build a comparison table.** One row per paper (or method), columns = the dimensions that actually
  differentiate them — *not* generic ones. Pick 4–7 axes the papers genuinely differ on:

  | Method | Core idea | Data/setting | Key metric (as reported) | Compute | Code | Limitation |
  |--------|-----------|--------------|--------------------------|---------|------|------------|

  The table is where over-claims surface: put results side by side and the "SOTA on X" that only holds
  on one split, or the method that never reports cost, becomes obvious. **Normalize before comparing** —
  flag when two rows' numbers come from different protocols; do not present incomparable numbers as a
  ranking.

**Write with calibrated language.** Distinguish "the paper shows" (their claim) from "the paper
demonstrates" (you checked the evidence) from "it is likely" (your inference). Attribute every claim to
a citation. State what the literature does *not* yet settle — the open questions are the most valuable
output of a survey and the natural handoff to ideation.

## 4. Review — critical appraisal

Whether refereeing for a venue or vetting a paper before you build on it, score it on four axes with
**evidence, not vibes**. Full rubric with per-axis probing questions, red-flag catalog, and a
score-and-justify template in `references/review-rubric.md`.

- **Soundness** — do the claims follow from the evidence? Right baselines, fair protocol, adequate
  ablations, appropriate statistics (variance/seeds, not a single lucky run)? Confounds ruled out?
- **Novelty** — genuinely new, or a known idea relabeled? Locate it against the closest prior work
  (which you found in §1). "First to combine A and B" is weak novelty; ask what's non-obvious.
- **Reproducibility** — could a competent third party reproduce the headline result from what's
  provided? Code, data, hyperparameters, compute, seeds. This is often the axis that most changes your
  trust and is the easiest to verify objectively.
- **Baseline fairness** — the highest-leverage check. Are baselines current, correctly tuned, and run
  under the *same* budget/protocol as the proposed method? An unfair baseline invalidates the headline
  claim even when everything else is clean.

**Separate "is it true" from "is it interesting."** A sound-but-incremental paper and a
bold-but-shaky paper fail differently — say which. Write the strongest version of the authors' case
before you criticize it (steelman), so your critique lands on the real weakness, not a misreading.

## Handoffs

- **Generating research ideas or designing the experiment/ablation** from the gaps a survey surfaces →
  `research-ideation-experiment-design`. This skill *finds* the open problems; that one acts on them.
- **Quantitatively evaluating** a model/prompt change → `prompt-evaluation-regression`; scoring a
  tool-using **agent's** trajectory → `agent-evaluation-harness`. This skill *reads about* evaluations;
  those *run* them.
- **Reproducing a paper's academic benchmark** (MMLU/HumanEval/GSM8K) → `evaluating-llms-harness`.
- **Building the retrieval/RAG system** a paper describes → `rag-engineering`.

## References

- `references/search-sources.md` — per-source query syntax, API endpoints & fields, rate limits,
  citation-graph walking (backward/forward), the Papers-with-Code shutdown + archive/alternatives, and
  a copy-paste multi-source search protocol. **TOC at top.**
- `references/paper-reading-template.md` — the three-pass reading method, the fillable six-slot
  extraction template, per-slot probing prompts, and a worked example.
- `references/review-rubric.md` — the four-axis scoring rubric with probing questions per axis, a
  red-flag catalog (baseline gaming, cherry-picked splits, missing ablations, p-hacking), and a
  fill-in review template.
