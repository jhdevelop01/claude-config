# Agent benchmarks — what each measures & how it scores

Deep dives on the four benchmarks that matter for tool-using agents. Goal: know what a headline
number *means*, steal the scoring methodology for your own harness, and avoid quoting inflated
numbers. All four are **final-state / deterministic** scored — none rely on an LLM-judge for the
core metric, which is why they're trusted.

## Table of contents
1. [τ-bench / τ²-bench](#1-τ-bench--τ²-bench)
2. [SWE-bench (Verified)](#2-swe-bench-verified)
3. [WebArena](#3-webarena)
4. [GAIA](#4-gaia)
5. [Cross-cutting caveats](#5-cross-cutting-caveats)

---

## 1. τ-bench / τ²-bench

**What it measures:** whether an agent can hold a **multi-turn conversation with a (simulated) user**
while using **domain API tools** and obeying **domain policy** (e.g. airline refund rules). This is
the benchmark closest to a real customer-service/ops agent — it tests interaction + rule-following,
not just single tool calls.

- **Domains:** airline, retail (τ-bench); τ²-bench adds telecom and a **dual-control** setting where
  *both* the user and the agent can call tools (the user isn't a passive oracle).
- **Setup:** agent has domain tools + a policy document; a user simulated by an LLM drives a
  conversation with a hidden goal.
- **Scoring — final DB state:** after the conversation, the database state is compared against the
  annotated **goal state**. Reward is 1 only if the state matches (and no forbidden mutation
  happened). Pure deterministic assertion — no judge.
- **Headline metric:** `pass@1`. **Reliability metric:** **`pass^k`** — run each task k times, credit
  only if *all* k succeed. `pass^k = p^k` decays exponentially, exposing that agents that look good
  at pass@1 are unreliable in repetition (the benchmark's central finding).

**Steal this:** the goal-state-diff scoring pattern and pass^k. If your agent mutates a DB, copy
τ-bench's "diff the whole DB against an annotated goal" approach — it catches collateral damage a
narrow assertion misses.

- Paper: https://arxiv.org/abs/2406.12045 (τ-bench) · https://arxiv.org/abs/2506.07982 (τ²-bench)
- Code: https://github.com/sierra-research/tau2-bench

---

## 2. SWE-bench (Verified)

**What it measures:** can an agent resolve a **real GitHub issue** by producing a code patch that
passes the repo's hidden tests. The canonical coding-agent benchmark.

- **Variants:** full SWE-bench (2,294 issues), **SWE-bench Verified** (500 human-validated issues —
  use this; the full set has noisy/unsolvable items), SWE-bench Lite, and language variants.
- **Setup:** agent gets the repo at the buggy commit + the issue text. It must output a `git diff`.
- **Scoring — test execution in Docker:** the harness mounts a container, applies the patch, and
  runs the test suite. Success requires **`fail_to_pass`** (the tests that demonstrate the bug now
  pass) **AND `pass_to_pass`** (previously-passing tests still pass — a regression guard). Metric is
  `% resolved` (≈ pass@1).
- **Why the pass_to_pass check matters:** it's the same principle as your harness checking "no
  collateral damage." A patch that fixes the bug but breaks other tests scores 0.

**Steal this:** the two-invariant check (fail→pass + pass→pass). Any code/state-mutating agent eval
should verify both "did the intended thing happen" and "did nothing else break."

**Inflation caveat (2025):** reported resolve rates are inflated ~6 percentage points by
(a) **solution leakage** — up to ~33% of "passed" patches had the fix hinted in the issue text;
(b) **weak test suites** — 12–22% of "passing" patches were logically wrong but not caught. Tools
like PatchDiff/UTBoost flag ~30% of plausible patches as behaviorally divergent. Treat leaderboard
numbers as an upper bound.

- Site/leaderboard: https://www.swebench.com · Paper: https://arxiv.org/abs/2310.06770

---

## 3. WebArena

**What it measures:** autonomous **web navigation** — an agent driving a browser through realistic,
self-hosted sites to complete natural-language tasks.

- **Environment:** fully self-hosted reproductions of an e-commerce store, a **GitLab** instance, a
  CMS, a **Reddit-like forum**, and a maps app (no live internet → reproducible).
- **Tasks:** 812 tasks. **No partial credit** — the goal is achieved or it isn't.
- **Scoring — programmatic goal check:** each task has a hand-written checker that inspects final app
  state or the returned answer (e.g. "was the listing marked sold?", string-match on required info).
  Deterministic, not judged.
- **Numbers:** human success ~78%; early agents ~14%, now ~60%+ for strong agents. The human–agent
  gap is the point — web agents are still unreliable on long-horizon tasks.

**Steal this:** self-hosted, reset-able environments for reproducibility, and per-task programmatic
checkers. (Related: WebVoyager scores live-web tasks with a multimodal judge — noisier; prefer
WebArena's deterministic style when you can host the env.)

- Site: https://webarena.dev · Paper: https://arxiv.org/abs/2307.13854

---

## 4. GAIA

**What it measures:** **general-assistant** capability — real-world questions that require chaining
web browsing, file parsing, multi-modal input, and calculation into **one exact answer**.

- **Structure:** 466 questions across **3 difficulty levels** — Level 1 (short tool chains),
  Level 2 (multi-step, multiple tools), Level 3 (long chains: browse + parse files + compute +
  reason over several sources).
- **Scoring — exact match:** every question has a **single unambiguous answer**; scoring is
  quasi-exact-match after normalization. No subjective grading, no judge.
- **Numbers:** humans ~92%; GPT-4+plugins scored ~15% at launch (2023); best agents now ~75%. The
  design goal: conceptually simple for humans, hard for agents — the gap measures real assistant
  competence, not trivia.

**Steal this:** the "single normalized gold answer → exact match" pattern for any agent task with a
verifiable answer. It's the cheapest reliable scorer that exists.

- Paper: https://arxiv.org/abs/2311.12983 · Leaderboard: HF `gaia-benchmark/leaderboard`

---

## 5. Cross-cutting caveats

- **Headline numbers are upper bounds.** Solution leakage, weak checkers, and pass@1-only reporting
  all inflate. Read the benchmark's own errata before quoting.
- **pass@1 ≠ reliability.** τ-bench's pass^k shows a 90%-pass@1 agent can be ~50% reliable at k=8.
  Always ask "over how many trials?"
- **Contamination.** Public benchmarks leak into training data over time; a rising score may be
  memorization. Your **private, domain-specific** harness (built per SKILL.md) is contamination-proof
  and the number that actually predicts production behavior. Benchmarks calibrate; your harness decides.
- **Environment parity.** Benchmark scores assume their exact harness (Docker image, tool set, step
  limit). Re-running with a different scaffold gives different numbers — the scaffold is part of the
  measurement, not just the model.
- **Use benchmarks to calibrate methodology, not to ship.** Copy their scoring patterns
  (goal-state diff, fail→pass+pass→pass, programmatic checker, exact-match) into your own scenarios.
