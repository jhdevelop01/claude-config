# Critical Review Rubric — Soundness · Novelty · Reproducibility · Baseline Fairness

Score a paper on four axes with **evidence, not impressions**. Use this to referee for a venue, or to
vet a paper before you build on its claims. Every score needs a justification that points at a specific
figure, table, or omission.

## How to use

1. **Steelman first.** Write the strongest one-paragraph version of the authors' case before critiquing.
   This stops you attacking a misreading and keeps the review fair.
2. Score each axis (below) 1–5 with a one-line justification citing specific evidence.
3. Run the [red-flag catalog](#red-flag-catalog) — any hit caps the relevant axis.
4. **Separate "is it true" from "is it interesting."** A sound-but-incremental paper (high soundness,
   low novelty) and a bold-but-shaky one (high novelty, low soundness) fail differently — name which.
5. Fill the [template](#review-template) and give an overall recommendation with the deciding factor.

Scale: **5** exemplary · **4** solid, minor gaps · **3** acceptable with concerns · **2** serious flaw ·
**1** invalidating.

## Axis 1 — Soundness (do claims follow from evidence?)

Probe:
- Does each headline claim map to a specific experiment that supports *that* claim (not a weaker proxy)?
- Are results averaged over multiple seeds/runs with variance reported — or a single lucky run?
- Are statistical comparisons appropriate (significance tests / CIs), or are differences within noise?
- Are confounds controlled? (e.g., more compute, more data, or a bigger model — not the proposed idea —
  could explain the gain.) Is there an ablation isolating the claimed mechanism?
- Do the conclusions generalize only as far as the experiments actually go, or overreach?

Caps: single-seed headline result → ≤3. Claim with no supporting experiment → ≤2. Gain plausibly
explained by an uncontrolled confound → ≤2.

## Axis 2 — Novelty (genuinely new vs. relabeled?)

Probe:
- What is the delta against the *closest* prior work (locate it via `search-sources.md` citation walk —
  don't take the authors' word for what's closest)?
- Is the contribution a new mechanism/insight, or a known idea applied to a new dataset with a new name?
- "First to combine A and B" is weak unless the combination is non-obvious or reveals something. Ask:
  what would a competent researcher *not* have predicted?
- Is novelty conceptual (new understanding) or purely empirical (higher number)? Both count — say which.

Caps: contribution is an existing method with cosmetic changes → ≤2. Novelty claim collapses once you
find the prior work they didn't cite → ≤2 (and note the missing citation).

## Axis 3 — Reproducibility (could a third party reproduce it?)

The most objectively checkable axis — and often the one that most changes your trust. Probe:
- Code released and runnable? Weights/checkpoints? Data released (not "available on request")?
- Hyperparameters, training details, and **compute** reported? Random seeds fixed and stated?
- Are the exact evaluation splits and metric implementations specified (not just "we use accuracy")?
- Rate: **confirmed** (artifact exists and looks runnable) / **partial** (some pieces) / **none**.

Caps: headline result with no code and underspecified method → ≤2. "Results available on request" for
the core artifact → ≤3.

## Axis 4 — Baseline fairness (highest-leverage check)

An unfair baseline invalidates the headline claim even when everything else is clean — check it hardest.
Probe:
- Are the baselines the **current** strong methods, or convenient weak ones / a strawman?
- Were baselines **tuned with comparable effort** to the proposed method, or run at defaults while the
  new method got a hyperparameter sweep?
- Same **budget/protocol** across the comparison — equal compute, data, context, prompt quality, #trials?
- Same test split and metric implementation for every row of the main table?
- For LLM papers specifically: same model/prompt/decoding for baseline and method; no "our method with
  GPT-4 vs. baseline with a 7B"; retrieval/tools held constant unless that's the variable under study.

Caps: baseline under-tuned relative to the method → ≤2. Different compute/data budget across the
comparison → ≤2. Missing an obvious strong baseline → ≤3.

## Red-flag catalog

Scan for these — each is a common way papers overstate. A hit caps the noted axis and belongs in the review.

| Red flag | What it looks like | Caps |
|----------|--------------------|------|
| **Baseline gaming** | baselines at defaults; method heavily tuned; strawman comparison | Baseline ≤2 |
| **Cherry-picked splits/tasks** | wins on a favorable subset; other datasets absent or in appendix | Soundness ≤2 |
| **Missing ablation** | multi-part method, no test of which part drives the gain | Soundness ≤3 |
| **Single-run reporting** | one seed, no variance; differences within plausible noise | Soundness ≤3 |
| **p-hacking / metric shopping** | unusual metric with no justification; many comparisons, no correction | Soundness ≤2 |
| **Confounded gain** | more data/compute/params than baseline, attributed to the idea | Soundness ≤2 |
| **Uncited close prior work** | the "novel" idea exists under another name; not cited | Novelty ≤2 |
| **Reproducibility theater** | "code will be released" / "available on request"; nothing runnable | Repro ≤3 |
| **Overclaimed scope** | "general" method shown on one narrow setting | Soundness ≤3 |
| **Leakage** | test data seen in training / retrieval index; contamination not ruled out | Soundness ≤1 |

## Review template

```markdown
## Review: <Title> (<authors>, <year>, <venue>)

STEELMAN (strongest version of their case, 1 paragraph):
...

SUMMARY OF CONTRIBUTION (neutral, my words):
...

SCORES
- Soundness:       [1–5] — <justification citing Table/Fig/§>
- Novelty:         [1–5] — <delta vs closest prior work: cite it>
- Reproducibility: [confirmed|partial|none] [1–5] — <what exists / what's missing>
- Baseline fairness:[1–5] — <are baselines current + equally tuned + same budget?>

RED FLAGS HIT: <from catalog, with the evidence>

STRENGTHS (specific):
- ...

WEAKNESSES (specific, ranked by how much they threaten the claim):
1. ...

TRUE vs. INTERESTING: <sound? / novel? — which axis is the bottleneck>

QUESTIONS FOR AUTHORS / WHAT WOULD CHANGE MY SCORE:
- ...

RECOMMENDATION: <accept / weak accept / borderline / reject> — deciding factor: <one sentence>
CONFIDENCE: <high|med|low> and why.
```

> When vetting (not refereeing), the same rubric answers the practical question: *can I trust this
> number enough to build on it?* A low Baseline-fairness or Reproducibility score means reproduce it
> yourself before you depend on it.
