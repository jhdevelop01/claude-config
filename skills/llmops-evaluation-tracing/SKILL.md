---
name: llmops-evaluation-tracing
description: Instrument production LLM apps and agents with tracing, observability, and online evaluation. Use when adding tracing/spans to LLM or agent code, debugging non-deterministic multi-step failures, tracking token cost / latency / error rate, wiring Langfuse, LangSmith, or Arize Phoenix, applying OpenTelemetry GenAI semantic conventions, scoring live traces, versioning prompts, or building an LLM observability dashboard. Triggers on "observability", "tracing", "trace", "span", "Langfuse", "LangSmith", "Phoenix", "OpenTelemetry GenAI", "OTel GenAI", "token cost", "LLM monitoring", "why did my agent fail", "online eval". For offline/CI prompt regression see prompt-evaluation-regression, offline agent-trajectory scoring see agent-evaluation-harness, and single-shot academic benchmarks see evaluating-llms-harness.
---

# LLMOps Evaluation & Tracing — Production Observability for LLMs & Agents

Instrument LLM/agent systems so you can **see every call, cost, and failure** in production.

## Why trace LLM apps (the "why")

Traditional APM (logs + metrics) is not enough for LLM systems because of three properties:

1. **Non-determinism** — the same input yields different outputs. You cannot reproduce a bug from a stack trace; you need the *exact* prompt, model params, and response that ran. Trace = the reproduction artifact.
2. **Multi-step / agentic** — one user request fans out into planner → tool call → retrieval → LLM → tool call → LLM. A failure at step 5 is invisible unless every step is a **span** in one **trace**. "The agent gave a wrong answer" is undebuggable; "the retrieval span returned 0 docs so the LLM hallucinated" is a fix.
3. **Cost & latency are per-call and variable** — tokens (not requests) are the unit of spend. Without per-span token+cost attribution you cannot answer "which prompt/user/feature burns the budget" or "which model call is the p95 latency tail."

Tracing turns an opaque probabilistic pipeline into an inspectable, measurable, improvable system. It is the substrate that **online evaluation** (auto-scoring live traces) and **prompt iteration** are built on.

## The trace/span data model

A **trace** = one end-to-end request (a conversation turn, an agent run). It contains a tree of **spans**. Three span kinds matter for LLM apps:

| Span type | Represents | Key data to capture |
|-----------|-----------|---------------------|
| **LLM / generation** | A model call | model id, params (temp/max_tokens), input messages, output, prompt/completion tokens, cost, finish reason, latency, prompt version |
| **Tool / function** | An agent tool/function call | tool name, arguments (input), return value (output), error, latency |
| **Retrieval** | A vector/DB lookup (RAG) | query, top-k docs + scores, embedding model, latency |
| **Span (generic)** | Orchestration/business logic | name, input, output, metadata (user_id, session_id, tags) |

Every span carries: `input`, `output`, `start/end time`, `status` (ok/error), `metadata`, and links to parent. Attach **session_id** and **user_id** at trace level so you can slice by conversation and by user later.

**Golden rule:** capture input AND output on every span. A span with no output is a black box exactly where you'll need to look.

## Choosing a tool

| Tool | Model | Best for | Notes |
|------|-------|----------|-------|
| **Langfuse** | Open source, self-host or cloud | Teams wanting full control, prompt mgmt + evals + traces in one OSS platform | Python/JS SDK v3 built **on OpenTelemetry**; `@observe` decorator; native cost table. **Default recommendation.** |
| **LangSmith** | Commercial (LangChain) | LangChain/LangGraph shops | Zero-config auto-trace for LangChain; datasets + evals; not OSS |
| **Arize Phoenix** | Open source (local-first) | Local dev, notebooks, RAG debugging | Runs `phoenix.launch_app()` locally; **OpenInference** OTel instrumentors; great trace UI, no account needed |

All three now speak **OpenTelemetry GenAI semantic conventions** to varying degrees, so instrumenting with OTel/OpenInference keeps you portable. Prefer **standard instrumentation (OpenInference/OTel)** over vendor-locked SDK calls when you might switch backends.

- Deep Langfuse setup, cost tracking, prompt versioning, online eval → **[references/langfuse.md](references/langfuse.md)**
- OTel GenAI attribute names, manual span instrumentation, exporters → **[references/otel-genai.md](references/otel-genai.md)**
- Online scoring, trace-based debugging workflows, offline-eval boundary → **[references/online-eval-debugging.md](references/online-eval-debugging.md)**

## Quick start

### Path A — Langfuse (recommended, OSS)

```bash
pip install langfuse openai
export LANGFUSE_PUBLIC_KEY=pk-lf-... LANGFUSE_SECRET_KEY=sk-lf-...
export LANGFUSE_HOST=https://cloud.langfuse.com   # or your self-hosted URL
```

Two lines get you auto-traced OpenAI calls — swap the import:

```python
from langfuse.openai import openai   # drop-in: same API, auto-traced

resp = openai.chat.completions.create(
    model="gpt-4o-mini",
    messages=[{"role": "user", "content": "Explain tracing"}],
)
# → Langfuse now has a generation span with model, tokens, cost, latency
```

Wrap your own multi-step logic with the decorator so tool/retrieval steps nest under one trace:

```python
from langfuse import observe
from langfuse.openai import openai

@observe()                      # generic span — the agent run / request root
def answer(question: str):
    docs = retrieve(question)   # becomes a nested span (see below)
    return generate(question, docs)

@observe()                      # retrieval span
def retrieve(q): ...

@observe(as_type="generation")  # LLM span
def generate(q, docs):
    return openai.chat.completions.create(...)
```

`@observe()` auto-creates the trace on the outermost call and nests every inner `@observe` as a child span. Add context with `get_client().update_current_trace(user_id=..., session_id=..., tags=[...])` inside the root.

### Path B — Arize Phoenix (local, zero-account)

```bash
pip install arize-phoenix openinference-instrumentation-openai opentelemetry-sdk
```

```python
import phoenix as px
from openinference.instrumentation.openai import OpenAIInstrumentor
from phoenix.otel import register

px.launch_app()                 # local UI at http://localhost:6006
tracer_provider = register()    # wires OTel → Phoenix
OpenAIInstrumentor().instrument(tracer_provider=tracer_provider)
# every OpenAI call is now a GenAI-convention span in the local UI
```

### Path C — LangSmith (LangChain apps)

```bash
pip install langsmith
export LANGCHAIN_TRACING_V2=true LANGCHAIN_API_KEY=ls-...
export LANGCHAIN_PROJECT=my-app
```

Any LangChain/LangGraph run is now auto-traced — no code change. For non-LangChain code use the `@traceable` decorator (mirrors `@observe`).

## Common workflows

### Workflow 1: Instrument a multi-step agent

```
Agent instrumentation:
- [ ] Step 1: Set root span per request (trace)
- [ ] Step 2: Span each tool call (name, args, result, error)
- [ ] Step 3: Span each LLM call (model, params, tokens, cost)
- [ ] Step 4: Span retrieval (query, top-k docs+scores)
- [ ] Step 5: Attach user_id / session_id / prompt version
- [ ] Step 6: Verify one trace = full request tree in UI
```

**Why per-step spans:** when the agent loops forever or picks the wrong tool, you replay the exact decision sequence. Flat logs can't show the tree; spans can.

```python
from langfuse import observe, get_client

@observe()
def agent_run(user_msg, user_id, session_id):
    get_client().update_current_trace(
        user_id=user_id, session_id=session_id, tags=["agent-v2"]
    )
    state = plan(user_msg)              # LLM span
    for _ in range(MAX_STEPS):
        tool, args = decide(state)      # LLM span
        result = call_tool(tool, args)  # tool span
        if done(result):
            return finalize(state)      # LLM span
        state = update(state, result)

@observe(as_type="generation")
def plan(msg): ...

@observe()                             # tool span — capture args + result
def call_tool(tool, args): ...
```

### Workflow 2: Track token / cost / latency / error rate

The four production SLOs for LLM apps. Every LLM span must carry token counts so the backend can compute cost from its model-price table (Langfuse & Phoenix ship one; verify your model+version is priced or set `cost_details` manually).

```python
with langfuse.start_as_current_generation(
    name="answer", model="gpt-4o",
    input=messages,
    model_parameters={"temperature": 0.2, "max_tokens": 800},
) as gen:
    resp = call_model(messages)
    gen.update(
        output=resp.text,
        usage_details={"input": resp.prompt_tokens,
                       "output": resp.completion_tokens},
        cost_details={"total": resp.cost_usd},   # omit → computed from price table
    )
```

**Dashboard views to build** (all three tools expose these): cost per day, cost by user/session/prompt-version, p50/p95/p99 latency by model, error rate by span type, token distribution. Slice by `prompt_version` to prove a prompt change lowered cost without hurting quality. Capture **cache-hit** as a span metadata boolean (`cached: true`) when you use a prompt/response cache, so you can measure hit rate and cost saved.

### Workflow 3: Version prompts and correlate to metrics

Hardcoded prompts make regressions invisible — you can't tell which prompt produced a bad trace. Use the tool's **prompt registry**: fetch the prompt by name, and the traces auto-link to the version.

```python
prompt = langfuse.get_prompt("support-agent")     # server-managed, versioned
compiled = prompt.compile(question=q, context=ctx)
with langfuse.start_as_current_generation(
    name="answer", model="gpt-4o", input=compiled,
    prompt=prompt,                                # links trace → prompt version
) as gen:
    ...
```

Now every trace shows which prompt version ran; you can compare cost/latency/scores **across versions** and roll back a bad one. Details → [references/langfuse.md](references/langfuse.md).

### Workflow 4: Online evaluation — auto-score live traces

Offline eval runs on a fixed dataset before ship. **Online eval** scores real production traces continuously, catching drift and long-tail failures a dataset never covers. Two mechanisms:

1. **LLM-as-judge on traces** — the platform runs an evaluator prompt over sampled traces (e.g. hallucination, toxicity, relevance) and attaches a **score** to each. Configure in the UI or SDK.
2. **Code/user-feedback scores** — push a score from your app: explicit heuristics, or a thumbs-up/down from the user tied to `trace_id`.

```python
langfuse.create_score(trace_id=tid, name="user_feedback",
                      value=1, data_type="NUMERIC")   # 👍 from UI
langfuse.create_score(trace_id=tid, name="contains_pii",
                      value=False, data_type="BOOLEAN")
```

Then alert/filter on scores: "show traces where hallucination > 0.5 this week." Full patterns → [references/online-eval-debugging.md](references/online-eval-debugging.md).

### Workflow 5: Trace-based debugging

When a user reports "the bot said something wrong," find the trace (by session_id/user_id/time) and walk the span tree top-down:

1. **Retrieval span** — did it return relevant docs? 0 docs or wrong docs ⇒ RAG bug, not the LLM.
2. **LLM input** — was the prompt assembled correctly? Missing context, wrong system prompt, truncation?
3. **Tool spans** — did a tool error or return garbage the LLM then trusted?
4. **LLM output + finish reason** — `length` finish ⇒ max_tokens too low; refusal ⇒ safety trigger.
5. **Params/version** — wrong model or prompt version deployed?

This top-down span walk localizes 90% of "the AI is wrong" reports to a concrete, fixable component. Checklist → [references/online-eval-debugging.md](references/online-eval-debugging.md).

## Relationship to offline evaluation (boundary)

Tracing/online-eval and offline-eval are complementary, not overlapping:

| | Tracing + online eval (this skill) | Offline eval |
|--|-----------------------------------|--------------|
| **When** | Production, continuous, on real traffic | Pre-ship / CI, on curated datasets |
| **Answers** | "What's happening live? What's it costing? Which real request failed?" | "Does version B beat version A on our benchmark before we deploy?" |
| **Data** | Live traces + attached scores | Fixed labeled datasets |

The bridge: **traces feed datasets.** Interesting/failing production traces get exported into offline eval datasets, closing the loop. For pre-ship regression testing of prompts and agents, hand off to the sibling skills:

- **prompt-evaluation-regression** — offline prompt A/B and regression gates in CI.
- **agent-evaluation-harness** — offline multi-step agent trajectory evaluation.
- **evaluating-llms-harness** — academic model-quality benchmarks (MMLU, etc.).

Use this skill to *observe and score production*; use those to *gate changes before production*.

## Common issues

**No spans appear.** SDK flushes async on a background thread. In short-lived scripts/serverless call `langfuse.flush()` (or `force_flush()` on the OTel provider) before exit, or spans are lost.

**Cost shows $0.** Model id not in the price table (custom/fine-tuned/new model, or version mismatch). Set `cost_details` explicitly, or register the model's price in the tool.

**Spans not nested / orphan traces.** Context not propagated — an inner call ran in a new thread/async task without the parent context, or you created a fresh client. Use the framework's context propagation (`@observe` handles this in-process; across threads pass the trace context explicitly).

**Prompt/response text missing from spans.** Content capture is often opt-in for privacy (e.g. OTel `OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT=true`). Enable it in non-sensitive envs; keep it off (or redact) where PII flows.

**Double instrumentation.** Enabling both an auto-instrumentor and the vendor SDK wrapper on the same client produces duplicate spans. Pick one layer.

## Resources

- Langfuse: https://langfuse.com/docs — OSS LLM engineering platform (traces, evals, prompts)
- LangSmith: https://docs.smith.langchain.com
- Arize Phoenix: https://docs.arize.com/phoenix — local-first OSS tracing
- OpenTelemetry GenAI semconv: https://opentelemetry.io/docs/specs/semconv/gen-ai/
- OpenInference instrumentors: https://github.com/Arize-ai/openinference
