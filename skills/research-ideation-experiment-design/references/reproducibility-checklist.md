# Reproducibility Checklist

Copy-paste checklist for Step 6 of the main skill. Mirrors the NeurIPS Paper
Checklist (Q4–Q8) — the de-facto standard for ML reproducibility. Capture this
**from the first run**; retrofitting after the sweep never fully works because the
environment and configs have already drifted.

The test: *could a stranger with your repo regenerate every number in your table?*
If not, find the gap below.

## Per-run capture (log automatically, every run)

```
For EACH run, persist:
- [ ] Code commit hash (git SHA — dirty working tree = uncapturable, commit first)
- [ ] Full config / all hyperparameters (the actual values used, not defaults assumed)
- [ ] Seed(s) used this run
- [ ] Data version + exact split indices (not just "80/20" — WHICH rows)
- [ ] Environment: dependency lockfile (pip freeze / uv.lock / conda env) + versions
- [ ] Hardware: GPU/CPU type, count, VRAM
- [ ] Raw per-seed metrics (every seed's number, not just the mean)
- [ ] Wall-clock time and compute cost
```

Use an experiment tracker (Weights & Biases, MLflow, or a structured JSONL per run)
so this is automatic, not manual discipline you'll forget under deadline.

## Data (NeurIPS Q5–Q6)

```
- [ ] Data source + version/date pinned (datasets drift)
- [ ] Exact train/dev/test split reproducible (seed or committed index files)
- [ ] Preprocessing pipeline in code, not done by hand
- [ ] Licensing / access documented (can others obtain it?)
- [ ] Test set isolated — never used for tuning or model selection
```

## Hyperparameters (NeurIPS Q6)

```
- [ ] ALL hyperparameters reported (in paper/appendix or committed config)
- [ ] HOW they were chosen documented (grid? Bayesian? manual? — and the search space)
- [ ] Search budget stated and EQUAL across baseline and method
- [ ] Final selected values distinguished from the search space
```

"How they were chosen" is the item most often skipped and most often the source of
irreproducible results — a hand-tuned baseline vs a swept method is an unfair, unstated
comparison.

## Statistics & seeds (NeurIPS Q7)

```
- [ ] Number of seeds reported (N)
- [ ] Results as mean ± std or confidence interval — never a bare single number
- [ ] Which statistical test, α, and how error bars were computed, stated explicitly
- [ ] Multiple-comparison correction applied if many conditions compared
- [ ] Reported the DISTRIBUTION over seeds, not the max (no cherry-picking best seed)
```

## Compute (NeurIPS Q8)

```
- [ ] Hardware type + count per experiment (e.g. "4× A100 80GB")
- [ ] Wall-clock or GPU-hours per run AND for the full study (incl. failed/pilot runs)
- [ ] Enough detail that a reader can judge feasibility of replication
```

Disclosing the *full* compute (including the runs that didn't make the paper) is the
honest version — it reveals search budget, which is a confound if hidden.

## Code (NeurIPS Q5)

```
- [ ] Code released OR a clear reason it isn't (proprietary is an acceptable answer)
- [ ] Exact commands to reproduce main results (README with run scripts)
- [ ] Environment reproducible (lockfile / Dockerfile / container image)
- [ ] If only a subset of experiments is reproducible, state WHICH and WHY
```

## Determinism knobs (reduce silent variance)

```
- [ ] Framework seeds set: python, numpy, torch (torch.manual_seed + cuda)
- [ ] Deterministic algorithms enabled where feasible
      (torch.use_deterministic_algorithms(True), cudnn.deterministic=True)
- [ ] DataLoader worker seeding fixed (worker_init_fn)
- [ ] Documented any UNAVOIDABLE nondeterminism (some CUDA kernels) — then rely on
      multi-seed averaging to characterize it rather than pretend it's gone
```

```python
import random, numpy as np, torch
def set_all_seeds(s):
    random.seed(s); np.random.seed(s)
    torch.manual_seed(s); torch.cuda.manual_seed_all(s)
    torch.use_deterministic_algorithms(True)
    torch.backends.cudnn.deterministic = True
    torch.backends.cudnn.benchmark = False
```

Note: full determinism can cost throughput and some kernels have no deterministic
variant — the goal is *characterized* variance (many seeds, reported std), not the
illusion of zero variance.

## Sources
- NeurIPS Paper Checklist (Q4 reproducibility, Q5 code/data, Q6 training details,
  Q7 statistical significance, Q8 compute), https://neurips.cc/public/guides/PaperChecklist
- ICML 2024 Paper Guidelines, https://icml.cc/Conferences/2024/PaperGuidelines
