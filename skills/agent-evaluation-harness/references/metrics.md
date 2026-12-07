# Agent Evaluation Metrics — definitions & code

Every metric with a precise definition, formula, and copy-paste Python. Import assumptions:
`from statistics import mean`; a `Trace` has `.steps` (list of `{tool, args, observation}`) and
`.tokens`; a scenario has `.expected_tools`, `.expected_traj`.

## Table of contents
1. [Task success rate](#1-task-success-rate)
2. [pass@k vs pass^k (reliability)](#2-passk-vs-passk-reliability)
3. [Tool-call accuracy](#3-tool-call-accuracy)
4. [Trajectory correctness](#4-trajectory-correctness)
5. [Step efficiency & cost/latency](#5-step-efficiency--costlatency)
6. [Recovery / robustness](#6-recovery--robustness)
7. [Aggregation & reporting](#7-aggregation--reporting)

---

## 1. Task success rate

**Definition:** fraction of scenarios where the agent achieved the goal, judged by a
**final-state** check (not a string match). This is the headline outcome metric.

- **Per-scenario success**: `check(env, trace) -> bool` after the run.
- **pass@1** = mean success over N trials of one scenario.
- **Macro success rate** = mean of per-scenario pass@1 over all scenarios (each scenario weighted
  equally — preferred; micro-averaging lets easy-but-frequent scenarios dominate).

```python
def success_rate(results):  # results: list of {"success": bool}
    return mean(r["success"] for r in results)

def macro_success(scenario_rows):  # each row has "pass@1"
    return mean(row["pass@1"] for row in scenario_rows)
```

**Why final-state, not text:** the same goal ("cancel order 123") has infinitely many correct final
messages but exactly one correct DB state (`orders[123].status == "cancelled"`). Assert on the state.

---

## 2. pass@k vs pass^k (reliability)

Agents are stochastic. A single success is not reliability. Two orthogonal metrics:

| Metric | Meaning | Question answered |
|---|---|---|
| **pass@k** | at least 1 of k trials succeeds | "Can it ever do this?" (capability ceiling) |
| **pass^k** | **all** k trials succeed | "Can I trust it every time?" (reliability floor) |

**pass^k is the deployment metric.** From τ-bench: if per-trial success is `p`, then
`pass^k = p^k`, which decays exponentially. A model at **90% pass@1 → 59% at k=5 → 43% at k=8**.
Headline pass@1 hides this collapse; always report pass^k alongside.

```python
def pass_at_k(trial_successes):        # any of k succeed
    return any(trial_successes)

def pass_hat_k(trial_successes):       # all of k succeed  (pass^k)
    return all(trial_successes)

# Unbiased pass@k estimator (Codex/HumanEval style) when you ran n>k samples with c correct:
from math import comb
def pass_at_k_estimator(n, c, k):
    if n - c < k: return 1.0
    return 1.0 - comb(n - c, k) / comb(n, k)

# Fleet-level pass^k across scenarios: fraction of scenarios that pass ALL k trials
def fleet_pass_hat_k(scenario_trials):  # list[list[bool]]
    return mean(all(trials) for trials in scenario_trials)
```

Run **N≥3** trials at `temperature>0` (production temperature). Report `mean ± stddev` of pass@1 so
readers see variance, plus the pass^k fraction.

---

## 3. Tool-call accuracy

Decompose — a single "tool accuracy" number conflates three distinct failures.

**3a. Tool-selection precision/recall** — did it call the right tools (ignoring order/args)?

```python
def tool_pr(used, expected):
    u, e = set(used), set(expected)
    tp = len(u & e)
    precision = tp / len(u) if u else 0.0   # penalizes spurious/unnecessary calls
    recall    = tp / len(e) if e else 0.0   # penalizes missing required calls
    f1 = 2*precision*recall/(precision+recall) if precision+recall else 0.0
    return {"precision": precision, "recall": recall, "f1": f1}
```

- **Low recall** → agent skipped a required tool (under-acts).
- **Low precision** → agent called tools it shouldn't (over-acts / wastes cost).

**3b. Argument correctness** — right tool, wrong args is still a failure. Score args per call.

```python
def arg_match(call, expected_call, key_args):
    # key_args: the args that matter (ignore incidental ones)
    return all(call["args"].get(k) == expected_call["args"].get(k) for k in key_args)

def arg_accuracy(matched_calls):   # list of bool from arg_match
    return mean(matched_calls) if matched_calls else 0.0
```

For fuzzy args (free-text queries), use semantic similarity or an LLM-judge with a threshold rather
than exact equality.

**3c. Ordering** — see trajectory correctness (§4); order is a trajectory property.

---

## 4. Trajectory correctness

Did the *path* make sense? Three strictness levels — pick per scenario:

| Level | Rule | Use when |
|---|---|---|
| **Exact** | tool sequence == expected sequence | order is mandated (e.g. auth → act) |
| **Ordered-subset** | expected tools appear in order, extras allowed | order matters, extra reads OK |
| **Set-membership** | expected tools all present, any order | order irrelevant |

```python
def exact_traj(used, expected):
    return used == expected

def ordered_subset(used, expected):
    it = iter(used)
    return all(tool in it for tool in expected)   # expected appear in order

def set_membership(used, expected):
    return set(expected).issubset(set(used))

# Levenshtein distance over tool sequences → a graded (not binary) trajectory score
def traj_edit_distance(used, expected):
    dp = [[0]*(len(expected)+1) for _ in range(len(used)+1)]
    for i in range(len(used)+1): dp[i][0] = i
    for j in range(len(expected)+1): dp[0][j] = j
    for i in range(1, len(used)+1):
        for j in range(1, len(expected)+1):
            cost = 0 if used[i-1] == expected[j-1] else 1
            dp[i][j] = min(dp[i-1][j]+1, dp[i][j-1]+1, dp[i-1][j-1]+cost)
    d = dp[-1][-1]
    return 1 - d / max(len(used), len(expected), 1)   # 1.0 = identical path
```

For open-ended reasoning quality (no single correct path), fall back to an **LLM-judge over the
trajectory** — rubric in [trajectory-eval.md](trajectory-eval.md).

---

## 5. Step efficiency & cost/latency

Accuracy without cost is half the picture. Track per scenario and per **successful** task
(cost of failed runs is real but reported separately).

```python
def efficiency(results):  # results: list of {"success","steps","tokens","latency_s","cost_usd"}
    ok = [r for r in results if r["success"]]
    return {
        "avg_steps":        mean(r["steps"] for r in results),
        "avg_tokens":       mean(r["tokens"] for r in results),
        "avg_latency_s":    mean(r["latency_s"] for r in results),
        "cost_per_success": (sum(r["cost_usd"] for r in results) / len(ok)) if ok else float("inf"),
        "steps_per_success": (sum(r["steps"] for r in results) / len(ok)) if ok else float("inf"),
    }
```

- **cost_per_success** is the number to optimize — it correctly punishes an agent that's cheap per
  run but fails often (you pay for retries).
- **avg_steps** exposes dithering/loops even when the agent eventually succeeds.
- Flag runs that hit `max_steps` — those are silent failures masquerading as timeouts.

Token→USD: multiply input/output tokens by model price (check the `claude-api` skill for current
Anthropic pricing; do not hardcode stale rates).

---

## 6. Recovery / robustness

Real tools fail (500s, empty results, malformed data). A good agent detects and corrects; a bad one
loops or gives up. Measure recovery by **injecting faults** and checking outcome.

```python
def recovery_rate(fault_results):
    # fault_results: runs where a tool error was injected mid-trajectory
    return mean(r["success"] for r in fault_results)

def loop_detection(trace, window=3, repeats=3):
    # flag if the same (tool,args) fires ≥`repeats` times → agent is spiraling
    seen = {}
    for s in trace.steps:
        key = (s["tool"], str(s["args"]))
        seen[key] = seen.get(key, 0) + 1
        if seen[key] >= repeats:
            return True
    return False
```

Fault-injection scenarios to seed: tool returns error, tool returns empty, tool returns wrong-schema
data, user gives contradictory follow-up, required info missing (agent should ask, not hallucinate).

---

## 7. Aggregation & reporting

Never report one number. Emit a per-scenario table + an aggregate row:

```python
def report(scenario_rows):
    return {
        "macro_pass@1":   mean(r["pass@1"] for r in scenario_rows),
        "fleet_pass^k":   mean(r["pass^k"] for r in scenario_rows),   # fraction fully reliable
        "avg_tool_f1":    mean(r["tool_f1"] for r in scenario_rows),
        "avg_traj_score": mean(r["traj_score"] for r in scenario_rows),
        "cost_per_success": sum(r["cost_usd"] for r in scenario_rows) /
                            max(sum(r["n_success"] for r in scenario_rows), 1),
        "n_scenarios":    len(scenario_rows),
    }
```

**Reporting rules:**
- Report `mean ± stddev` for stochastic metrics, and N (trial count).
- Diff against the previous run; a metric with no baseline is noise.
- Break out by scenario category (happy-path vs error-handling vs multi-turn) — aggregates hide
  category regressions.
- A change is a regression only if it moves a metric beyond its run-to-run variance. Measure that
  variance first (run the *same* config twice) — see the `prompt-evaluation-regression` skill for
  statistical-significance gating in CI.
