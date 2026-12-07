# Ollama & llama.cpp — Local / GGUF Serving Reference

For single-user, dev, Mac, or consumer-GPU serving. This is the directly-applicable reference for a native-Ollama-on-GPU setup running gemma-class models. Commands verified against Ollama docs (`/api/*`, Modelfile, OpenAI compat at `:11434/v1`).

## Ollama essentials

```bash
ollama pull gemma2:9b          # download (GGUF, quantized by default)
ollama run gemma2:9b           # interactive chat
ollama list                    # installed models
ollama ps                      # running models + VRAM used + context length
ollama stop gemma2:9b          # unload from memory now
```

`ollama ps` is your live diagnostic — it reports `size_vram` and `context_length` per loaded model, so you can see whether the model actually landed on the GPU and how much KV cache the context is costing.

### OpenAI-compatible endpoint

Ollama serves the OpenAI API with no extra setup:
```
http://localhost:11434/v1/chat/completions
```
```python
from openai import OpenAI
client = OpenAI(base_url="http://localhost:11434/v1", api_key="ollama")  # key is ignored
client.chat.completions.create(model="gemma2:9b",
    messages=[{"role":"user","content":"hello"}])
```
Native Ollama API (`/api/generate`, `/api/chat`) exposes more control (raw mode, per-request options) if you don't need OpenAI compatibility.

## Tuning knobs that matter

Set these as Modelfile `PARAMETER`s or per-request `options`. They decide whether the model is fast and whether it fits.

- **`num_gpu`** — number of model layers offloaded to GPU. This is the key GPU lever. Set high (e.g. `99`) to push all layers onto the card; lower it to split layers CPU/GPU when VRAM is tight. If `ollama ps` shows low `size_vram`, layers spilled to CPU — raise `num_gpu` or use a smaller quant.
- **`num_ctx`** — context window. Directly sizes the KV cache: doubling `num_ctx` roughly doubles KV VRAM. Don't set 32k "just in case" on a small GPU — it's the quiet OOM/spill cause. Match it to real prompt length.
- **`keep_alive`** — how long the model stays resident after a request (default `5m`). Set `-1` to pin it in VRAM (no cold-reload latency for a frequently-hit local model); set `0` to unload immediately and free the GPU for other work.
- **`num_batch`** — prompt batch size; larger speeds prompt ingestion at some VRAM cost.
- **`num_thread`** — CPU threads for the CPU-resident layers.

Per-request example (OpenAI extra body or native `/api/generate`):
```bash
curl http://localhost:11434/api/generate -d '{
  "model": "gemma2:9b",
  "prompt": "explain KV cache",
  "options": {"num_gpu": 99, "num_ctx": 4096},
  "keep_alive": "-1"
}'
```

### KV-cache quantization (fit longer context)

Ollama can quantize the KV cache to 8-bit or 4-bit, roughly halving/quartering KV VRAM so you fit longer `num_ctx` on the same card (small quality cost):
```bash
OLLAMA_KV_CACHE_TYPE=q8_0 ollama serve     # or q4_0 for max savings
```
Reach for this when long context is the constraint rather than model weights.

## Modelfile — customize and import

Create a tuned or system-prompted variant:
```dockerfile
FROM gemma2:9b
PARAMETER num_ctx 8192
PARAMETER num_gpu 99
PARAMETER temperature 0.7
SYSTEM "You are a terse expert assistant."
```
```bash
ollama create gemma2-tuned -f Modelfile
```

Import an arbitrary GGUF (e.g. a merged fine-tune you converted):
```dockerfile
FROM /path/to/model.gguf
```
Quantize an existing model down via the API:
```bash
curl http://localhost:11434/api/create -d \
  '{"model":"gemma2:9b-q4","from":"gemma2:9b-fp16","quantize":"q4_K_M"}'
```

## llama.cpp directly

Use llama.cpp when you want finer control than Ollama exposes (exact offload, custom quant, embedded use). It's the engine under Ollama.

```bash
# OpenAI-compatible server
llama-server -m model.gguf -ngl 99 -c 8192 --host 0.0.0.0 --port 8080
#   -ngl = GPU layers (== Ollama num_gpu)   -c = context (== num_ctx)

# quantize a GGUF to a smaller k-quant
llama-quantize model-f16.gguf model-Q4_K_M.gguf Q4_K_M
```

## When to graduate to vLLM

Ollama/llama.cpp are single-request-optimized. Move to vLLM (`references/vllm.md`) when:
- You need to serve **many concurrent users** — Ollama serializes/loosely-batches; vLLM's continuous batching is built for concurrency.
- You want **maximum tokens/sec** on datacenter GPUs.
- You need **prefix caching, multi-adapter LoRA, or tensor parallelism** across GPUs.

Stay on Ollama for local dev, single-user tools, Macs, and "run gemma on my box" — vLLM's throughput machinery is wasted (and heavier to operate) at batch-of-one.
