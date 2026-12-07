# vLLM (+ TGI, SGLang) — GPU Serving Reference

For high-throughput GPU serving. vLLM is the default; TGI and SGLang notes at the end for when they fit better. Commands verified against vLLM stable docs (`vllm serve`, `vllm bench`).

## Table of contents

1. Serve command & core flags
2. Parallelism (TP/PP)
3. Prefix caching & KV cache control
4. Quantized model serving
5. LoRA adapter serving
6. Benchmarking
7. Common failures
8. TGI and SGLang — when and how

---

## 1. Serve command & core flags

```bash
vllm serve meta-llama/Llama-3.1-8B-Instruct \
  --host 0.0.0.0 --port 8000 \
  --max-model-len 8192 \
  --gpu-memory-utilization 0.9 \
  --dtype auto
```
Exposes `http://localhost:8000/v1/chat/completions` (OpenAI-compatible) plus `/v1/completions`, `/v1/models`.

Flags that matter most:
- `--max-model-len` — context length (prompt + output). Accepts `8192`, `8k`, `auto` (fit to GPU), `-1`. **Lower it to reclaim KV-cache VRAM** — the fastest OOM fix. Don't set it larger than the workload needs.
- `--gpu-memory-utilization` — fraction of VRAM vLLM may claim (default **0.9**). Raise toward 0.95 to pack more concurrent requests; leave headroom or you'll OOM on spikes.
- `--kv-cache-memory-bytes` — pin KV cache size per GPU explicitly, overriding the utilization heuristic. Use when co-locating other processes.
- `--dtype` — `auto`/`bfloat16`/`float16`. `auto` is right almost always.
- `--enforce-eager` — disable CUDA graph capture; lower memory, slower. A debugging/last-resort OOM lever, not for production.
- `--trust-remote-code` — required for models shipping custom modeling code.
- `--api-key` — require a bearer token on the endpoint.

## 2. Parallelism (TP/PP)

**Tensor parallel** — shard each layer across N GPUs in one node. Fits big models and cuts latency; wants NVLink/fast interconnect.
```bash
vllm serve meta-llama/Llama-3.1-70B-Instruct --tensor-parallel-size 4
```
`N` must divide the model's attention-head count. Use within a single node.

**Pipeline parallel** — split layers across GPUs/nodes. Scales over slower interconnects but adds bubble latency. Combine with TP for multi-node:
```bash
vllm serve <big-model> --tensor-parallel-size 8 --pipeline-parallel-size 2
```
Rule: **TP inside a node, PP across nodes.** Don't reach for PP if one node's GPUs can hold the model under TP.

## 3. Prefix caching & KV cache control

Shared-prefix workloads (RAG with a fixed system prompt, few-shot blocks, agent trees) recompute the same prefix over and over. Cache it:
```bash
vllm serve <model> --enable-prefix-caching
```
The KV of a matched prefix is reused across requests — large TTFT and throughput wins when prefixes are big and repeated. Little benefit if every prompt is unique.

KV cache is the memory that limits concurrency. If requests queue or get preempted under load, you're KV-starved: lower `--max-model-len`, quantize weights to free room for KV, or add/upsize GPUs.

## 4. Quantized model serving

Serve a pre-quantized checkpoint (preferred over quantizing yourself):
```bash
# AWQ
vllm serve TheBloke/Llama-2-7B-AWQ --quantization awq
# GPTQ
vllm serve <gptq-checkpoint> --quantization gptq
# FP8 (Hopper/Ada)
vllm serve <model> --quantization fp8
```
vLLM often auto-detects quantization from the checkpoint config; pass `--quantization` when it doesn't. See `quantization.md` for choosing a format.

## 5. LoRA adapter serving

Serve fine-tuned adapters without merging — one base model, many adapters hot-swapped per request:
```bash
vllm serve meta-llama/Llama-3.1-8B-Instruct \
  --enable-lora \
  --lora-modules sql-bot=/adapters/sql customer=/adapters/cust
```
Clients select an adapter by passing its name as the `model` field. Merge instead (offline) when you serve a single adapter at high volume and want zero per-request adapter overhead. Producing adapters → **llm-fine-tuning** skill.

## 6. Benchmarking

Measure every config change. vLLM ships benchmarks:
```bash
# Offline throughput — max tokens/sec on a fixed dataset
vllm bench throughput --model <model> --input-len 512 --output-len 128 --num-prompts 1000

# Online serving — drive a running server, get TTFT + latency under concurrency
vllm bench serve --model <model> --host localhost --port 8000 \
  --num-prompts 500 --request-rate 20
```
Read three numbers: **tokens/sec** (throughput), **TTFT** (time-to-first-token, chat responsiveness), **p95 end-to-end latency**. Sweep concurrency/request-rate upward until latency hits the knee — that request rate is your capacity per GPU. Prometheus metrics are on by default on the serve endpoint for live monitoring.

## 7. Common failures

- **CUDA OOM at startup** → `--max-model-len` too high or `--gpu-memory-utilization` too high for co-located processes. Lower max-model-len first; it's the cheapest fix.
- **OOM only under load** → KV cache exhausted by concurrency. Same fixes plus quantization; consider a bigger card.
- **Requests queueing, low GPU util** → not enough KV headroom to batch; free VRAM (shorter context, quantized weights) so continuous batching can pack more.
- **`head count not divisible`** → `--tensor-parallel-size` doesn't divide attention heads; pick a compatible N.
- **Model won't load, custom arch** → add `--trust-remote-code`.

## 8. TGI and SGLang — when and how

**TGI** (HuggingFace text-generation-inference) — reach for it inside a heavy HF/Docker ecosystem. Containerized serve:
```bash
docker run --gpus all -p 8080:80 ghcr.io/huggingface/text-generation-inference \
  --model-id meta-llama/Llama-3.1-8B-Instruct
```
Continuous batching and quantization supported; raw throughput usually trails vLLM slightly but integration is smooth.

**SGLang** — pick it for prefix-heavy / structured / agentic workloads; RadixAttention makes prefix reuse a first-class default.
```bash
python -m sglang.launch_server --model-path meta-llama/Llama-3.1-8B-Instruct --port 30000
```
Also OpenAI-compatible. When shared prefixes dominate (big fixed system prompt across all traffic, tree-structured agent calls), SGLang can beat vLLM; for generic chat/completions traffic, vLLM is the safe default.
