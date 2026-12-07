# GPU / VRAM Sizing, Benchmarking & Cost

Estimate whether a model fits, on what card, how fast it serves, and what it costs. Sizing math is rough by design — get in the ballpark here, then confirm with a real benchmark (§4). Benchmark metric names verified against vLLM `bench serve` output.

## Table of contents

1. The VRAM budget (formulas)
2. Weights-only quick reference
3. Fits-on-this-card table
4. Throughput benchmarking (load test)
5. Worked examples
6. Cost: local vs cloud
7. Cost levers, highest impact first

---

## 1. The VRAM budget

```
total_VRAM ≈ weights + KV_cache + activations/overhead(~1–2 GB)
```

**Weights:**
```
weights_GB ≈ params_B × bytes_per_param
  bytes_per_param: fp16/bf16 = 2 | 8-bit/FP8 = 1 | 4-bit ≈ 0.5
```

**KV cache** (the term people forget — it scales with context *and* concurrency):
```
KV_GB ≈ 2 × n_layers × hidden_size × 2 bytes × ctx_len × batch / 1e9
        ↑ K and V                  ↑ fp16 (halve this with --kv-cache-dtype fp8)
```
KV grows linearly with both `ctx_len` and concurrent `batch`. At 8k context and dozens of concurrent requests it can equal or exceed the weights — this is why "the 7B fits in 8 GB" is wrong under real load. FP8 KV cache (`quantization.md` §6) roughly halves this term.

## 2. Weights-only quick reference

| Model | fp16 | 8-bit | 4-bit |
|-------|------|-------|-------|
| 7–8B | ~16 GB | ~8 GB | ~5 GB |
| 13B | ~26 GB | ~13 GB | ~8 GB |
| 34B | ~68 GB | ~34 GB | ~19 GB |
| 70B | ~140 GB | ~70 GB | ~40 GB |

Add KV cache and ~1–2 GB overhead on top. Leave headroom — a card that's exactly full will OOM on the first concurrency spike.

## 3. Fits-on-this-card table (weights + modest KV)

| GPU | VRAM | FP8? | Comfortable serving |
|-----|------|------|---------------------|
| RTX 4090 / 3090 | 24 GB | 4090 yes / 3090 no | 7–13B fp16; 34B 4-bit (tight) |
| L4 | 24 GB | yes (Ada) | 7–13B, FP8 friendly |
| L40S | 48 GB | yes (Ada) | 34B 8-bit; 70B 4-bit |
| A100 40GB | 40 GB | no (Ampere) | 13B fp16; 34B 8-bit; 70B 4-bit (tight) |
| A100/H100 80GB | 80 GB | H100 yes | 34B fp16; 70B 8-bit; 70B fp16 needs 2× (TP=2) |
| 2× or 4× 80GB | 160/320 GB | — | 70B fp16 (TP), or multiple models |

For a model bigger than one card, shard with **tensor parallel** (`vllm.md` §2) rather than assuming it won't run. Note the FP8 column: Ampere (A100/3090) has no native FP8, so plan AWQ/GPTQ there instead.

## 4. Throughput benchmarking (load test)

Never trust a config change by feel — measure. vLLM ships two benchmarks; `bench serve` drives a running OpenAI-compatible endpoint under realistic concurrency:

```bash
# Offline throughput ceiling on a fixed dataset
vllm bench throughput --model <model> --input-len 512 --output-len 128 --num-prompts 1000

# Online serving — hit the live server, sweep request rate
vllm bench serve --model <model> --host localhost --port 8000 \
  --num-prompts 500 --request-rate 20
```

What `bench serve` reports and what each number means:

| Metric | Meaning | Optimize for |
|--------|---------|--------------|
| `output_throughput` / `total_token_throughput` | tokens/sec generated (and incl. input) across all requests | batch/offline jobs, cost per token |
| `max_concurrent_requests` | peak simultaneous in-flight requests sustained | capacity planning |
| **TTFT** (time-to-first-token) | latency until the first token streams back | chat responsiveness |
| **TPOT / ITL** (time-per-output-token / inter-token latency) | delay between streamed tokens | perceived streaming smoothness |
| **E2EL** (end-to-end latency, p50/p95/p99) | full request time; watch the tail | SLO compliance |

Method: **sweep `--request-rate` upward** and plot throughput and p95 latency against it. Throughput rises, then plateaus while latency climbs — the request rate at that knee is your capacity per GPU. Push past it and you buy queueing, not throughput. vLLM also supports a *goodput* SLO (e.g. only count requests meeting a TTFT/TPOT/E2EL target), which tells you sustainable capacity under a latency guarantee rather than raw peak. Prometheus metrics are on by default on the serve endpoint for continuous monitoring.

## 5. Worked examples

**Llama-3.1-8B, chat, single card:**
- 4-bit weights ≈ 5 GB. KV at 8k ctx, ~16 concurrent ≈ a few GB. Fits a 24 GB 4090 with room to raise concurrency. Benchmark to find the request-rate knee; it'll serve a small team comfortably.

**Llama-3.1-70B, production serving:**
- fp16 weights ≈ 140 GB → needs 2× 80 GB (TP=2) plus KV headroom. Or serve **4-bit AWQ** (~40 GB) on a single 80 GB card, trading a little accuracy for one-GPU simplicity and roughly half the hardware cost. This trade — one quantized GPU vs two fp16 GPUs — is the central sizing decision at 70B; decide it with a benchmark on your real prompts, not a guess.

**gemma2:9b local (this user's setup):**
- `Q4_K_M` GGUF ≈ ~6 GB weights (matches `ollama ps` `size_vram`). Keep `num_ctx` modest to bound KV; a consumer GPU handles it comfortably at batch-of-one. Quantize the KV cache (`OLLAMA_KV_CACHE_TYPE=q8_0`) only if you push long context.

## 6. Cost: local vs cloud

**Local GPU** — you own the card; marginal cost is electricity. Best for steady, high-utilization or privacy-bound workloads, and for dev. Break-even vs cloud arrives fast if the GPU is busy most hours.

**Cloud (rented GPU / serverless)** — pay per GPU-hour or per-token. Best for spiky, low-utilization, or burst workloads where a bought GPU would sit idle. Serverless/per-token endpoints remove idle cost entirely but cost more per token at scale.

Rule of thumb: **high, steady utilization → own the GPU; spiky or occasional → rent or go per-token.** Compute break-even as `(GPU purchase / expected busy-hours) vs cloud $/hr`. A rented 80 GB card runs a few dollars/hour; if you'd keep it busy 20+ hours/day for months, buying usually wins — but factor power, cooling, and that the card ages out.

Per-token math for a hosted API: `cost = (input_tokens × in_price + output_tokens × out_price)`. Self-hosting only beats it once your sustained token volume amortizes the GPU — benchmark your `output_throughput` (§4) to get tokens/sec, multiply by busy-hours, and compare.

## 7. Cost levers, highest impact first

1. **Quantize** — 4-bit vs fp16 can cut the GPU tier in half (70B on one 80 GB card instead of two). Biggest single lever.
2. **Pack concurrency** — raise `--gpu-memory-utilization` (vLLM default 0.9) so continuous batching serves more requests per GPU. Free tokens/sec from hardware you already pay for; verify the latency cost with a benchmark.
3. **Prefix caching** — for shared-prefix traffic (RAG, agents), reusing the prompt prefix cuts recomputation and raises effective throughput (`vllm.md` §3).
4. **Right-size the GPU** — don't default to an H100 for an 8B model an L4 or 4090 serves fine. Match card to model+load, informed by a benchmark, not habit.
5. **Shorten context / quantize KV** — cap `max-model-len`/`num_ctx` at real need and use FP8 KV cache; KV dominates VRAM under concurrency, so this directly raises how many requests a card holds.

Always confirm the win with a before/after benchmark — sizing math gets you in the ballpark, measurement gets you the number.
