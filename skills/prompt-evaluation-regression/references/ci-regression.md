# CI regression gating & statistics

How to make a PR that lowers pass_rate **unmergeable**, and how to tell a real
regression from sampling noise. Grounded against `/promptfoo/promptfoo-action`
(2026-07-04) — re-verify Action inputs via context7 before shipping.

## Table of contents
1. Two kinds of gate: floor vs no-regression
2. GitHub Action — floor gate (quick start)
3. No-regression gate (compare to baseline)
4. Statistical significance — is the drop real?
5. Flaky-eval detection
6. Provider-agnostic Python gate script
7. GitLab / Jenkins wiring
8. Operating the gate (thresholds, cost, cadence)

---

## 1. Two kinds of gate

- **Floor gate:** fail if pass_rate < fixed threshold (e.g. 80%). Simple; promptfoo
  Action does this with `fail-on-threshold`. Weakness: a PR can drop 95%→81% and still pass.
- **No-regression gate:** fail if this PR's pass_rate is below the **baseline branch's**
  pass_rate (minus a noise margin), *even if both clear the floor*. This is what actually
  stops silent degradation. Needs a compare-to-baseline step (§3, §6).

Ship both: floor as a hard minimum, no-regression as the real guard.

---

## 2. GitHub Action — floor gate (quick start)

```yaml
# .github/workflows/prompt-eval.yml
name: Prompt Evaluation
on:
  pull_request:
    paths: ['prompts/**', 'promptfooconfig.yaml', 'tests.yaml']
jobs:
  evaluate:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write            # required to post the PR comment
    steps:
      - uses: actions/checkout@v4
        with: { fetch-depth: 0 }       # full history — Action diffs prompt files

      - name: Cache promptfoo evals    # optional but saves real money on LLM calls
        uses: actions/cache@v4         # MUST be v4+ (v3 retired 2025-02-01)
        with:
          path: |
            ~/.promptfoo/cache
            .promptfoo-cache
          key: ${{ runner.os }}-promptfoo-${{ hashFiles('prompts/**') }}-${{ github.sha }}
          restore-keys: |
            ${{ runner.os }}-promptfoo-${{ hashFiles('prompts/**') }}-
            ${{ runner.os }}-promptfoo-

      - name: Run promptfoo evaluation
        uses: promptfoo/promptfoo-action@v1
        with:
          github-token:      ${{ secrets.GITHUB_TOKEN }}
          openai-api-key:    ${{ secrets.OPENAI_API_KEY }}
          anthropic-api-key: ${{ secrets.ANTHROPIC_API_KEY }}
          config:            'promptfooconfig.yaml'
          fail-on-threshold: 80        # exit non-zero if <80% of cases pass → blocks merge
          cache-path:        '.promptfoo-cache'
```
On a PR that touches a prompt, the Action evaluates, posts a comment with pass/fail
counts + a shareable diff-viewer link, and fails the check below the threshold. Make the
check **required** in branch protection so it actually blocks merge:
`Settings → Branches → Require status checks → Prompt Evaluation`.

Useful extra inputs: `promptfoo-version: '0.x.y'` (pin for reproducibility),
`max-concurrency`, `no-share: true` (don't upload results), `disable-comment`,
`use-config-prompts: true`, `env-files: '.env'`.

---

## 3. No-regression gate (compare to baseline)

The Action's `fail-on-threshold` is a floor. To block *any* drop vs the base branch, run
the eval on both baseline and PR, then compare. Sketch:

```yaml
      - name: Eval baseline (base branch)
        run: |
          git checkout ${{ github.event.pull_request.base.sha }} -- prompts/ promptfooconfig.yaml
          npx promptfoo@latest eval -c promptfooconfig.yaml --repeat 5 -o baseline.json
      - name: Eval PR head
        run: |
          git checkout ${{ github.sha }} -- prompts/ promptfooconfig.yaml
          npx promptfoo@latest eval -c promptfooconfig.yaml --repeat 5 -o pr.json
      - name: Gate
        run: python gate.py baseline.json pr.json     # exits 1 on significant regression
```
`gate.py` is in §6. Run with `--repeat 5` on both so the comparison averages out noise.
Cache is fine here (it keys on prompt content, so the changed prompt re-runs).

---

## 4. Statistical significance — is the drop real?

pass_rate from one run is a random variable. **Do not gate on a single run.**

**Noise scale.** For n cases at pass-rate p, the standard error of the proportion is:
```
stderr ≈ sqrt( p·(1−p) / n )
```
| n | p | stderr | ~95% noise band (±2·stderr) |
|----|-----|--------|------------------------------|
| 20 | 0.90 | 0.067 | ±13 pts  ← tiny set = huge noise |
| 50 | 0.90 | 0.042 | ±8 pts |
| 200 | 0.90 | 0.021 | ±4 pts |
| 500 | 0.90 | 0.013 | ±3 pts |

Read: with 50 cases, a 90%→86% "regression" is *inside the noise*. To catch small
regressions you need a bigger set OR more repeats (repeats shrink the sampling noise of
the *estimate*, growing the effective sample).

**Decision rule (simple, defensible):**
```
regression is REAL  ⇔  baseline_mean − pr_mean  >  margin
where margin = max( 2 · pooled_stderr , min_effect )      # min_effect e.g. 0.03
```
`min_effect` guards against flagging economically-irrelevant 1-point moves.

**Rigorous version:** two-proportion z-test (or bootstrap over the repeat runs) for a
p-value. The `gate.py` below implements the z-test.

---

## 5. Flaky-eval detection

A flaky eval — a case that flips pass/fail across identical repeats — is worse than no
eval: it makes red meaningless and people start ignoring the gate.

```
Detect: run --repeat 5 --no-cache at temperature=0, per case count passes.
  - 5/5 or 0/5  → stable (good)
  - 1/5..4/5    → FLAKY → investigate
Flaky at temperature=0 ⇒ the ASSERTION is under-specified (not the model):
  - too-strict `equals` where paraphrase is valid  → switch to `similar`/`llm-rubric`
  - vague `llm-rubric` ("is it good?")              → rewrite with concrete criteria (see llm-judge.md)
  - non-deterministic output (timestamps, ordering) → normalize via a `transform` first
Flaky only at temperature>0 ⇒ genuine model variance → set temperature=0 for eval,
  or accept it and gate on mean pass_rate over repeats, not per-case.
```
Track a **flake_rate** metric (fraction of cases with mixed verdicts) and treat a rising
flake_rate as tech debt in the eval suite itself.

---

## 6. Provider-agnostic Python gate script

Works off promptfoo `-o results.json` (or any harness that yields pass/total). Drop into
any CI. Exits non-zero → blocks the merge.

```python
#!/usr/bin/env python3
# gate.py  — usage: python gate.py baseline.json pr.json
import json, sys, math

def pass_rate(path):
    d = json.load(open(path))
    s = d["results"]["stats"]                     # promptfoo shape
    succ, fail = s["successes"], s["failures"]
    n = succ + fail
    return succ / n, n

def two_proportion_z(p1, n1, p2, n2):
    # H0: p1 == p2 ; returns z for (p1 - p2)
    p = (p1 * n1 + p2 * n2) / (n1 + n2)           # pooled
    se = math.sqrt(p * (1 - p) * (1 / n1 + 1 / n2)) or 1e-9
    return (p1 - p2) / se

MIN_EFFECT = 0.03          # ignore regressions smaller than 3 points
Z_CRIT     = 1.96          # ~95% confidence

base_p, base_n = pass_rate(sys.argv[1])
pr_p,   pr_n   = pass_rate(sys.argv[2])
drop = base_p - pr_p
z    = two_proportion_z(base_p, base_n, pr_p, pr_n)

print(f"baseline={base_p:.3f} (n={base_n})  pr={pr_p:.3f} (n={pr_n})  "
      f"drop={drop:+.3f}  z={z:.2f}")

if drop > MIN_EFFECT and z > Z_CRIT:
    print("::error::REGRESSION — pass_rate dropped significantly. Blocking merge.")
    sys.exit(1)
elif pr_p > base_p and abs(z) > Z_CRIT:
    print("Significant IMPROVEMENT. ✅")
else:
    print("No significant change (within noise). ✅")
sys.exit(0)
```
Prefer feeding it results from `--repeat 5` runs so `n` reflects repeated sampling and the
z-test has power. For per-case flake stats, parse the per-result array in the JSON.

---

## 7. GitLab / Jenkins wiring

**GitLab CI:**
```yaml
prompt-eval:
  image: node:20
  rules:
    - changes: [prompts/**, promptfooconfig.yaml, tests.yaml]
  script:
    - npx promptfoo@latest eval -c promptfooconfig.yaml --repeat 5 -o pr.json
    - git fetch origin $CI_MERGE_REQUEST_TARGET_BRANCH_NAME
    - git checkout origin/$CI_MERGE_REQUEST_TARGET_BRANCH_NAME -- prompts/ promptfooconfig.yaml
    - npx promptfoo@latest eval -c promptfooconfig.yaml --repeat 5 -o baseline.json
    - python gate.py baseline.json pr.json          # non-zero fails the pipeline
  variables:
    OPENAI_API_KEY: $OPENAI_API_KEY
```

**Jenkins (declarative):**
```groovy
stage('Prompt Regression') {
  steps {
    sh 'npx promptfoo@latest eval -c promptfooconfig.yaml --repeat 5 -o pr.json'
    sh 'python gate.py baseline.json pr.json'         // sh throws on non-zero → fails build
  }
}
```

---

## 8. Operating the gate

- **Set thresholds from the baseline, not from hope.** Measure current pass_rate over 5
  repeats, set the floor a noise-band below it. Ratchet up as the prompt improves.
- **Keep CI matrices small.** prompts × providers × repeats × judge-calls multiplies cost
  fast. CI: 1 provider, the real prompt, `--repeat 3–5`, cache ON. Save the full
  prompt×model matrix for offline model-selection studies.
- **Cache in CI, no-cache for variance studies.** CI compares config changes (cache is
  safe and cheap); variance measurement needs `--no-cache` or it returns identical hits.
- **Version the eval set with the prompt.** A prompt PR that also edits `tests.yaml`
  should show both diffs — reviewers must see if the goalposts moved.
- **Re-baseline deliberately.** When you intentionally raise the bar, update the stored
  baseline in the same PR and note why. Never silently lower a threshold to make red go green.
- **Grader drift is a regression too.** Pin the judge model+version; a grader upgrade can
  shift pass_rate with zero prompt change. Treat grader bumps as their own reviewed PR.
