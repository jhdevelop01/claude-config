---
name: research-ideation-experiment-design
description: >-
  Turn a vague research urge into a sharp, falsifiable hypothesis and a
  pre-registered experiment that will actually support (or kill) it. Use when
  someone says "I have an idea for a paper/experiment", "is this novel", "how do
  I test this", "what baselines/ablations do I need", "how many seeds", "is this
  result significant", "design an ablation", "what's my compute budget", or is
  about to run a training/eval sweep with no protocol written down. Covers
  gap→hypothesis→novelty→feasibility ideation, baseline/ablation/metric selection,
  statistical power (seeds, effect size, tests), confound control, compute
  budgeting, pre-defined failure conditions, and a reproducibility logging
  checklist. Reach for this BEFORE launching runs — designing after you peek at
  results is how p-hacking and unfalsifiable claims happen. Not for the literature
  survey that finds the gap (see research-review); not for executing the eval
  (prompt-evaluation-regression, agent-evaluation-harness) or the training
  (llm-fine-tuning, distributed-llm-training) — this skill hands off to those.
---

# Research Ideation & Experiment Design

## What this is for

Most wasted research compute is not a bad idea — it is a good idea run as an
**undesigned experiment**: no baseline worth beating, an ablation that changes
two things at once, one seed, no pre-defined "this would falsify me". You get a
number, you can't defend it, and you rerun everything. This skill front-loads the
thinking so the run you launch is the run you report.

The discipline is: **decide what would change your mind before you look at any
result.** An experiment you design after peeking is a story, not a test.

## The core loop

```
Gap (from lit review)
  → Hypothesis (one falsifiable sentence + pre-specified failure condition)
    → Novelty & feasibility check (is it new? can I actually run it?)
      → Design (baselines · ablations · metrics · confounds)
        → Power (seeds · effect size · which test)
          → Budget & scope (compute estimate · stop conditions)
            → Pre-register (freeze the above BEFORE running)
              → HAND OFF to eval / training skills to execute
```

Do these in order. Every arrow you skip is a threat to the result's validity.
If you already have the gap from a literature survey, start at Hypothesis; if
someone hands you "run these baselines", back up and check the hypothesis first.

---

## Step 1 — Sharpen idea into a falsifiable hypothesis

A research idea is not testable until it names an **independent variable** (what
you change), a **dependent variable** (what you measure), and a **direction**
(which way, by how much, vs what). Rewrite until it fits this frame:

> "Changing **X** (vs baseline **B**) improves **metric M** by at least **Δ** on
> **population P**, because **mechanism**."

- **Bad:** "Contrastive pretraining helps retrieval." (helps what? vs what? how much?)
- **Good:** "Adding a hard-negative contrastive loss (vs in-batch negatives only)
  raises nDCG@10 by ≥2 points on BEIR out-of-domain sets, because hard negatives
  force finer boundary separation."

Then pre-write the **failure condition** — the observation that would make you
abandon or seriously revise the claim. If you can't state one, the hypothesis is
unfalsifiable and not worth compute yet.

```
Hypothesis card (fill BEFORE designing):
- [ ] Independent variable (what I change): ______
- [ ] Baseline it's measured against: ______
- [ ] Dependent variable / primary metric: ______
- [ ] Direction + minimum effect Δ I'd care about: ______
- [ ] Population/dataset the claim covers: ______
- [ ] Proposed mechanism (the "why"): ______
- [ ] FAILURE CONDITION (what result kills or revises this): ______
- [ ] Scope limits (what I explicitly do NOT claim): ______
```

Minimum-effect Δ matters: with enough seeds any Δ becomes "significant". Decide
the smallest improvement that would be **practically** meaningful now — it drives
your power analysis in Step 4.

## Step 2 — Novelty & feasibility gate

LLM- and human-generated ideas alike systematically over-score on novelty and
under-score on feasibility — plausible-sounding ideas are cheap; runnable,
validatable ones are not ([Si et al. 2025](https://arxiv.org/abs/2506.20803)).
Gate on both before committing compute:

**Novelty** — is the contribution actually new, or a renamed known result?
- [ ] Searched the exact mechanism + 2 synonyms in recent proceedings (delegate the
      survey to **research-review** — do not guess from memory)
- [ ] Named the closest 3 prior works and written one sentence each on how you differ
- [ ] Differ on **mechanism or claim**, not just dataset/scale (a new dataset alone
      is a contribution, but say so — don't dress it as a new method)

**Feasibility** — can *you* run this, with *your* resources, this quarter?
- [ ] Data exists / is licensed / is obtainable in time
- [ ] Compute fits budget (estimate in Step 5 — do the arithmetic, don't vibe it)
- [ ] The key comparison is measurable (metric exists and discriminates)
- [ ] A minimal pilot (1 seed, small model, subset) is designed to run **first**

Ideation techniques (gap-filling, assumption-inversion, cross-domain transfer,
constraint relaxation, the "why hasn't this been done" audit) →
**[references/ideation-methods.md](references/ideation-methods.md)**.

## Step 3 — Design the comparison

This is where most experiments silently break. Three rules:

**1. Baselines must be strong and fair.** The comparison is only meaningful
against a baseline that is well-tuned, not a strawman. Give the baseline the same
hyperparameter search budget, same data, same compute as your method. A win over
an under-tuned baseline is not a win.

**2. Ablations change ONE thing at a time.** To attribute a gain to component C,
the ablated run must differ from the full run in C *and nothing else* — same
seeds, splits, hyperparameters, preprocessing. If you remove C and also change the
learning rate, the ablation is uninterpretable.

**3. Metrics must match the claim.** Pick the primary metric before running and
commit to it; everything else is secondary/diagnostic. Report the metric that can
*disconfirm* the hypothesis, not just the flattering one.

```
Design card:
- [ ] Primary baseline(s), each tuned with equal budget to my method
- [ ] Ablation grid: one row per component, each toggling exactly ONE factor
- [ ] Primary metric (decides the claim) + secondary/diagnostic metrics
- [ ] Held-out test set touched ONCE, at the end (dev set for all iteration)
- [ ] Confounds identified + controlled (see below)
```

**Confound control** — anything that differs between conditions besides your IV
is a confound. Common culprits: different data order, different total compute,
different tokenizer/preprocessing, test-set leakage into tuning, different
early-stopping criteria. Hold them fixed or randomize them across seeds.

Full ablation taxonomy, factorial vs one-at-a-time, metric selection by task,
and a confound audit table → **[references/experiment-design.md](references/experiment-design.md)**.

## Step 4 — Power, seeds & variance

**One seed is a sample size of one.** A single run is a point estimate with
unknown uncertainty; reporting it as a finding is not defensible. Always run
multiple seeds and report **mean ± std** (or a confidence interval), not a bare
number.

How many seeds is a **power** question, not a convention. Statistical power has
three knobs — effect size (your Δ from Step 1), variance, and significance
(α, usually 0.05) — and you want power ≥ 0.8. Procedure:

1. **Pilot:** run ~5–10 seeds of baseline and method on a subset.
2. Estimate the per-seed **std of the difference** and your smallest meaningful **Δ**.
3. Compute the seed count that gives 80% power at α=0.05 (`statsmodels`
   `TTestPower`, or the paired-difference formula in the reference).
4. If the required N is impractically large, your effect may be too small to
   claim — say so, or find a lower-variance setup.

**Choosing the test:**
- Paired comparison, same seeds/splits across conditions → **paired t-test** (or
  Wilcoxon signed-rank if non-normal). Pairing removes seed-to-seed variance and
  is far more powerful — always pair when you can.
- Unequal variance / different sample sizes → **Welch's t-test** (never assume
  equal variance by default).
- No distributional assumptions / small N → **bootstrap confidence intervals**.
- Multiple comparisons (many ablation rows) → correct for it (Holm–Bonferroni)
  or you will manufacture a false positive.

Report the test, N (seeds), and the exact α. "Improves by 1.2" without variance
or N is not a result. Full formulas, `statsmodels` snippets, and the seed-count
table → **[references/experiment-design.md](references/experiment-design.md)**.

## Step 5 — Compute budget & stop conditions

Do the arithmetic **before** launching, or a "quick experiment" eats a week of GPU:

```
Budget estimate:
  runs = conditions × ablation_rows × seeds × hyperparam_points
  cost = runs × (time_per_run × $/GPU-hr)   ← include the pilot
```

- [ ] Total run count and wall-clock/$ estimated and written down
- [ ] It fits the budget — if not, cut scope (fewer HP points, smaller model,
      subset) BEFORE running, not mid-sweep
- [ ] **Stop conditions pre-defined:** when do I stop tuning? (e.g. "N HP points
      then freeze", not "until it beats baseline" — that's fishing)
- [ ] **Kill criteria:** what pilot result means abandon? (ties back to the Step 1
      failure condition)

Pre-defining stop/kill conditions is what separates an experiment from a
motivated search for a good-looking number.

## Step 6 — Reproducibility logging

Log everything needed to regenerate every number, from the first run. Retrofitting
this after the fact never fully works. This mirrors the NeurIPS reproducibility
checklist (data splits, hyperparameters, seeds/error bars, compute) — see
**[references/reproducibility-checklist.md](references/reproducibility-checklist.md)**
for the full copy-paste checklist.

Bare minimum captured per run: code commit hash, full config/hyperparameters, all
seeds, data version + split indices, environment (deps + hardware), and raw
per-seed metrics (not just the mean).

---

## Pre-registration template (copy-paste, freeze before running)

Fill this out and commit it to the repo **before** the main sweep. Freezing it is
the whole point — it's the artifact that makes your result a test, not a story.

```markdown
## Pre-registration: <experiment name>   (date, author)

### Hypothesis
- IV (changed): ...   Baseline: ...
- Primary metric: ...   Direction + min Δ: ...
- Population/dataset: ...   Mechanism: ...
- FAILURE CONDITION: <result that kills/revises this>
- Out of scope (not claimed): ...

### Design
- Baselines (+ tuning budget each): ...
- Ablations (one factor per row): ...
- Primary metric + secondaries: ...
- Test set touched once? yes/no.  Confounds controlled: ...

### Statistics
- Seeds: N=__ (from power analysis: Δ=__, σ̂=__, power=0.8, α=0.05)
- Test: paired t / Welch / bootstrap / Wilcoxon.  Multiple-comparison correction: ...
- Reporting: mean ± std (or CI).

### Budget & stop
- Total runs: __   Est. compute/$: __
- Stop tuning after: __   Kill/abandon if: __

### Reproducibility
- Commit: __  Config path: __  Data version: __  Env: __  Raw metrics logged: yes
```

## Anti-patterns (stop and fix)

| Symptom | Why it's fatal | Fix |
|---|---|---|
| One seed per condition | Point estimate, no uncertainty | ≥5 seeds, report mean±std |
| Baseline barely tuned | "Win" is an artifact of unfair comparison | Equal tuning budget |
| Ablation toggles 2+ things | Can't attribute the effect | One factor per ablation row |
| Metric chosen after seeing results | p-hacking / HARKing | Pre-register primary metric |
| "Run until it beats baseline" | Fishing for a lucky seed | Pre-defined stop condition |
| Test set used for tuning | Leaked eval, inflated numbers | Dev set for all iteration |
| No failure condition | Unfalsifiable, unprovable | Write it in Step 1 |
| Compute estimated after launch | Sweep overruns budget | Arithmetic in Step 5 first |

## When to hand off

This skill designs the experiment. It deliberately stops at execution:

- **Finding the gap / prior work** → **research-review** (do the survey there;
  don't invent novelty from memory).
- **Running LLM/prompt/RAG evals** → **prompt-evaluation-regression** (offline
  regression, LLM-judge) or **evaluating-llms-harness** (academic benchmarks).
- **Evaluating agents (trajectories, tool calls)** → **agent-evaluation-harness**.
- **Training / fine-tuning the model** → **llm-fine-tuning** (LoRA/SFT/DPO) or
  **distributed-llm-training** (multi-GPU/large-scale).
- **Tracing live production runs** → **llmops-evaluation-tracing**.

Bring the frozen pre-registration to those skills — they execute *your* design.

## Sources

Grounded 2026-07-04 against:
- NeurIPS Paper Checklist (Q4–Q8: reproducibility, code/data, training details,
  statistical significance, compute) — https://neurips.cc/public/guides/PaperChecklist
- Colas, Sigaud & Oudeyer, "How Many Random Seeds? Statistical Power Analysis in Deep RL"
  — https://arxiv.org/abs/1806.08295
- Si et al., "The Ideation–Execution Gap" (novelty vs feasibility) —
  https://arxiv.org/abs/2506.20803
- ICML 2024 Paper Guidelines — https://icml.cc/Conferences/2024/PaperGuidelines
