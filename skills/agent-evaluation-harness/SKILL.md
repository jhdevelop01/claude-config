---
name: agent-evaluation-harness
description: Evaluate multi-step LLM agents — measure task success rate, tool-call accuracy, and trajectory correctness for tool-using agentic systems. Use when building an agent eval harness, scoring agent trajectories, computing pass^k reliability, running or interpreting tau-bench / tau2-bench, SWE-bench, WebArena, or GAIA, wiring LLM-as-judge or deterministic assertions over agent runs, or debugging why an agent regresses. This is for AGENTS (tools, state, multi-turn) — NOT single-shot academic benchmarks like MMLU/HumanEval (see evaluating-llms-harness for those). Not for single-turn prompt/RAG regression testing (see prompt-evaluation-regression); for live production trace scoring see llmops-evaluation-tracing.
---

# Agent Evaluation Harness

## Why agents need a different harness

Single-LLM benchmarks (MMLU, HumanEval — see `evaluating-llms-harness`) score **one prompt → one
answer** against a fixed key. Agents break every assumption behind that:

| Single-LLM eval | Agent eval |
|---|---|
| One turn | Multi-step loop (plan → act → observe → repeat) |
| No side effects | Mutates DB / files / web state |
| Answer == output string | Success == final **world state** (a booked flight, a merged patch) |
| Deterministic scoring | Many valid paths to the same goal; stochastic tool results |
| Cost ~ fixed | Cost/latency vary 10× by path taken |

**Consequence:** a correct final answer can hide a broken trajectory (right answer, wrong tool,
leaked a secret, took 40 steps). A wrong final answer can hide a *nearly*-correct trajectory (one
bad argument). You must score **both the outcome and the path**. That is the whole job of this skill.

**When to reach for this skill:** you have an agent that calls tools over multiple steps and you need
to know if a prompt/model/tool change made it better or worse — reliably, repeatably, in CI.

## The five things you always measure

Pick metrics deliberately; do not report a single number. The core set (full definitions +
formulas + code in **[references/metrics.md](references/metrics.md)**):

1. **Task success rate** — did the agent achieve the goal? Prefer **final-state assertions** over
   string match. Report `pass@1` (avg over trials) AND `pass^k` (*all* k trials pass — the
   reliability metric from τ-bench; `pass^k = p^k` decays fast: 90% success → 43% at k=8).
2. **Tool-call accuracy** — right tool, right arguments, right order. Decompose into
   tool-selection / argument-correctness / ordering. Precision & recall vs. an expected tool set.
3. **Trajectory correctness** — did the path make sense? Exact-match vs. superset vs. LLM-judged.
4. **Step efficiency** — steps, tokens, wall-clock, `$` per successful task. A 5%-more-accurate
   agent that costs 4× may be worse.
5. **Recovery / robustness** — after a tool error or bad observation, does it correct or spiral?

Report them as a table, per scenario and aggregate. One headline number lies.

## Build a custom harness (the skeleton)

Do not start from a benchmark; start from **your** agent's tasks. A harness is four parts:
**scenarios → runner → scorer → aggregator**. Minimal runnable skeleton:

```python
# harness.py — framework-agnostic agent eval skeleton
from dataclasses import dataclass, field
from typing import Callable, Any

@dataclass
class Scenario:
    id: str
    prompt: str                      # initial user request
    setup: Callable[[], Any]         # seed DB/fs/sandbox → returns env handle
    check: Callable[[Any, "Trace"], bool]  # final-state assertion (env, trace) -> pass/fail
    expected_tools: list[str] = field(default_factory=list)  # for tool-call metrics
    max_steps: int = 30

@dataclass
class Trace:
    steps: list[dict] = field(default_factory=list)  # {thought, tool, args, observation}
    tokens: int = 0
    def tools_used(self): return [s["tool"] for s in self.steps if s.get("tool")]

def run_scenario(agent, sc: Scenario) -> Trace:
    env = sc.setup()
    trace = Trace()
    obs = sc.prompt
    for _ in range(sc.max_steps):
        action = agent.step(obs, trace)          # your agent's decision fn
        trace.tokens += action.get("tokens", 0)
        if action["type"] == "final":
            break
        obs = env.execute(action["tool"], action["args"])  # runs tool, mutates env
        trace.steps.append({"tool": action["tool"], "args": action["args"],
                            "observation": obs})
    return trace, env

def score(sc: Scenario, trace: Trace, env) -> dict:
    success = sc.check(env, trace)               # deterministic final-state assertion
    used, exp = trace.tools_used(), sc.expected_tools
    tool_recall = len(set(used) & set(exp)) / len(exp) if exp else None
    return {"id": sc.id, "success": success, "steps": len(trace.steps),
            "tokens": trace.tokens, "tool_recall": tool_recall}

def evaluate(agent, scenarios, trials=3):
    rows = []
    for sc in scenarios:
        results = [score(sc, *run_scenario_wrapped(agent, sc)) for _ in range(trials)]
        p_at_1 = sum(r["success"] for r in results) / trials
        pass_hat_k = all(r["success"] for r in results)      # pass^k for this scenario
        rows.append({"id": sc.id, "pass@1": p_at_1, "pass^k": pass_hat_k,
                     "avg_steps": mean(r["steps"] for r in results)})
    return aggregate(rows)   # macro-avg pass@1, fraction of scenarios with pass^k=True
```

Full version with `run_scenario_wrapped`, LLM-judge scorer, retries, and a `pytest` integration:
**[references/trajectory-eval.md](references/trajectory-eval.md)**.

### Harness build checklist

```
Agent Eval Harness:
- [ ] Step 1: Write 20–50 scenarios from REAL agent failures + happy paths (not synthetic)
- [ ] Step 2: Give each a deterministic final-state check() — assert on env, not on text
- [ ] Step 3: Isolate state — fresh sandbox/DB per run (Docker, tmp dir, or reset fixture)
- [ ] Step 4: Run N≥3 trials/scenario at temperature>0; record full traces to disk (JSONL)
- [ ] Step 5: Score outcome (success) + trajectory (tools) + efficiency (steps/tokens/$)
- [ ] Step 6: Aggregate pass@1, pass^k, cost; diff against previous run in CI
- [ ] Step 7: Keep traces — regressions are debugged from traces, not scores
```

## Choosing a scoring method

Three families, in order of preference — cheaper and more reliable first
(decision guide + anti-patterns in **[references/trajectory-eval.md](references/trajectory-eval.md)**):

1. **Deterministic assertions (final-state)** — best when the goal is checkable: DB row exists,
   file diff applies, tests pass, API returned 200. τ-bench and SWE-bench are entirely this.
   Fast, free, zero variance. **Default to this whenever the outcome is verifiable.**
2. **Deterministic trajectory checks** — assert on the tool sequence (exact / ordered-subset /
   set-membership) and on argument values. Catches "right answer, wrong path".
3. **LLM-as-judge** — only for open-ended quality (helpfulness, tone, reasoning soundness) that
   resists assertions. Pin the judge model+prompt, use a rubric with a scale, calibrate against
   human labels, and **never** let the judge be the same model you're evaluating. Judges are
   noisy — treat scores as directional, not ground truth.

Combine them: assertion for success, trajectory check for path, judge only for the fuzzy residue.

## Standard benchmarks — what each actually measures

Run these to compare against published numbers; steal their *methodology* for your own harness.
Detail, metrics, gotchas, and result-inflation caveats in **[references/benchmarks.md](references/benchmarks.md)**.

| Benchmark | Domain | Measures | Scoring |
|---|---|---|---|
| **τ-bench / τ²-bench** | Airline/retail/telecom, tool+user | Policy-compliant multi-turn tool use; **reliability via pass^k** | Final DB state == goal state |
| **SWE-bench (Verified)** | Real GitHub issues | Can it write a patch that passes hidden tests | fail→pass + pass→pass in Docker |
| **WebArena** | Self-hosted web (shop, GitLab, CMS, forum) | Autonomous web navigation; no partial credit | Programmatic goal check |
| **GAIA** | General assistant, 3 levels | Multi-tool reasoning (web+files+calc) → one exact answer | Exact-match, single answer |

**Caveat (2025):** SWE-bench resolve rates are inflated ~6pt by solution leakage + weak tests;
τ-bench headline `pass@1` hides reliability collapse under `pass^k`. Read the caveats before you
quote a number. See references/benchmarks.md.

## Online eval & tracing (production)

Offline harness scoring answers "did my change regress?". It does **not** tell you how the agent
behaves on live traffic. For production you additionally want: trace capture on every run, sampled
online scoring (assertions + judge) on real sessions, drift/regression alerts, and replay of failed
live traces back into your offline scenario set.

That tracing/observability layer (LangSmith, OpenTelemetry GenAI, Phoenix, Braintrust) is the
sibling concern — **see the `llmops-evaluation-tracing` skill** for instrumentation, span schemas,
and online-eval wiring. This skill owns the *offline* harness; that one owns *online* telemetry.
The bridge: your `Trace` schema above should match your tracing span schema so offline scenarios and
live traces are scored by the same scorers.

## Common failure modes of agent evals

- **Scoring text, not state** — string-matching the final message misses side effects. Assert on env.
- **N=1 trials** — agents are stochastic; one run is noise. N≥3, report variance and pass^k.
- **Shared state across runs** — run 2 sees run 1's mutations. Fresh sandbox every time.
- **No trace persistence** — you can't debug a regression you didn't record. Dump JSONL traces.
- **Judge == subject model** — self-preference bias inflates scores. Use a different judge.
- **Only happy paths** — seed scenarios from real production failures and error injections.
- **One headline number** — a single score hides the accuracy/cost/reliability trade-off.

## References

- **[references/metrics.md](references/metrics.md)** — every metric formula + Python (success rate,
  pass@k vs pass^k, tool precision/recall, trajectory match, efficiency, recovery rate).
- **[references/trajectory-eval.md](references/trajectory-eval.md)** — final-state vs trajectory
  scoring, LLM-judge rubric + calibration, full harness code, pytest integration.
- **[references/benchmarks.md](references/benchmarks.md)** — τ-bench/τ²-bench, SWE-bench, WebArena,
  GAIA deep dives: what they measure, how they score, install pointers, inflation caveats.
