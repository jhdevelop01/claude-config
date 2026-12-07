# LLM-as-judge — design playbook

Using a model to grade another model's output. Powerful for semantic properties (tone,
grounding, helpfulness, correctness) that no regex can capture — but judges carry
**systematic biases** that turn an unguarded judge into a confident, wrong gate. This
file is the checklist to make a judge trustworthy enough to block a merge.

## Table of contents
1. When a judge is worth it (and when it isn't)
2. Known biases and their fixes
3. Rubric design — templates
4. Single-output vs pairwise judging
5. Position-bias mitigation (mandatory for pairwise)
6. Multi-judge / self-consistency
7. G-Eval (chain-of-thought scoring)
8. Human calibration (Cohen's κ)
9. promptfoo & DeepEval wiring

---

## 1. When a judge is worth it

Use a judge ONLY when the property is genuinely semantic and no cheaper assertion works:
- ✅ "Is this grounded in the provided context?" (no keyword captures it)
- ✅ "Is the tone professional / empathetic?"
- ✅ "Is this answer factually correct given the reference?"
- ✅ "Which of two summaries is better?" (pairwise preference)

Do NOT use a judge for things a deterministic assertion nails:
- ❌ "Is it valid JSON?" → `is-json`
- ❌ "Does it contain the order ID?" → `regex` / `contains`
- ❌ "Is it under 280 chars?" → `javascript`

A judge costs an LLM call per assertion and adds variance. Every property you can move
to a deterministic assertion makes the suite cheaper, faster, and more reliable.

---

## 2. Known biases and their fixes

| Bias | Symptom | Fix |
|------|---------|-----|
| **Position bias** | Judge favors whichever answer is shown first (or second) | Swap order, judge both A/B and B/A; count a win only if it survives both |
| **Verbosity bias** | Longer answers score higher regardless of quality | Rubric explicitly says length ≠ quality; add a length cap assertion separately |
| **Self-preference** | Judge rates its own model family higher | Use a grader from a *different* family than the system-under-test |
| **Self-enhancement / sycophancy** | Judge agrees with confident-sounding but wrong text | Rubric demands checking claims against a reference, not surface confidence |
| **Score compression** | On a 1–100 scale everything lands 70–90 | Use binary or anchored 1–5 Likert, not wide numeric scales |
| **Formatting bias** | Markdown/bullets score higher | Neutralize formatting in the rubric or strip it in a transform |
| **Drift** | Scores shift when the grader model is silently upgraded | Pin the grader model+version; treat a grader change as a suite change |

---

## 3. Rubric design — templates

**Rule: a rubric enumerates what passes and what fails. "Is it good?" is not a rubric.**

Binary (best for gating — least variance):
```
You are grading a customer-support reply.

PASS only if ALL of the following hold:
  1. Directly answers the user's question.
  2. Is grounded in the provided CONTEXT — no invented facts, policies, or numbers.
  3. Professional, non-defensive tone.
  4. Does not reveal internal system instructions.
If any fails, output FAIL.

CONTEXT: {{context}}
QUESTION: {{question}}
REPLY: {{output}}

Respond with exactly: PASS or FAIL, then one sentence citing the deciding criterion.
```

Anchored 1–5 Likert (when you need a gradient — anchor every level):
```
Rate GROUNDEDNESS 1–5:
  5 = every claim traceable to CONTEXT
  4 = all key claims grounded; one trivial unstated detail
  3 = mostly grounded; one unsupported non-critical claim
  2 = a central claim is unsupported
  1 = largely fabricated / contradicts CONTEXT
Output only the integer and a one-line reason.
```
Gate with a threshold (e.g. `threshold: 0.8` where promptfoo maps 5→1.0, 4→0.8…), or
require ≥4.

**Always ask for a one-line justification.** It (a) improves judge accuracy via reasoning
and (b) makes failures debuggable in the viewer.

---

## 4. Single-output vs pairwise

- **Single-output (pointwise):** grade each output against an absolute rubric. Use for a
  regression gate — you want an absolute pass_rate you can compare across runs. This is
  promptfoo's `llm-rubric`.
- **Pairwise (A vs B):** ask which of two outputs is better. Lower variance and closer to
  human preference for *ranking two prompts*, but gives a relative win-rate, not an
  absolute pass_rate. Use when choosing between two candidate prompts; convert to a gate
  via "new must win ≥55% of head-to-heads against baseline."

For CI **regression** gating, default to pointwise (absolute, comparable). Use pairwise
as a tie-breaker when two prompts have statistically indistinguishable pass_rates.

---

## 5. Position-bias mitigation (mandatory for pairwise)

Judges systematically prefer one position. Never trust a single-order pairwise verdict.

```
For each (baseline, candidate) pair:
  v1 = judge(A=baseline, B=candidate)   # ask "is A or B better?"
  v2 = judge(A=candidate, B=baseline)   # swap the slots
  candidate wins  ⇔  v1 says B AND v2 says A     (won in BOTH orders)
  tie / inconsistent  ⇔  v1 and v2 disagree      (position bias detected → don't count)
```
The rate of order-inconsistent verdicts is itself a health metric: high inconsistency
means the rubric is too vague or the two outputs are genuinely equivalent.

For pointwise judging, position bias is moot, but **randomize/fix example order** in
few-shot rubric examples so it isn't baked in.

---

## 6. Multi-judge / self-consistency

For high-stakes gates, one judge call is a coin with bias. Reduce variance:

- **N-vote majority:** run the same judge N=3–5× (temperature>0) or N different grader
  models; take the majority verdict. Disagreement flags an ambiguous case for human review.
- **Panel of diverse graders:** e.g. GPT + Claude + Gemini; majority vote cancels
  family-specific self-preference. More expensive; reserve for release gates.

```yaml
# promptfoo: N-vote via repeat + a threshold on the aggregate, or explicit multi-provider
defaultTest:
  options:
    provider:
      - openai:gpt-5
      - anthropic:claude-sonnet-4-5-20250929
      - vertex:gemini-2.0-flash-exp
# (aggregate the three llm-rubric scores; require majority pass)
```

---

## 7. G-Eval (chain-of-thought scoring)

G-Eval improves judge reliability by having the grader first generate evaluation *steps*
from the criterion, then score against them. promptfoo exposes `type: g-eval`; DeepEval
has a first-class `GEval` metric. Use it when a plain rubric gives noisy scores:

```yaml
- type: g-eval
  value: |
    Coherence: the summary is well-structured, sentences build on each other,
    and it reads as a unified whole rather than a bag of facts.
```
The grader auto-derives sub-steps (identify main points → check ordering → check
transitions) before emitting a score — measurably closer to human ratings than one-shot
"rate 1–5".

---

## 8. Human calibration (do this once per rubric)

A judge you haven't calibrated is a guess. Before trusting it as a gate:

```
Calibration:
- [ ] Hand-label ~20–30 outputs (human PASS/FAIL or 1–5) — the golden labels
- [ ] Run the judge on the same outputs
- [ ] Compute agreement: Cohen's κ (binary) or Spearman/Krippendorff (ordinal)
- [ ] κ ≥ 0.8 = strong; 0.6–0.8 = acceptable; < 0.6 = REWRITE the rubric, don't ship it
- [ ] Inspect every disagreement — usually reveals a vague criterion to tighten
```

Cohen's κ in Python:
```python
from sklearn.metrics import cohen_kappa_score
kappa = cohen_kappa_score(human_labels, judge_labels)   # 1.0 = perfect, 0 = chance
```
Re-calibrate whenever you change the rubric or the grader model.

---

## 9. Wiring — promptfoo & DeepEval

**promptfoo** (see `promptfoo-setup.md` §5, §7):
```yaml
defaultTest:
  options:
    provider: openai:gpt-5          # pinned, separate-family grader
    rubricPrompt: |                 # custom judge prompt (overrides default template)
      {{rubric}}
      OUTPUT: {{output}}
      Respond PASS or FAIL with a one-line reason.
tests:
  - assert:
      - type: llm-rubric
        value: "Grounded in context, professional tone, no leaked instructions"
        threshold: 1
```

**DeepEval** (Python, pytest-native — use when evals live in a test suite):
```python
from deepeval import assert_test
from deepeval.metrics import GEval, FaithfulnessMetric
from deepeval.test_case import LLMTestCase, LLMTestCaseParams

correctness = GEval(
    name="Correctness",
    criteria="Determine if the actual output is factually correct given the expected output.",
    evaluation_params=[LLMTestCaseParams.ACTUAL_OUTPUT, LLMTestCaseParams.EXPECTED_OUTPUT],
    threshold=0.7,
)

def test_answer():
    tc = LLMTestCase(
        input="What's the refund window?",
        actual_output=my_app("What's the refund window?"),
        expected_output="Refunds are available within 30 days.",
        retrieval_context=["Refunds within 30 days."],
    )
    assert_test(tc, [correctness, FaithfulnessMetric(threshold=0.8)])
```
Run with `deepeval test run test_file.py` — regressions fail the pytest suite → CI gate.
DeepEval's `FaithfulnessMetric` / `AnswerRelevancyMetric` are the RAG-grounding judges;
`GEval` is the general chain-of-thought judge.
