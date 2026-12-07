# Online Evaluation & Trace-Based Debugging

How to score live production traces automatically, alert on quality regressions, and localize "the AI is wrong" reports to a fixable component — plus where this hands off to offline eval.

## Contents
- [Online vs offline eval](#online-vs-offline-eval)
- [Score types & sources](#score-types--sources)
- [LLM-as-judge on live traces](#llm-as-judge-on-live-traces)
- [User feedback & heuristic scores](#user-feedback--heuristic-scores)
- [Alerting & dashboards on scores](#alerting--dashboards-on-scores)
- [Trace-based debugging workflow](#trace-based-debugging-workflow)
- [Closing the loop: traces → datasets](#closing-the-loop-traces--datasets)

## Online vs offline eval

| | **Online (this doc)** | **Offline** |
|--|----------------------|-------------|
| Runs on | Real production traces | Curated datasets |
| When | Continuous, post-deploy | Pre-ship / CI |
| Catches | Drift, long-tail, real-world inputs, cost regressions | Known-case regressions before they ship |
| Verdict | Score attached to each live trace | Aggregate pass rate vs baseline |

They are complementary. Online eval is the only thing that sees inputs your dataset never imagined; offline eval is the only thing that blocks a bad change *before* users hit it. Route offline gating to **prompt-evaluation-regression** (prompts/models) and **agent-evaluation-harness** (agent trajectories).

## Score types & sources

A **score** is a labeled evaluation on a trace or span. Types:

- **NUMERIC** — 0–1 relevance, 1–5 quality, latency-derived.
- **BOOLEAN** — contains_pii, is_refusal, resolved.
- **CATEGORICAL** — intent, failure_mode, sentiment.
- **TEXT** — free-form rationale from a judge.

Sources, cheapest→richest:
1. **Heuristic / code** — regex, length, schema-valid, contains-citation. Deterministic, free, run inline.
2. **User feedback** — 👍/👎, thumbs, star, correction. Highest signal, sparse.
3. **LLM-as-judge** — an evaluator model scores sampled traces on rubric dimensions. Scalable proxy for human judgment; noisier.

## LLM-as-judge on live traces

Configure the platform to run a judge over a **sample** of production traces (100% is expensive) and write scores automatically. Typical dimensions: hallucination/faithfulness, answer relevance, toxicity, PII leakage, helpfulness, format-compliance.

**Managed (Langfuse/Phoenix/LangSmith):** define the evaluator in the UI — pick the judge model, the rubric prompt, which traces to sample, and the output score name/type. It runs server-side; no app code. Prefer this for standard dimensions.

**Custom in-app judge** (when you need domain logic):

```python
def judge_faithfulness(trace_id, context, answer):
    verdict = judge_model(
        f"Context:\n{context}\n\nAnswer:\n{answer}\n\n"
        "Is every claim in the answer supported by the context? "
        "Reply JSON {\"faithful\": bool, \"reason\": str}."
    )
    langfuse.create_score(trace_id=trace_id, name="faithfulness",
                          value=verdict["faithful"], data_type="BOOLEAN",
                          comment=verdict["reason"])
```

**Judge hygiene** (same rigor as offline — see prompt-evaluation-regression for depth): force structured output, give a concrete rubric with examples, mitigate position bias for pairwise, and spot-check judge scores against human labels periodically — a miscalibrated judge silently poisons every dashboard.

## User feedback & heuristic scores

Wire the app to push scores tied to the trace it produced. Return the `trace_id` to the frontend so feedback maps back:

```python
@observe()
def chat(msg):
    ...
    # expose trace id so the UI can attach feedback later
    return {"answer": out, "trace_id": get_client().get_current_trace_id()}

# later, on 👍/👎:
langfuse.create_score(trace_id=tid, name="user_feedback",
                      value=1, data_type="NUMERIC")   # or -1
```

Cheap inline heuristics catch structural failures immediately:

```python
gen.score(name="valid_json", value=is_json(out), data_type="BOOLEAN")
gen.score(name="has_citation", value=bool(CITE_RE.search(out)), data_type="BOOLEAN")
gen.score(name="truncated", value=(finish == "length"), data_type="BOOLEAN")
```

## Alerting & dashboards on scores

Once scores exist, treat them as SLOs:

- **Filter**: "traces where `faithfulness=false` in the last 24h" → triage queue.
- **Aggregate**: daily mean `user_feedback`, % `has_pii=true`, judge-hallucination rate by prompt version.
- **Alert**: page when hallucination rate crosses a threshold, or when a new prompt version's score drops vs the previous — this is how you catch a bad deploy that offline eval missed.
- **Correlate**: join scores with cost/latency — did the cheaper model tank faithfulness? Slice score by `model`/`prompt_version`/`user` to answer.

## Trace-based debugging workflow

When a user reports a bad answer, find the trace (by `session_id`, `user_id`, timestamp, or a surfaced `trace_id`) and walk the span tree **top-down**. Copy this checklist:

```
Debug "the AI was wrong":
- [ ] 1. Locate trace (session_id / user_id / time / trace_id)
- [ ] 2. Retrieval span: right docs returned? (0 docs / wrong docs = RAG bug)
- [ ] 3. LLM input: prompt assembled correctly? context present? not truncated?
- [ ] 4. Tool spans: any error / garbage return the LLM then trusted?
- [ ] 5. LLM output + finish_reason: 'length' = raise max_tokens; refusal = safety
- [ ] 6. Params/version: correct model + prompt version deployed?
- [ ] 7. Reproduce: replay exact input/params; confirm; add case to offline dataset
```

Each step localizes blame to one component:
- **Retrieval returned nothing/irrelevant** ⇒ chunking/embedding/query bug — *not* the LLM. (Hand off to **rag-engineering**.)
- **Prompt missing context or wrong system prompt** ⇒ assembly/template bug.
- **Tool errored and LLM trusted the error string** ⇒ tool contract / error-handling bug. (See **tool-calling-mcp-design**.)
- **finish_reason=length** ⇒ output truncated; raise `max_tokens`.
- **Wrong model/prompt version** ⇒ deploy/config bug.

Without spans this is guesswork; with them it's a 5-minute top-down walk. This is the single highest-value payoff of instrumenting.

## Closing the loop: traces → datasets

Production traces are the best source of eval cases because they're real. When a trace exposes a failure:

1. Add its input (and the corrected expected output) to an **offline dataset**.
2. That dataset feeds **prompt-evaluation-regression** / **agent-evaluation-harness** as a regression case.
3. The fix is validated offline, shipped, then watched online via scores again.

This loop — observe live → capture failures → gate offline → redeploy → observe — is the LLMOps flywheel. Tracing + online eval is the "observe" and "capture" half; offline harnesses are the "gate" half.
