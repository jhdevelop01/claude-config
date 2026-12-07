# OpenTelemetry GenAI Semantic Conventions

Instrument LLM/agent code with **vendor-neutral** OTel spans so any backend (Langfuse, Phoenix, Grafana/Tempo, Jaeger, Datadog, Honeycomb) can read them. GenAI semantic conventions standardize the span names, attributes, and events for model/tool/agent operations. Prefer these over ad-hoc attribute names — portability and dashboard reuse depend on the shared vocabulary.

> Status: the GenAI semconv are **incubating/experimental** and evolving (message capture is migrating from span *events* toward `gen_ai.input.messages`/`gen_ai.output.messages` attributes). Pin instrumentor versions and re-check the spec before relying on exact shapes.

## Contents
- [Span naming](#span-naming)
- [Core attributes](#core-attributes)
- [Operation-specific attributes](#operation-specific-attributes)
- [Capturing messages (input/output)](#capturing-messages-inputoutput)
- [Metrics](#metrics)
- [Auto-instrumentation (OpenInference & contrib)](#auto-instrumentation-openinference--contrib)
- [Manual instrumentation example](#manual-instrumentation-example)
- [Exporter setup](#exporter-setup)

## Span naming

Span name = `{gen_ai.operation.name} {model}` for a model call, e.g. **`chat gpt-4o`**, **`embeddings text-embedding-3-small`**. For tools: **`execute_tool {tool_name}`**. For agent spans: **`invoke_agent {agent_name}`**. Low cardinality on the operation prefix keeps aggregation clean.

`gen_ai.operation.name` values: `chat`, `text_completion`, `embeddings`, `execute_tool`, `invoke_agent`, `create_agent`.

## Core attributes

Attach to every GenAI/model span:

| Attribute | Example | Meaning |
|-----------|---------|---------|
| `gen_ai.operation.name` | `chat` | The operation |
| `gen_ai.provider.name` | `openai`, `anthropic`, `aws.bedrock` | Provider (older instrumentors emit `gen_ai.system`) |
| `gen_ai.request.model` | `gpt-4o-2024-08-06` | Requested model id |
| `gen_ai.response.model` | `gpt-4o-2024-08-06` | Model that actually served |
| `gen_ai.request.temperature` | `0.2` | Sampling temp |
| `gen_ai.request.max_tokens` | `800` | Cap |
| `gen_ai.request.top_p` | `0.9` | Nucleus sampling |
| `gen_ai.usage.input_tokens` | `1200` | Prompt tokens (cost driver) |
| `gen_ai.usage.output_tokens` | `350` | Completion tokens (cost driver) |
| `gen_ai.response.id` | `chatcmpl-...` | Provider response id |
| `gen_ai.response.finish_reasons` | `["stop"]` | Why generation ended (`length` ⇒ truncated) |

Cost is **not** a standard attribute — backends derive it from `input_tokens`/`output_tokens` × their price table, or you add a custom `gen_ai.usage.cost` yourself.

## Operation-specific attributes

- **Tool call** (`execute_tool`): `gen_ai.tool.name`, `gen_ai.tool.call.id`, `gen_ai.tool.type`, plus tool arguments/result (often as attributes or events depending on instrumentor).
- **Agent** (`invoke_agent`): `gen_ai.agent.name`, `gen_ai.agent.id`, `gen_ai.agent.description`.
- **Embeddings**: `gen_ai.request.model`, `gen_ai.usage.input_tokens`.
- **Conversation grouping**: `gen_ai.conversation.id` links spans of one multi-turn session (analogous to Langfuse `session_id`).

## Capturing messages (input/output)

Prompt/response text is **opt-in** (privacy). Two shapes exist as the spec migrates:

1. **Newer**: `gen_ai.input.messages` / `gen_ai.output.messages` attributes (structured message arrays).
2. **Older**: span *events* — `gen_ai.system.message`, `gen_ai.user.message`, `gen_ai.assistant.message`, `gen_ai.choice`.

Enable capture with the env flag (name varies by instrumentor generation):

```bash
export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT=true
# some instrumentors: OTEL_GENAI_CAPTURE_MESSAGE_CONTENT / OTEL_SEMCONV_STABILITY_OPT_IN
```

Leave off (or redact) where PII flows; on in non-sensitive envs — spans without message content can't be debugged.

## Metrics

Beyond spans, GenAI defines standard **metrics** for dashboards/alerts:

- `gen_ai.client.token.usage` — histogram of tokens (dimensions: `gen_ai.operation.name`, model, `gen_ai.token.type`=input/output).
- `gen_ai.client.operation.duration` — histogram of call latency (build p95/p99 SLOs from this).

These roll up across all traces without querying individual spans — use them for the cost/latency/error dashboards; use spans for drill-down.

## Auto-instrumentation (OpenInference & contrib)

Fastest path to conventioned spans — no manual attribute setting.

**OpenInference** (Arize) instrumentors, backend-agnostic OTLP:

```bash
pip install openinference-instrumentation-openai opentelemetry-sdk \
            opentelemetry-exporter-otlp
```

```python
from openinference.instrumentation.openai import OpenAIInstrumentor
OpenAIInstrumentor().instrument()     # every OpenAI call → GenAI span
```

Instrumentors exist for OpenAI, Anthropic, Bedrock, LangChain, LlamaIndex, DSPy, CrewAI, Google GenAI, etc. **opentelemetry-python-contrib** ships an official `instrumentation-genai` family too:

```python
from opentelemetry.instrumentation.google_genai import GoogleGenAiSdkInstrumentor
GoogleGenAiSdkInstrumentor().instrument()
```

Well-known enum values live in `opentelemetry.semconv._incubating.attributes.gen_ai_attributes`.

## Manual instrumentation example

When no instrumentor fits (custom provider), set attributes yourself:

```python
from opentelemetry import trace
tracer = trace.get_tracer("my.llm.app")

def chat(messages, model="gpt-4o"):
    with tracer.start_as_current_span(f"chat {model}") as span:
        span.set_attribute("gen_ai.operation.name", "chat")
        span.set_attribute("gen_ai.provider.name", "openai")
        span.set_attribute("gen_ai.request.model", model)
        span.set_attribute("gen_ai.request.temperature", 0.2)
        try:
            resp = provider_call(messages, model)
        except Exception as e:
            span.set_status(trace.Status(trace.StatusCode.ERROR))
            span.record_exception(e)      # emits standard `exception` event
            raise
        span.set_attribute("gen_ai.response.model", resp.model)
        span.set_attribute("gen_ai.usage.input_tokens", resp.prompt_tokens)
        span.set_attribute("gen_ai.usage.output_tokens", resp.completion_tokens)
        span.set_attribute("gen_ai.response.finish_reasons", [resp.finish_reason])
        return resp
```

Always `record_exception` + set ERROR status on failure so error-rate dashboards and the debugging view can find the failing span.

## Exporter setup

Wire the SDK once at startup and point OTLP at your backend:

```python
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry import trace

provider = TracerProvider()
provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter(
    endpoint="https://<backend>/v1/traces",     # Langfuse OTLP, Phoenix, Tempo, ...
    headers={"Authorization": "Basic <b64 keys>"},
)))
trace.set_tracer_provider(provider)
```

```bash
# or configure entirely via env (12-factor)
export OTEL_EXPORTER_OTLP_ENDPOINT=https://<backend>
export OTEL_EXPORTER_OTLP_HEADERS="authorization=Basic <b64>"
export OTEL_SERVICE_NAME=my-llm-app
```

**Flush before exit** in short-lived processes: `provider.force_flush()` / `provider.shutdown()`, else the last spans (usually the interesting failing one) never ship. `BatchSpanProcessor` is right for prod (async batching); `SimpleSpanProcessor` only for local debugging.
