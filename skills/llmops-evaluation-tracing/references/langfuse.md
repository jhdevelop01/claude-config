# Langfuse — Deep Setup (Python SDK v3)

Open-source LLM engineering platform: tracing, cost, prompt management, online evals in one place. SDK v3 is built **on OpenTelemetry**, so spans are portable and you can also feed other OTel data in.

## Contents
- [Install & configure](#install--configure)
- [Three ways to instrument](#three-ways-to-instrument)
- [Trace/session/user context](#tracesessionuser-context)
- [Cost & token tracking](#cost--token-tracking)
- [Prompt management & versioning](#prompt-management--versioning)
- [Scores (online eval)](#scores-online-eval)
- [Framework integrations](#framework-integrations)
- [Flushing & production gotchas](#flushing--production-gotchas)

## Install & configure

```bash
pip install langfuse   # v3.x — OpenTelemetry-based
```

```bash
export LANGFUSE_PUBLIC_KEY=pk-lf-...
export LANGFUSE_SECRET_KEY=sk-lf-...
export LANGFUSE_HOST=https://cloud.langfuse.com   # or self-host URL (docker compose)
```

Self-host is `git clone langfuse/langfuse && docker compose up` — full platform, your infra, no data leaves. Recommended when traces contain regulated data.

Get the singleton client anywhere:

```python
from langfuse import get_client
langfuse = get_client()          # reads env; reuse — do not construct per request
assert langfuse.auth_check()     # verify keys at boot
```

## Three ways to instrument

Pick the lowest-effort layer that captures what you need. They compose.

### 1. Drop-in OpenAI wrapper (zero refactor)

```python
from langfuse.openai import openai   # same interface, auto-traced
resp = openai.chat.completions.create(model="gpt-4o-mini", messages=[...])
```

Captures model, params, messages, token usage, cost, latency automatically.

### 2. `@observe` decorator (your own functions)

```python
from langfuse import observe

@observe()                       # generic span; root call also opens the trace
def handle(request): ...

@observe(as_type="generation")   # marks an LLM span (gets model/token/cost fields)
def call_llm(prompt): ...
```

The outermost `@observe` opens the trace; nested decorated calls become child spans automatically (in-process context propagation). Return value → span `output`; args → span `input`.

### 3. Context managers (fine control / manual spans)

```python
with langfuse.start_as_current_observation(name="pipeline") as span:
    with span.start_as_current_generation(
        name="answer", model="gpt-4o",
        input={"query": q},
        model_parameters={"temperature": 0.7, "max_tokens": 500},
    ) as gen:
        out = run_model(q)
        gen.update(
            output=out,
            usage_details={"input": 10, "output": 50},
            cost_details={"total": 0.0023},
        )
        gen.score(name="relevance", value=0.95, data_type="NUMERIC")
```

Use this for retrieval spans, tool spans, or when a call isn't a clean function boundary.

## Trace/session/user context

Attach identity + tags at the **trace root** so you can slice dashboards later:

```python
from langfuse import get_client, observe

@observe()
def chat_turn(msg, user_id, session_id):
    get_client().update_current_trace(
        user_id=user_id,
        session_id=session_id,          # groups multi-turn conversation
        tags=["prod", "agent-v2"],
        metadata={"feature": "support"},
    )
    ...
```

`session_id` is what lets you replay a whole conversation; `user_id` powers per-user cost. Set them early — you cannot slice by what you didn't capture.

## Cost & token tracking

Langfuse computes cost from a built-in **model price table** keyed on model id — *if* you pass token usage and the model is priced.

```python
gen.update(
    usage_details={"input": 1200, "output": 350},  # from provider response
    # cost_details omitted → auto-computed from price table
)
```

If cost shows **$0**: the model id isn't in the table (custom/fine-tuned/brand-new model). Fix by either passing explicit `cost_details={"total": <usd>}` or registering a **Model** with a price in the UI/API. Verify version-specific ids (`gpt-4o-2024-08-06`) are matched.

Build dashboards on: cost/day, cost by `user_id`/`session_id`/`tags`/prompt version, token distribution, p50/p95/p99 latency by model. Tag cached responses in metadata (`{"cached": true}`) to measure cache-hit rate and savings.

## Prompt management & versioning

Stop hardcoding prompts — the registry versions them and auto-links traces to the version that ran.

```python
langfuse = get_client()
prompt = langfuse.get_prompt("support-agent")           # latest production label
# prompt = langfuse.get_prompt("support-agent", label="staging")  # or by label
# prompt = langfuse.get_prompt("support-agent", version=4)        # pin a version

compiled = prompt.compile(question=q, context=ctx)       # fills {{variables}}

with langfuse.start_as_current_generation(
    name="answer", model="gpt-4o", input=compiled,
    prompt=prompt,          # ← links this generation to the prompt version
) as gen:
    ...
```

Now the trace UI shows the exact prompt version; you can A/B versions on cost/latency/scores and roll back. `get_prompt` caches client-side (TTL) so it's cheap in the hot path; a label like `production` lets you promote a version without a deploy.

## Scores (online eval)

Scores attach evaluation results to traces/generations. Three sources:

```python
# 1. From code, on a known trace_id (heuristics, user feedback)
langfuse.create_score(trace_id=tid, name="user_feedback", value=1, data_type="NUMERIC")
langfuse.create_score(trace_id=tid, name="has_pii", value=False, data_type="BOOLEAN")
langfuse.create_score(trace_id=tid, name="intent", value="refund", data_type="CATEGORICAL")

# 2. Inside a span (immediate)
gen.score(name="relevance", value=0.9, data_type="NUMERIC")

# 3. Trace-level (root)
langfuse.score_current_trace(name="resolved", value=True, data_type="BOOLEAN")
```

Data types: `NUMERIC`, `BOOLEAN`, `CATEGORICAL`, `TEXT`. **LLM-as-judge** evaluators are configured in the UI to run automatically over sampled traces and write scores — no app code. See [online-eval-debugging.md](online-eval-debugging.md).

## Framework integrations

- **LangChain / LangGraph**: attach the `CallbackHandler` — every chain step becomes a span.
  ```python
  from langfuse.langchain import CallbackHandler
  chain.invoke(input, config={"callbacks": [CallbackHandler()]})
  ```
- **LlamaIndex**: OTel/instrumentation handler auto-spans retrieval + synthesis.
- **Anthropic / others**: wrap with `@observe(as_type="generation")` and call `gen.update(...)` with usage from the provider response, or use an OpenInference/OTel instrumentor exporting to Langfuse's OTLP endpoint.
- **Any OTel source**: since v3 is OTel-native, point an OTLP exporter at Langfuse to ingest spans from non-Python services.

## Flushing & production gotchas

- **Flush before exit.** Spans batch on a background thread. In scripts, serverless, or CLIs call `langfuse.flush()` at the end or lose the tail. Long-running servers flush automatically.
- **Reuse the client** (`get_client()`); constructing per request breaks context nesting and leaks threads.
- **Sampling** for high volume: set a trace sample rate to control cost of the observability layer itself.
- **PII**: mask via the SDK's masking hook or disable content capture in regulated envs; keep identity in `user_id` (an opaque id), not raw PII.
- **Double spans**: don't combine `langfuse.openai` wrapper *and* a separate OTel OpenAI instrumentor on the same client.
