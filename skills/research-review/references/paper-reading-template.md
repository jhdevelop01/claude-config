# Paper Reading — Three-Pass Method + Extraction Template

Read to extract structured evidence you can cite and compare, not to passively absorb the authors'
framing. Two tools: a **triage method** that decides how deep to go, and a **six-slot template** you
fill for every paper worth keeping.

## The three-pass method

Adapted from Keshav's "How to Read a Paper." Don't deep-read everything — most papers deserve pass 1
only. Escalate a paper to the next pass only if it's relevant enough to warrant the time.

**Pass 1 — Triage (~5–10 min).** Read title, abstract, intro, all section headings, figures/tables,
and conclusion. Answer: What category/problem? What's the claimed contribution? Is it relevant to my
question? **Decide: discard, keep-for-context, or escalate.** Most papers stop here.

**Pass 2 — Structure (~1 hr).** Read the whole paper but skip proof details. Study every figure and
table critically — do the axes, baselines, and error bars support the text's claim? Mark references you
need. Now fill the six-slot template. After pass 2 you can summarize the paper to someone else with
evidence.

**Pass 3 — Deep / re-implement (several hrs).** Only for papers you'll build on or review. Reconstruct
the work: re-derive the method, challenge every assumption, imagine how *you* would have done it. Note
what you'd need to reproduce it. This pass is where you catch hidden assumptions and unstated
limitations.

## The six-slot extraction template

Fill one per paper. Copy this block:

```markdown
### <Title> (<first-author> et al., <year>, <venue/arXiv-id>)  [citations: N, influential: M]

1. PROBLEM & MOTIVATION
   - Gap addressed (1 sentence):
   - Why it matters / who cares:

2. CORE CONTRIBUTION
   - The ONE new thing (method | dataset | analysis | theory):
   - Type & scope (general method vs. narrow result):

3. METHOD
   - Mechanism (how it works, 2–4 sentences / a sketch):
   - Key equation / algorithm / architecture:
   - Key assumptions it relies on:

4. EXPERIMENTS
   - Datasets / tasks:
   - Baselines compared (and are they current + fairly tuned?):
   - Metrics:
   - Headline result (AS REPORTED — copy the number + its condition):
   - Ablations present? what do they isolate?

5. LIMITATIONS
   - Author-stated:
   - Inferred by me (unreported cost, narrow tasks, missing baseline, single seed, ...):

6. REPRODUCIBILITY  [confirmed | partial | none]
   - Code / weights / data available?  Hyperparameters, seeds, compute reported?
   - What's missing to reproduce the headline number?

ONE-LINE TAKEAWAY (for the survey table):
MY CONFIDENCE in the result [high | med | low] + why:
```

## Per-slot probing prompts

Use these to fill slots honestly — they force you past the abstract's framing.

- **Contribution:** "If I had to name the single new thing in one sentence, what is it?" If you can't,
  re-read the intro's last paragraph (the "in this paper we…" list) — but verify each claimed
  contribution is actually delivered in the results, not just promised.
- **Method:** "Could I re-implement this from the paper alone? Where would I get stuck?" Gaps here
  predict low reproducibility.
- **Experiments — the critical one:** "Compared to *which* baseline, on *whose* split, tuned *how much*,
  under *what* compute budget?" The distance between "SOTA" and "SOTA vs. an under-tuned baseline on a
  favorable split" is invisible from the abstract and is the #1 way papers mislead. Copy numbers with
  their conditions attached; never a bare number.
- **Limitations:** "What would a skeptical reviewer attack?" If the paper has no limitations section,
  that absence is itself a flag — write your own list.
- **Reproducibility:** check the actual artifact (GitHub link live? weights gated? data released or
  "available on request"?). Rate confirmed / partial / none from what *exists*, not what's promised.

## Read actively — anti-patterns to avoid

- **Abstract-inheritance:** summarizing the paper in the authors' own promotional words. Restate claims
  in neutral language and separate "shows" (their claim) from "demonstrates" (evidence you checked).
- **Table-blindness:** trusting "improves over baselines" without reading the table. Look for: missing
  strong baselines, bold numbers within error-bar overlap, different train sets across rows, metrics
  chosen to flatter.
- **Skipping §Limitations / appendix:** the honest caveats and the ablation that didn't work live there.

## Worked micro-example (abbreviated)

```markdown
### Retrieval-Augmented Generation for Knowledge-Intensive NLP (Lewis et al., 2020, arXiv:2005.11401)

1. PROBLEM: Parametric LMs can't easily update/cite knowledge; hallucinate on knowledge-heavy tasks.
2. CONTRIBUTION: RAG — a general method combining a parametric seq2seq generator with a non-parametric
   retriever (dense passage index) trained end-to-end. Type: general method.
3. METHOD: Retrieve top-k passages (DPR) → condition generation on them; marginalize over passages
   (RAG-Sequence / RAG-Token). Assumes a good dense retriever + a covering knowledge index.
4. EXPERIMENTS: Open-domain QA (NQ, TriviaQA, WebQ), fact verification. Baselines: closed-book T5/BART,
   extractive readers. Metric: EM/accuracy. Headline: SOTA on open NQ at the time (copy exact number
   from Table 1 with the split). Ablations: # retrieved passages, retriever fixed vs. learned.
5. LIMITATIONS (author): bounded by retriever/index quality. (Inferred): index build cost not centered;
   knowledge cutoff = index freshness.
6. REPRODUCIBILITY [confirmed]: code + integrated into HF; DPR index reproducible; compute reported.

TAKEAWAY: End-to-end retrieval+generation; foundational anchor for the whole RAG lineage.
CONFIDENCE: high — widely reproduced.
```

> Verify every number against the live record before putting it in a survey (see `search-sources.md`).
> The example above intentionally says "copy exact number" rather than hard-coding one — do that.
