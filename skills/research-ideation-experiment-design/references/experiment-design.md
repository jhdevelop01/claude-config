# Experiment Design — baselines, ablations, metrics, power, confounds

Deep reference for Step 3–4 of the main skill. Load when designing the comparison
and choosing seed counts / statistical tests.

## 1. Baselines — the comparison is only as honest as its baseline

A result is a *difference*, so the baseline defines the finding. Rules:

- **Equal budget.** The baseline gets the same hyperparameter search, data, compute,
  and engineering effort as your method. A win over an under-tuned baseline is an
  artifact, and reviewers (and reality) will find it.
- **Right baselines, plural.** Include: (a) the obvious simple baseline (majority
  class, retrieval-only, no-op), (b) the current SOTA / prior method you claim to
  beat, (c) an ablated version of *your own* method (see §2). Skipping (a) is how
  "our complex method beats X" hides that a trivial method also beats X.
- **Same evaluation harness.** Baseline and method scored by identical code, prompts,
  splits, and metric implementation. Re-implementations drift — reuse one scorer.

## 2. Ablations — attribute the gain to a cause

An ablation isolates the contribution of one component by removing/replacing it while
**holding everything else fixed**.

**One-factor-at-a-time (OFAT)** — default. Each ablation row differs from the full
system in exactly ONE factor (same seeds, splits, HPs, preprocessing). If you toggle
component C *and* change the learning rate, you cannot attribute the delta to C.

```
Full system:      [A][B][C][D]   score 0.812
  − A:            [ ][B][C][D]   score 0.799   → A worth +1.3
  − B:            [A][ ][C][D]   score 0.804   → B worth +0.8
  − C:            [A][B][ ][D]   score 0.770   → C worth +4.2   (the load-bearing one)
  − D:            [A][B][C][ ]   score 0.810   → D worth +0.2   (maybe cut it)
```

**Factorial design** — when components may *interact* (C only helps when B present),
OFAT misses it. Run the 2^k combinations (or a fractional-factorial subset) and look
at interaction terms. Expensive — reserve for the 2–3 components you suspect interact,
not the whole system.

**Ablation hygiene checklist:**
- [ ] Each row toggles exactly one factor vs. the full system
- [ ] Same seeds and splits as the full run (pair them — §4)
- [ ] "Remove" is defined unambiguously (replace with what? identity? mean? zero?)
- [ ] Report per-seed variance per row, not a single number

## 3. Metrics — pick the one that can disconfirm you

- **One primary metric, committed before running.** It decides the hypothesis.
  Everything else is secondary/diagnostic. Choosing the metric after seeing results
  is HARKing (Hypothesizing After Results Known) — a form of p-hacking.
- **Match the metric to the claim and the task:**
  - Classification, balanced → accuracy; imbalanced → F1 / PR-AUC / MCC (accuracy lies
    under imbalance).
  - Ranking / retrieval → nDCG@k, MRR, recall@k (say which k and why).
  - Generation → task-grounded metric + human/LLM-judge; avoid BLEU/ROUGE as the sole
    signal for open-ended text.
  - Regression → RMSE/MAE + R²; report the error's units.
  - Calibration matters? → ECE / Brier, not just accuracy.
- **Report the disconfirming metric too.** If your method trades accuracy for latency,
  show both. Reporting only the flattering metric is how results fail to replicate.
- **Aggregate honestly.** Mean over tasks can hide a regression on a subset — show the
  per-task breakdown, not just the headline average.

## 4. Statistical power, seeds & tests

### Why ≥1 seed is non-negotiable
A single run is a sample of size one: a point estimate with unknown uncertainty.
Neural training has real seed-to-seed variance (init, data order, dropout, nondeterministic
kernels); two seeds can look like different distributions. Always report **mean ± std**
or a confidence interval over multiple seeds.

### How many seeds — power analysis, not vibes
Statistical power (target ≥ 0.8) is a function of **effect size Δ**, **variance σ²**,
sample size **N** (seeds), and **α** (0.05). Procedure ([Colas et al. 2018](https://arxiv.org/abs/1806.08295)):

1. **Pilot:** run 5–10 seeds of baseline and method on a subset.
2. Estimate σ̂ = std of the *per-seed difference* (method − baseline), and set Δ = the
   smallest improvement you'd care about (from the hypothesis card).
3. Solve for N at power 0.8, α 0.05:

```python
from statsmodels.stats.power import TTestPower
# effect size d = smallest-meaningful-difference / std-of-difference
d = delta / sigma_hat
n = TTestPower().solve_power(effect_size=d, alpha=0.05, power=0.8, alternative='larger')
print(f"need ~{int(n)+1} seeds")   # round up
```

4. If N is impractically large, the effect is likely too small to claim honestly —
   report it as inconclusive, or reduce variance (fix more confounds, larger eval set).

Rule of thumb: noisy settings (RL, small data, LLM sampling) need many more seeds than
stable supervised training. Don't copy "3 seeds" from another paper — it's their power
budget, not yours.

### Choosing the test

| Situation | Test |
|---|---|
| Same seeds/splits across conditions (paired) | **Paired t-test** (parametric) or **Wilcoxon signed-rank** (non-normal). Pairing cancels seed variance → much higher power. Pair whenever possible. |
| Unequal variance or unequal N | **Welch's t-test** (do not assume equal variance) |
| No distributional assumption, small N | **Bootstrap CI** (resample, report 95% interval) |
| Many ablation rows / comparisons | Multiple-comparison correction: **Holm–Bonferroni** (or Benjamini–Hochberg for FDR) |

```python
from scipy import stats
# paired: same seeds ran both conditions
t, p = stats.ttest_rel(method_scores, baseline_scores)          # paired t
w, p = stats.wilcoxon(method_scores, baseline_scores)           # non-parametric paired
t, p = stats.ttest_ind(a, b, equal_var=False)                   # Welch (unpaired, unequal var)
```

**Always report:** the test used, N (seeds), α, and effect size — not just "p < 0.05".
A significant tiny effect can be practically meaningless; report the magnitude with its CI.

## 5. Confound audit

A confound is any variable differing between conditions besides your independent
variable. Uncontrolled, it steals credit from (or masks) your effect. Audit table:

| Confound | How it sneaks in | Control |
|---|---|---|
| Total compute | Method trains longer / more steps | Fix compute budget across conditions |
| Data order | Different shuffle per condition | Same seed → same order, or randomize across seeds |
| Preprocessing/tokenizer | Method uses a different pipeline | Identical pipeline; ablate it separately if it's the point |
| Test-set leakage | Tuned on test, or test seen in pretraining | Dev set for all iteration; test touched once |
| Early stopping | Different stopping criterion per condition | Same criterion + same patience |
| Hyperparameter budget | Method tuned more than baseline | Equal search budget (§1) |
| Hardware nondeterminism | Different GPU/kernel between runs | Log hardware; average over seeds; set deterministic flags |
| Selection of best run | Reporting max over seeds | Report mean±std over ALL seeds, never the max |

The "report max over seeds" one is subtle and common — cherry-picking the best of N
seeds inflates results and does not replicate. Report the distribution.

## Sources
- Colas, Sigaud & Oudeyer, "How Many Random Seeds? Statistical Power Analysis in Deep RL",
  https://arxiv.org/abs/1806.08295
- NeurIPS Paper Checklist (statistical significance, error bars),
  https://neurips.cc/public/guides/PaperChecklist
- ICML 2024 Paper Guidelines, https://icml.cc/Conferences/2024/PaperGuidelines
