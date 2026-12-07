---
name: llm-inference-serving
description: Choose and operate an LLM inference/serving stack — vLLM, TGI, SGLang for GPU throughput serving, and Ollama / llama.cpp for local GGUF. Covers engine selection, throughput vs latency tuning (continuous batching, KV cache, prefix caching, tensor/pipeline parallelism), quantization (GPTQ/AWQ/GGUF/FP8), OpenAI-compatible endpoints, GPU/VRAM sizing and cost, and load-test benchmarking. Use whenever the user wants to serve, deploy, host, or self-host an LLM; asks which inference engine to pick; is running Ollama or llama.cpp locally; hits OOM / low tokens-per-second / GPU-underutilization; needs an OpenAI-compatible API in front of an open model; or is sizing GPUs and cost for inference. Reach for this on any mention of inference serving, vLLM, Ollama, llama.cpp, quantization, throughput, latency, KV cache, or GPU VRAM sizing — even when they just paste a `docker run` for a model server and ask "is this right." Not for producing or training adapters/models — see llm-fine-tuning.
---

# LLM Inference & Serving

Pick the right engine, then make it fast and affordable. Serving is a throughput-vs-latency-vs-cost optimization: the engine, quantization, and GPU choice are coupled, so decide them together rather than in isolation.

Work in this order — engine selection first (it constrains everything downstream), then a working OpenAI-compatible endpoint, then tuning and sizing. Deep, engine-specific commands live in `references/`; this page is the decision layer and the pointers.

## Step 1 — Select the engine

The first fork is **where it runs and who calls it**:

| Situation | Engine | Why |
|-----------|--------|-----|
| Production GPU serving, many concurrent users, max tokens/sec | **vLLM** | PagedAttention + continuous batching → highest throughput; OpenAI-compatible server built in |
| Same, with complex/structured prompts, agent trees, heavy shared prefixes | **SGLang** | RadixAttention prefix cache excels at shared-prefix / multi-turn / structured-gen workloads |
| HuggingFace-native prod serving, tight TGI/HF ecosystem | **TGI** (text-generation-inference) | Solid batching, first-class HF integration; often slightly behind vLLM on raw throughput |
| Local dev, single user, Mac/consumer GPU, "just run gemma locally" | **Ollama** | One-line pull+run, GGUF, auto GPU offload, OpenAI-compatible at `:11434/v1` |
| Embedded / max control over GGUF, CPU+GPU split, exotic hardware | **llama.cpp** | The engine under Ollama; use directly for fine-grained offload and quant control |

Decision heuristics:
- **Batch of one (local, interactive)?** Ollama or llama.cpp. Don't pay vLLM's complexity for a single user.
- **Serving a crowd?** vLLM by default; SGLang if the workload is prefix-heavy (RAG with a big shared system prompt, agent fan-out, structured decoding).
- **VRAM won't fit the model?** That's a quantization or sizing problem, not an engine one — see Steps 4–5 before switching engines.

This user runs **native Ollama (GPU) with gemma-class models** locally — for that context, `references/ollama-llamacpp.md` has the directly-applicable tuning (num_gpu, num_ctx, keep_alive, KV-cache quant, and when to graduate to vLLM).

## Step 2 — Stand up an OpenAI-compatible endpoint

Every engine here can expose the OpenAI Chat Completions API, so client code (`openai` SDK, LangChain, etc.) stays engine-agnostic. Get this working before tuning.

**vLLM:**
```bash
vllm serve meta-llama/Llama-3.1-8B-Instruct --host 0.0.0.0 --port 8000
# → http://localhost:8000/v1/chat/completions
```

**Ollama** (server auto-runs; OpenAI shim is built in):
```bash
ollama pull gemma2:9b
ollama run gemma2:9b            # interactive
# OpenAI-compatible: http://localhost:11434/v1/chat/completions  (api_key can be any string)
```

**llama.cpp:**
```bash
llama-server -m model.gguf -ngl 99 --host 0.0.0.0 --port 8080
```

Sanity-check any of them with the same client:
```bash
curl http://localhost:8000/v1/chat/completions -H "Content-Type: application/json" \
  -d '{"model":"...","messages":[{"role":"user","content":"ping"}]}'
```
Full flag sets: `references/vllm.md`, `references/ollama-llamacpp.md`.

## Step 3 — Understand the performance levers

You can't tune what you can't name. The core concepts, and why each matters:

- **Throughput vs latency** — different, often opposed goals. Throughput = total tokens/sec across all requests (batch jobs, many users); latency = time-to-first-token + inter-token delay for one request (chat UX). Bigger batches raise throughput but can hurt per-request latency. Decide which you're optimizing before touching knobs.
- **Continuous batching** — vLLM/TGI/SGLang insert and evict requests from the running batch every step instead of waiting for a fixed batch to finish. This is the single biggest throughput win over naive serving and is why these engines beat a plain `transformers` loop. It's on by default; don't fight it with a fixed batch size.
- **KV cache** — attention keys/values for every token generated so far, held in GPU memory. It grows with `batch × context_length` and usually dominates VRAM after weights. Run out of KV cache and the engine queues or preempts requests. Sizing it is most of Step 5.
- **PagedAttention (vLLM)** — pages the KV cache like virtual memory so fragmentation doesn't waste VRAM; lets you pack more concurrent requests into the same card.
- **Prefix caching** — reuse the KV cache of a shared prompt prefix (system prompt, few-shot block, RAG context) across requests instead of recomputing it. Huge for RAG/agents. vLLM: `--enable-prefix-caching`; SGLang does it by default via RadixAttention.
- **Parallelism** — **tensor parallel (TP)** shards each layer across GPUs to fit a model too big for one card and cut latency (`--tensor-parallel-size N`, needs fast interconnect/NVLink). **Pipeline parallel (PP)** splits layers across GPUs/nodes; scales across weaker interconnects but adds bubble latency. Reach for TP within a node, PP across nodes.

## Step 4 — Quantize to fit and go faster

Quantization shrinks weights (and optionally KV cache) to lower precision — the main lever for fitting a model on smaller/cheaper GPUs and raising throughput, at some accuracy cost. Pick by *where you serve*:

- **GGUF** (k-quants like `Q4_K_M`, `Q5_K_M`, `Q8_0`) — the llama.cpp/Ollama format. CPU+GPU offload friendly. `Q4_K_M` is the sane local default: ~4-bit, minor quality loss, big memory win.
- **AWQ** — activation-aware 4-bit, strong accuracy retention, well-supported in vLLM for GPU serving.
- **GPTQ** — 4-bit (or 3/8-bit) post-training quant, broad support; AWQ often edges it on quality at 4-bit.
- **FP8** — 8-bit float on modern GPUs (Hopper/Ada); near-lossless with real throughput/VRAM gains where hardware supports it.

Rule of thumb: **local/Ollama → GGUF Q4_K_M or Q5_K_M; GPU serving → AWQ or FP8; use an existing pre-quantized checkpoint** rather than quantizing yourself unless you must. Accuracy/memory trade-off table and per-engine load commands: `references/quantization.md`.

## Step 5 — Size the GPU and control cost

Rough VRAM budget:
```
VRAM ≈ (weights) + (KV cache) + (activations/overhead ~1–2 GB)
weights_GB   ≈ params_B × bytes_per_param     # fp16=2, 8-bit=1, 4-bit≈0.5
kv_cache_GB  ≈ 2 × layers × hidden × 2(bytes,fp16) × ctx_len × batch / 1e9
```
A 7–8B model needs ~16 GB in fp16, ~8 GB in 8-bit, ~5 GB in 4-bit — *before* KV cache, which at long context and high concurrency can rival the weights. Full worked examples, a per-GPU fit table, and cloud-vs-local cost math: `references/sizing-cost.md`.

Cost levers, in rough order of impact: quantize → pack more concurrency (raise `--gpu-memory-utilization`, default 0.9 in vLLM) → enable prefix caching for shared-prefix traffic → right-size the GPU rather than defaulting to an A100/H100.

## Step 6 — Benchmark before and after

Never trust a config change by feel — measure. vLLM ships `vllm bench throughput` and `vllm bench serve`; for any OpenAI-compatible endpoint, a load tester (e.g. concurrent client sweeps) gives you the numbers that matter: **tokens/sec at target concurrency, TTFT (time-to-first-token), and p95 latency**. Vary concurrency to find the knee where latency spikes — that's your capacity. Bench commands and how to read the output: `references/vllm.md` (Benchmarking section).

## Connecting to fine-tuning outputs

If the model to serve is a fine-tune, you have a LoRA adapter, not a full model. Two paths: **merge** the adapter into the base weights and serve the merged model like any other, or serve the base model and load adapters dynamically (vLLM `--enable-lora` + `--lora-modules`, which lets one server host many adapters). For producing those adapters (LoRA/QLoRA, dataset prep, VRAM for *training*), that's a different job — see the **llm-fine-tuning** skill. This skill picks up once you have weights or an adapter to serve.

## References

- `references/vllm.md` — vLLM (and TGI/SGLang notes): full serve flags, TP/PP, prefix caching, LoRA serving, benchmarking commands. Read when standing up or tuning GPU serving.
- `references/ollama-llamacpp.md` — Ollama + llama.cpp local serving: Modelfile, num_gpu/num_ctx/keep_alive, KV-cache quant, GGUF import, and when to graduate to vLLM. Read for local/dev serving (this user's setup).
- `references/quantization.md` — GPTQ/AWQ/GGUF/FP8 compared: accuracy-vs-memory, which format per engine, load commands. Read when a model won't fit or you're trading quality for speed.
- `references/sizing-cost.md` — VRAM sizing formulas, per-GPU fit table, worked examples, cloud-vs-local cost. Read when choosing hardware or cutting spend.
