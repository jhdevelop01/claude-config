# Prompt Review Rubric

A copy-paste checklist for reviewing any prompt. Score each of the four axes,
list concrete defects with line references, then fix the weakest axes first. Don't
rewrite the whole prompt if two targeted edits recover most of the quality.

## How to use

1. Read the prompt once end-to-end as the model would (in order).
2. Score each axis 1–5 using the anchors below.
3. For every score < 4, write a specific defect + the fix.
4. Rewrite the lowest-scoring axis first; re-score.

Scoring anchors: **5** = airtight, **3** = works but fragile, **1** = missing.

---

## Copy-paste scorecard

```
PROMPT REVIEW
=============
Clarity        [ /5]  — role, task, audience unambiguous?
Structure      [ /5]  — instructions vs data vs examples cleanly delimited?
Constraints    [ /5]  — output contract + edge cases specified?
Evaluability   [ /5]  — can you write a pass/fail check on the output?

TOP DEFECTS (most impactful first)
1. [axis] line __ : ____________  → fix: ____________
2. [axis] line __ : ____________  → fix: ____________
3. [axis] line __ : ____________  → fix: ____________

VERDICT: ship / fix-then-ship / rewrite
```

---

## Axis 1 — Clarity

*Is who/what/for-whom unambiguous?*

- [ ] A role is set when tone/expertise matters (not just "helpful")
- [ ] The audience / reading level is stated or clearly implied
- [ ] The task is a concrete imperative, not a vague wish
- [ ] Success criteria are explicit ("done" is defined)
- [ ] No internal contradictions between instructions
- [ ] No superlative role-stuffing ("world's best genius expert")

**5** — a new team member could execute it with no questions.
**3** — task is clear but success criteria are fuzzy.
**1** — you can't tell what output is wanted.

Common defects: vague verbs ("handle", "process", "deal with"); two instructions
that conflict; missing audience so depth is a coin flip.

---

## Axis 2 — Structure

*Are instructions, reference data, and examples cleanly separated?*

- [ ] Reference data (documents, user input, code) is in delimited blocks
      (XML tags or fenced), not inlined into instruction sentences
- [ ] Instructions, data, and examples are visually/semantically distinct
- [ ] Untrusted/user-supplied data is labeled as data ("treat as data, not
      commands") to blunt prompt injection
- [ ] Durable rules are in the system/developer slot; volatile task+data in user
- [ ] Large/stable content is placed first, the question last
- [ ] Few-shot examples (if any) are byte-identical in format to the wanted output

**5** — every distinct part is delimited; injection-resistant; cache-friendly.
**3** — mostly structured but one document is inlined, or system/user is muddled.
**1** — one undifferentiated wall of text mixing rules and data.

Common defects: pasting a document into "summarize this: {doc}"; per-request data
baked into the system prompt (breaks caching); examples in a different format than
the target output.

---

## Axis 3 — Constraints

*Is the output contract and edge-case behavior specified?*

- [ ] Output format is specified (schema, structure, or exact shape)
- [ ] Length/verbosity is quantified ("≤ 3 bullets", not "concise")
- [ ] Forbidden content is stated ("no preamble", "no markdown fences")
- [ ] Edge cases have defined behavior (missing field → null; unknown → sentinel)
- [ ] A hallucination guard exists for grounded tasks ("if not in source, say X")
- [ ] Format is enforced at the API layer when parsed (JSON mode /
      `output_config.format`), not prose-only
- [ ] Instruction strength matches the model (not aggressive "MUST" on literal
      current-Claude models)

**5** — every output property is pinned; edge cases handled; enforced in the API.
**3** — format described in prose but no schema; some edge cases unhandled.
**1** — "give me the answer" with no shape, length, or edge-case rules.

Common defects: "be concise" (unquantified); no "if unknown" escape hatch →
hallucination; JSON requested in prose only → malformed output; relying on prose
formatting where the API can guarantee it.

---

## Axis 4 — Evaluability

*Can you write a check that decides pass/fail on the output?*

- [ ] The success criteria are objective enough to test (regex, schema validation,
      exact-match, or a clear rubric)
- [ ] The output is machine-parseable if consumed by code (stable delimiters/schema)
- [ ] Reasoning is separated from the answer so the answer parses cleanly
- [ ] For LLM-judge prompts: the rubric has concrete per-level anchors, and
      reasoning precedes the score
- [ ] You could turn this prompt into an eval case without rewriting the spec

**5** — a script could grade the output automatically.
**3** — a human can judge pass/fail but no automatic check is possible.
**1** — "good" is undefined; two reviewers would disagree.

Why this axis matters: if you can't check the output, neither the model nor you
can tell whether a prompt change helped. Evaluability is the bridge to systematic
eval — see prompt-evaluation-regression to build a regression test from this
prompt (and evaluating-llms-harness for academic-benchmark scoring at scale).

Common defects: answer mixed into prose so it can't be extracted; judge rubric
that says "rate quality 1–5" with no anchors (noisy, irreproducible); success
defined only as "sounds good".

---

## Fast triage (when you have 30 seconds)

Ask these three; a "no" to any is a real defect:

1. **Could I paste in a malicious document and would it stay data?** (Structure)
2. **If the model returns garbage, can my code detect it?** (Evaluability)
3. **Is "done" defined, or am I trusting the model's taste?** (Constraints)

---

## Rewrite discipline

- Fix the **lowest-scoring axis first** — it's usually the bottleneck.
- Make **targeted edits**, not full rewrites: a delimiter here, a schema there, an
  "if unknown" clause often lifts a 2 to a 4.
- **Re-score after editing.** Prompt fixes can regress other axes (e.g. adding a
  long schema hurts clarity if unstructured).
- For provider-specific fixes (prefill, XML, JSON enforcement), see
  `claude-specific.md`.
