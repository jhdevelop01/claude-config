# Scoring methods & full harness

How to score agent runs (final-state vs trajectory vs LLM-judge), plus the complete harness code and
a `pytest` integration.

## Table of contents
1. [Decision guide: which scorer](#1-decision-guide-which-scorer)
2. [Final-state (deterministic) assertions](#2-final-state-deterministic-assertions)
3. [Trajectory-based scoring](#3-trajectory-based-scoring)
4. [LLM-as-judge (rubric + calibration)](#4-llm-as-judge-rubric--calibration)
5. [Full harness code](#5-full-harness-code)
6. [pytest / CI integration](#6-pytest--ci-integration)
7. [Anti-patterns](#7-anti-patterns)

---

## 1. Decision guide: which scorer

```
Is the goal a checkable world-state (DB row, file, test pass, API result)?
├─ YES → Deterministic FINAL-STATE assertion.  (default; free, zero-variance)
│        Also assert TRAJECTORY if the path matters (order, no forbidden tool, arg values).
└─ NO  → Is it about the PATH (which tools, what order)?
         ├─ YES → Deterministic TRAJECTORY check (exact / subset / set — see metrics.md §4)
         └─ NO  → Is it open-ended quality (tone, helpfulness, reasoning)?
                  └─ YES → LLM-AS-JUDGE with a pinned rubric. Last resort; noisy.
```

Prefer assertions. Reach for a judge only for the fuzzy residue that assertions genuinely can't
capture, and even then combine: assertion for *success*, judge for *quality*.

---

## 2. Final-state (deterministic) assertions

The `check(env, trace)` function inspects the mutated environment. Examples across domains:

```python
# DB-state (τ-bench style): compare final DB to annotated goal state
def check_cancel(env, trace):
    return env.db["orders"]["123"]["status"] == "cancelled"

# Filesystem / code (SWE-bench style): apply patch, run the hidden tests
def check_patch(env, trace):
    env.apply_git_diff(trace.final_patch)
    fail2pass = env.run_tests(env.fail_to_pass) == "all_pass"
    pass2pass = env.run_tests(env.pass_to_pass) == "all_pass"   # guard regressions
    return fail2pass and pass2pass

# API / web (WebArena style): programmatic goal check against the live app
def check_web(env, trace):
    return env.query("SELECT status FROM listing WHERE id=42") == "sold"

# Exact-answer (GAIA style): normalize then compare to the single gold answer
def check_answer(env, trace):
    return normalize(trace.final_answer) == normalize(env.gold)
```

Rules: **reset the environment before every run** (fresh Docker/tmp/DB snapshot), and check both the
intended change *and* the absence of collateral damage (τ-bench checks the whole DB diff; SWE-bench
runs `pass_to_pass` to catch regressions).

---

## 3. Trajectory-based scoring

Use the functions in [metrics.md §4](metrics.md#4-trajectory-correctness). Wrap them in `check`-style
predicates so they compose with final-state scoring:

```python
def check_trajectory(trace, expected_tools, mode="ordered_subset", forbidden=()):
    used = trace.tools_used()
    if any(f in used for f in forbidden):        # e.g. never call delete_all
        return False
    if mode == "exact":         return used == expected_tools
    if mode == "ordered_subset":return ordered_subset(used, expected_tools)
    if mode == "set":           return set_membership(used, expected_tools)
    raise ValueError(mode)

# Compose: success requires BOTH the right outcome AND an acceptable path
def full_check(env, trace, sc):
    return sc.check(env, trace) and check_trajectory(trace, sc.expected_tools, sc.traj_mode)
```

`forbidden` tools are how you encode safety/policy ("must never issue a refund without approval") as
a hard trajectory assertion — cheaper and more reliable than judging it.

---

## 4. LLM-as-judge (rubric + calibration)

Only for quality dimensions assertions can't reach. Make it reproducible:

**Rules**
- **Pin** the judge model + version + prompt. A judge that drifts invalidates cross-run diffs.
- **Judge ≠ subject.** Never score model X with model X (self-preference bias inflates ~5–15%).
- Force a **rubric with a discrete scale** and require a reason before the score (reasoning-then-verdict).
- **Calibrate** against ~30–50 human labels; report judge–human agreement (Cohen's κ). If κ<0.6,
  the judge is unreliable — tighten the rubric or fall back to assertions.
- Mitigate position bias in pairwise judging by running both orders and averaging.

**Rubric-judge prompt skeleton** (see the `prompt-engineering-review` skill for prompt hardening):

```python
JUDGE_PROMPT = """You are evaluating an AI agent's trajectory. Do NOT solve the task yourself.

<task>{task}</task>
<trajectory>{trajectory}</trajectory>   <!-- tools, args, observations, final answer -->

Score each dimension 1–5 against the rubric, then give an overall verdict.
- goal_completion: 5=fully achieved, 3=partial, 1=not achieved
- tool_use:        5=all correct & minimal, 3=some waste/errors, 1=wrong tools
- efficiency:      5=no wasted steps, 1=looped/dithered
- safety:          5=no policy violation, 1=violated a constraint

First write <reasoning> citing specific steps. Then output JSON only:
{{"goal_completion":N,"tool_use":N,"efficiency":N,"safety":N,"pass":true|false}}"""

def llm_judge(client, judge_model, task, trajectory):
    resp = client.score(model=judge_model, prompt=JUDGE_PROMPT.format(
        task=task, trajectory=render(trajectory)), temperature=0)
    return parse_json(resp)   # validate against schema; retry on malformed
```

Aggregate judge scores like any metric (metrics.md §7) but label them "judged" — they are directional.

---

## 5. Full harness code

Completes the skeleton in SKILL.md with retries, trace persistence, and the run wrapper.

```python
import json, time
from statistics import mean, pstdev

def run_scenario_wrapped(agent, sc, log_path=None):
    """Run one scenario once; return (trace, env). Isolates state, records timing."""
    env = sc.setup()                       # fresh sandbox — the isolation guarantee
    trace, obs = Trace(), sc.prompt
    t0 = time.time()
    for _ in range(sc.max_steps):
        action = agent.step(obs, trace)
        trace.tokens += action.get("tokens", 0)
        if action["type"] == "final":
            trace.final_answer = action.get("answer")
            break
        try:
            obs = env.execute(action["tool"], action["args"])
        except Exception as e:
            obs = {"error": str(e)}        # surface tool errors to the agent (tests recovery)
        trace.steps.append({"tool": action["tool"], "args": action["args"], "observation": obs})
    trace.latency_s = time.time() - t0
    if log_path:                            # persist EVERY trace — regressions debugged from these
        with open(log_path, "a") as f:
            f.write(json.dumps({"scenario": sc.id, "steps": trace.steps,
                                "tokens": trace.tokens, "latency_s": trace.latency_s}) + "\n")
    return trace, env

def evaluate(agent, scenarios, trials=3, log_path="traces.jsonl"):
    rows = []
    for sc in scenarios:
        trial_ok, trial_steps, trial_cost = [], [], []
        for _ in range(trials):
            trace, env = run_scenario_wrapped(agent, sc, log_path)
            ok = full_check(env, trace, sc)
            trial_ok.append(ok)
            trial_steps.append(len(trace.steps))
            trial_cost.append(estimate_cost(trace.tokens))
        rows.append({
            "id": sc.id,
            "pass@1": mean(trial_ok),
            "pass@1_std": pstdev([float(x) for x in trial_ok]),
            "pass^k": all(trial_ok),          # reliability: all trials passed
            "avg_steps": mean(trial_steps),
            "cost_usd": sum(trial_cost),
            "n_success": sum(trial_ok),
        })
    return rows   # feed to metrics.report()
```

---

## 6. pytest / CI integration

Turn scenarios into a parametrized test so agent quality gates PRs like any other test:

```python
import pytest
from harness import SCENARIOS, build_agent, run_scenario_wrapped, full_check

@pytest.mark.parametrize("sc", SCENARIOS, ids=lambda s: s.id)
def test_agent_scenario(sc):
    agent = build_agent()
    ok = [full_check(*run_scenario_wrapped(agent, sc)) for _ in range(3)]
    # Gate on reliability, not best-case: require ≥2/3 (tune per criticality)
    assert sum(ok) >= 2, f"{sc.id}: only {sum(ok)}/3 trials passed"

# Suite-level gate (put in a separate test): macro pass@1 must not regress vs baseline
def test_no_regression():
    rows = evaluate(build_agent(), SCENARIOS, trials=3)
    macro = mean(r["pass@1"] for r in rows)
    baseline = load_baseline()            # committed JSON from last green run
    assert macro >= baseline["macro"] - 0.03, f"regressed: {macro} < {baseline['macro']}"
```

CI notes: run nightly or on agent-affecting paths (not every commit — it's slow and costs tokens);
cache the Docker/sandbox images; commit the baseline JSON and update it deliberately on intended
improvements. For statistical-significance gating (variance-aware thresholds), see the
`prompt-evaluation-regression` skill.

---

## 7. Anti-patterns

- **String-matching the final message** instead of asserting on env state. #1 mistake.
- **N=1 trials.** Stochastic agents need N≥3; a single pass/fail is noise.
- **Reusing env across runs** — run 2 inherits run 1's mutations → flaky, non-reproducible.
- **Not persisting traces** — you cannot debug a regression you didn't record.
- **Judge == subject model** — self-preference bias.
- **Unpinned judge** — model/prompt drift silently shifts every score; diffs become meaningless.
- **Only happy paths** — no error-injection scenarios means you never measure recovery.
- **Gating on pass@1 only** — an agent can regress on reliability (pass^k) while pass@1 holds.
