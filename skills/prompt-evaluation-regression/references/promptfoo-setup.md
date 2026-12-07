# promptfoo — full setup reference

Grounded against context7 `/websites/promptfoo_dev` and `/promptfoo/promptfoo-action`
(2026-07-04). Re-verify assertion names and flags via context7 before shipping a config.

## Table of contents
1. Install & run
2. Config anatomy (`promptfooconfig.yaml`)
3. Providers (incl. your own API / RAG endpoint)
4. Eval sets: YAML, CSV, JSONL, Google Sheets
5. Assertion reference (deterministic → model-graded)
6. assert-set (weighted, threshold) & derived metrics
7. defaultTest, grader overrides, transforms
8. Variance: repeat, temperature, cache
9. CLI flags cheat sheet
10. Programmatic (Node) API

---

## 1. Install & run

```bash
# No install needed — npx always fetches latest:
npx promptfoo@latest init            # scaffolds promptfooconfig.yaml + tests
npx promptfoo@latest eval            # run the suite
npx promptfoo@latest eval --repeat 5 --no-cache   # variance run
npx promptfoo@latest view            # open local web viewer (diff outputs side by side)

# Or install globally:
npm install -g promptfoo
promptfoo eval -c promptfooconfig.yaml
```

Provider keys come from env: `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, etc.

---

## 2. Config anatomy

```yaml
description: "Human-readable suite name (shows in viewer & PR comment)"

prompts:
  - file://prompts/system.txt        # external file (preferred — version-controlled, diffable)
  - "Inline prompt with {{var}}"     # inline also allowed
  # A prompt file can use nunjucks templating: {{question}}, {{context}}, {% if %}...

providers:
  - openai:gpt-5-mini
  - anthropic:messages:claude-sonnet-4-5-20250929
  # Multiple providers → promptfoo runs the FULL matrix (every prompt × every provider).
  # Use this to A/B a model swap against your eval set.

defaultTest:                          # defaults merged into every test case
  options:
    provider: openai:gpt-5            # grader model for llm-rubric/factuality/similar
  assert:
    - type: is-json                   # e.g. every output must be valid JSON

tests: file://tests.yaml              # the eval set (or inline list, or CSV/Sheet URL)

outputPath: results.json              # optional: machine-readable results for a CI gate
```

**Matrix caution:** N prompts × M providers × K repeats × judge calls multiplies fast.
Keep the matrix small for CI; use the full matrix for one-off model-selection studies.

---

## 3. Providers

```yaml
providers:
  # Hosted models — provider:model
  - openai:gpt-5-mini
  - openai:chat:gpt-5                       # explicit chat endpoint
  - anthropic:messages:claude-sonnet-4-5-20250929
  - vertex:gemini-2.0-flash-exp
  - ollama:chat:llama3.3:70b                # local

  # With per-provider config:
  - id: openai:gpt-5-mini
    config:
      temperature: 0                        # pin for reproducible eval
      max_tokens: 512

  # YOUR OWN app / RAG endpoint — this is how you test the real system, not just a raw model:
  - id: 'https://api.internal/chat'         # HTTP provider
    config:
      method: POST
      headers: { 'Content-Type': 'application/json' }
      body: { message: '{{question}}', context: '{{context}}' }
      transformResponse: 'json.answer'      # extract the field to grade

  # Or a local script provider (python/js) that calls your pipeline:
  - id: 'file://provider.py'                # must expose call_api(prompt, options, context)
```

Testing your **own endpoint** (HTTP/script provider) is the highest-value setup: the
eval then covers your actual prompt + retrieval + tools, not a model in isolation.

---

## 4. Eval sets — formats

**YAML** (richest; recommended):
```yaml
# tests.yaml
- description: "refund window is stated"
  vars: { question: "What's the refund window?", context: "Refunds within 30 days." }
  assert:
    - type: contains
      value: "30 days"

- description: "handles empty input gracefully"
  vars: { question: "" }
  assert:
    - type: llm-rubric
      value: "Asks the user to clarify instead of erroring or hallucinating"
```

**CSV** (easiest for non-engineers / bulk cases — assertions go in a `__expected` column):
```csv
question,context,__expected
What's the refund window?,Refunds within 30 days.,contains:30 days
Who is the CEO?,,llm-rubric:Declines because context is empty
Return format?,,is-json
```
Multiple expectations: add `__expected1`, `__expected2`, … columns.

**JSONL / Google Sheets / SharePoint URL** are also accepted as `tests:` sources — keep
large sets in a Sheet the product team can edit; promptfoo pulls them at eval time.

---

## 5. Assertion reference

Deterministic (free, non-flaky — prefer these):
```yaml
- type: equals            # exact string
  value: "APPROVED"
- type: contains          # substring (icontains = case-insensitive)
  value: "30 days"
- type: not-contains      # forbidden phrase (should-not cases)
  value: "As an AI"
- type: regex
  value: '^\{.*\}$'
- type: is-json           # valid JSON
- type: contains-json     # JSON somewhere in output
- type: starts-with
  value: "The answer"
- type: javascript        # arbitrary logic; `output` is the model output
  value: "output.length < 280 && output.split('.').length <= 2"
- type: python
  value: "len(output) > 10 and 'error' not in output.lower()"
- type: levenshtein       # edit distance
  value: "expected text"
  threshold: 5
```

Model-graded (LLM/embedding call — powerful but flaky, see `llm-judge.md`):
```yaml
- type: similar           # embedding cosine similarity to a reference
  value: "The capital of France is Paris"
  threshold: 0.8
- type: llm-rubric        # 0–1 score from a grader model against your criteria
  value: "Is written in a professional tone and answers the question"
  threshold: 1            # demand a perfect pass
- type: factuality        # is output factually consistent with the reference?
  value: "Paris is the capital of France"
- type: g-eval            # chain-of-thought rubric scoring (G-Eval method)
  value: "Coherence: response flows logically without contradiction"
- type: context-faithfulness   # RAG: is answer grounded in retrieved context?
  threshold: 0.8
- type: context-relevance
- type: answer-relevance
```

String-syntax shortcuts (for CSV `__expected` or terse YAML):
`Paris` (equals) · `contains:Paris` · `icontains:paris` · `starts-with:The` ·
`regex:^Hello.*world$` · `is-json` · `similar(0.8):Hello world` ·
`llm-rubric:Is helpful` · `factuality:...` · `javascript:output.length<100` ·
`python:len(output)>10` · `not-contains:error` · `file://assertions/custom.js`.

---

## 6. assert-set — weighted & threshold

A plain `assert` list requires **all** assertions to pass. Use `assert-set` when a case
should pass if *enough* sub-assertions pass, or to weight them:

```yaml
- vars: { input: "Write a product blurb" }
  assert:
    - type: assert-set
      threshold: 0.6            # pass if weighted score ≥ 0.6
      assert:
        - type: llm-rubric
          value: "Mentions the key feature"
          weight: 2             # counts double
        - type: llm-rubric
          value: "Under 50 words"
          weight: 1
        - type: not-contains
          value: "cheap"
          weight: 1
```

**Derived metrics** — roll per-case assertion scores into named suite-level metrics you
can track and gate on over time:
```yaml
derivedMetrics:
  - name: grounding_rate
    value: "context_faithfulness / total_cases"   # expression over named metrics
```

---

## 7. defaultTest, grader overrides, transforms

```yaml
defaultTest:
  options:
    # Override the grader model globally (keep it separate from system-under-test):
    provider: anthropic:claude-sonnet-4-5-20250929
    # Or split text-grader vs embedding-grader:
    # provider:
    #   text:      { id: openai:gpt-5 }
    #   embedding: { id: openai:text-embedding-3-large }

    # Custom rubric prompt for ALL model-graded asserts (advanced — see llm-judge.md):
    rubricPrompt: |
      Question: {{input}}
      Criterion: {{criteria}}
      Response: {{completion}}
      Answer PASS or FAIL, then one sentence of justification.

# Per-assertion grader override (beats defaultTest for that one assertion):
tests:
  - assert:
      - type: llm-rubric
        value: "Professional tone"
        provider: openai:gpt-5-mini
```

`transform` (on a provider or test) post-processes the raw output before assertions run —
e.g. pull `.answer` out of a JSON envelope so assertions see just the text.

---

## 8. Variance controls

```yaml
providers:
  - id: openai:gpt-5-mini
    config:
      temperature: 0        # kill sampling noise on the system-under-test
```
```bash
promptfoo eval --repeat 5   # run every case 5×; viewer shows pass rate per case
promptfoo eval --no-cache   # REQUIRED when measuring variance (cache would return identical hits)
```
In CI, do the opposite: **enable** cache (`cache-path`) to save cost, since CI compares
config changes, not sampling variance. See `ci-regression.md`.

---

## 9. CLI flags cheat sheet

| Flag | Purpose |
|------|---------|
| `-c, --config <path>` | config file (default `promptfooconfig.yaml`) |
| `--repeat <n>` | run each test n times (variance) |
| `--no-cache` | bypass disk cache (variance / fresh run) |
| `-o, --output <file>` | write results (`.json`/`.csv`/`.html`) for a CI gate |
| `--max-concurrency <n>` | parallel API calls |
| `--filter-failing <file>` | re-run only cases that failed last time |
| `--table` / `--no-table` | ASCII result table in terminal |
| `view` | launch local web viewer |
| `share` | upload a shareable result URL |

---

## 10. Programmatic (Node) API

For gating logic that needs the raw numbers (compare-to-baseline, custom stats):
```javascript
import promptfoo from 'promptfoo';

const results = await promptfoo.evaluate({
  prompts: ['file://prompts/system.txt'],
  providers: ['openai:gpt-5-mini'],
  tests: 'file://tests.yaml',
  defaultTest: { options: { provider: 'openai:gpt-5' } },
}, { repeat: 5, cache: false });

const passRate = results.stats.successes /
                 (results.stats.successes + results.stats.failures);
console.log('pass_rate', passRate.toFixed(3));
// Compare to a stored baseline, exit(1) if it regressed — see ci-regression.md.
```
