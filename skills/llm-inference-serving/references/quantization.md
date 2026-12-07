# Quantization for Serving — GPTQ / AWQ / GGUF / FP8

Quantization lowers weight (and optionally KV-cache) precision to fit a model on smaller/cheaper GPUs and raise throughput, trading a little accuracy. This reference is about choosing a format for *serving* an already-trained model — not quantization-aware training. Facts cross-checked against vLLM quantization docs (`--quantization`, `--kv-cache-dtype fp8`, llm-compressor) and Ollama/llama.cpp k-quant conventions.

## Table of contents

1. The one-screen decision
2. Accuracy vs memory trade-off
3. Format notes (GGUF / AWQ / GPTQ / FP8 / bitsandbytes)
4. Why local Ollama → GGUF Q4_K_M / Q5_K_M
5. Load & convert commands by engine
6. KV-cache quantization
7. Validating a quantized model before trusting it

---

## 1. The one-screen decision

| Serving target | Use | Typical choice |
|----------------|-----|----------------|
| Local / Ollama / llama.cpp | **GGUF** | `Q4_K_M` default, `Q5_K_M` if quality-sensitive, `Q8_0` near-lossless |
| GPU serving (vLLM/TGI/SGLang) | **AWQ** or **FP8** | AWQ 4-bit for broad GPUs; FP8 on Hopper/Ada |
| GPU serving, AWQ unavailable | **GPTQ** | 4-bit, very broad checkpoint availability |
| Hopper/Ada, want near-lossless + speed | **FP8** | 8-bit float, hardware-accelerated |

**Prefer a pre-quantized checkpoint** from the Hub (someone already ran and validated it) over quantizing yourself. Quantize your own only for a private/fine-tuned model with no published quant — the process needs a calibration dataset and time.

## 2. Accuracy vs memory trade-off

Precision is the dial. Going down the list saves memory and usually adds speed, at rising accuracy risk:

| Precision | Weight bytes/param | ~7B weights | Quality |
|-----------|-------------------|-------------|---------|
| FP16/BF16 | 2.0 | ~14 GB | reference |
| FP8 | 1.0 | ~7 GB | near-lossless on supported HW |
| 8-bit (Q8_0 / int8) | 1.0 | ~7 GB | negligible loss |
| 4-bit (AWQ/GPTQ/Q4_K_M) | ~0.5 | ~3.5–4 GB | small, usually acceptable loss |
| 3-bit and below | <0.5 | smaller | noticeable degradation — avoid unless desperate |

Guidance: **4-bit is the sweet spot** for most serving — big memory win, modest quality cost. Don't drop below 4-bit to save a little VRAM; the quality cliff isn't worth it — size up the GPU or shorten context instead. For accuracy-critical work (code, math, tool-calling), prefer 8-bit/FP8 or validate the 4-bit model on your own eval set first (§7).

Why lower precision is also often *faster*, not just smaller: inference at batch-of-one is memory-bandwidth-bound — the GPU spends most of its time reading weights from VRAM. Halving the bytes per weight halves that traffic, so 4-bit can beat fp16 on tokens/sec even though it "does the same math." At high batch sizes the workload turns compute-bound and the speedup shrinks.

## 3. Format notes

- **GGUF k-quants** — `Q4_K_M` (medium) is the community default: 4-bit with per-block scaling that preserves quality better than flat int4. `Q5_K_M` recovers most of the remaining gap; `Q8_0` is effectively lossless. Read the tag as `Q<bits>_K_<variant>`: bits = weight precision, `K` = k-quant (block-wise scales), variant `S`/`M`/`L` = small/medium/large (larger keeps more scaling metadata → more accurate, slightly bigger). The llama.cpp/Ollama ecosystem only.
- **AWQ** (Activation-aware Weight Quantization) — protects the salient weights that matter most for activations, so 4-bit AWQ typically retains accuracy better than plain GPTQ at the same bit-width. Strong first choice for vLLM GPU serving; well-supported and fast.
- **GPTQ** — post-training quant (second-order error minimization) with the widest checkpoint availability. Perfectly fine; AWQ usually edges it on quality at 4-bit. Some GPTQ checkpoints are 3-bit or 8-bit — check the config before assuming 4-bit.
- **FP8** — a floating-point 8-bit format accelerated on NVIDIA Hopper (H100) and Ada (L4/L40S) and newer. Near-lossless with genuine throughput and VRAM gains where the hardware supports it; **no speedup on older cards** (Ampere/A100 lacks native FP8). Produced with dataset calibration via `llm-compressor` for highest quality.
- **bitsandbytes (nf4/int8)** — great for *training*/QLoRA and quick loads, but generally slower for high-throughput serving than AWQ/GPTQ/FP8. Prefer the serving-oriented formats above at inference time.

## 4. Why local Ollama → GGUF Q4_K_M / Q5_K_M

For a local, single-user setup (this user's native-Ollama-on-GPU with gemma-class models), GGUF k-quants are the right default for concrete reasons:

- **It's the only format Ollama/llama.cpp serve.** AWQ/GPTQ/FP8 are GPU-serving (vLLM) formats; the local stack speaks GGUF.
- **CPU+GPU offload.** GGUF is built for splitting layers across GPU and CPU (`num_gpu`/`-ngl`), so a model that slightly overflows VRAM still runs — impossible with rigid GPU-only quant formats.
- **`Q4_K_M` hits the batch-of-one sweet spot.** At a single request the bottleneck is memory bandwidth (§2), so 4-bit is both the memory win *and* the speed win, with only minor quality loss. `Q5_K_M` when the extra quality matters and VRAM allows; `Q8_0` if near-lossless is required and the model fits.
- **Pre-quantized tags exist** for popular models (`gemma2:9b-instruct-q4_K_M`), so no self-calibration needed.

## 5. Load & convert commands by engine

```bash
# vLLM (GPU) — usually auto-detected from checkpoint config; pass --quantization if not
vllm serve TheBloke/Llama-2-7B-AWQ --quantization awq
vllm serve <gptq-checkpoint>        --quantization gptq
vllm serve <fp8-checkpoint>         --quantization fp8

# Ollama (local) — pull a pre-quantized tag, or quantize an existing model via API
ollama pull gemma2:9b-instruct-q4_K_M
curl http://localhost:11434/api/create -d \
  '{"model":"my-model-q4","from":"my-model-fp16","quantize":"q4_K_M"}'

# llama.cpp — convert HF → GGUF, then quantize
python convert_hf_to_gguf.py ./my-model --outfile my-model-f16.gguf
llama-quantize my-model-f16.gguf my-model-Q4_K_M.gguf Q4_K_M

# Self-quantize to FP8 (weights + optional KV) with calibration, for vLLM
pip install llmcompressor
# one-shot calibrate on ~512 samples of a representative dataset → export FP8 checkpoint
```

## 6. KV-cache quantization

Weight quantization shrinks the weights; at long context and high concurrency the **KV cache** can dominate VRAM regardless. Quantize it too when *context length* is the constraint rather than weights:

```bash
# vLLM — FP8 KV cache (CUDA 11.8+ / ROCm). Scales auto-estimated at warmup, or calibrated.
vllm serve <model> --kv-cache-dtype fp8
#   Python API equivalent: LLM(model=..., kv_cache_dtype="fp8", calculate_kv_scales=True)

# Ollama / llama.cpp — quantize KV cache to 8-bit (or 4-bit for max savings)
OLLAMA_KV_CACHE_TYPE=q8_0 ollama serve
```
FP8 KV cache roughly halves KV VRAM, letting you fit longer context or more concurrent requests on the same card at small quality cost. For highest quality, calibrate with llm-compressor (per-tensor or per-attention-head strategy) rather than relying on warmup estimation. Sizing math for weights *and* KV: `sizing-cost.md`.

## 7. Validating a quantized model before trusting it

Quantization quality varies by model and by checkpoint author — don't assume "AWQ = fine." Before serving a quantized model for anything accuracy-sensitive:

- Run your own task eval set (or a public benchmark relevant to the use case) on both the fp16 and quantized versions and compare. A few points of drop on general chat is normal; a large drop on code/math/tool-calling means step up a precision tier.
- Watch for quant-specific failure modes: degraded long-context recall, worse structured-output/JSON adherence, and non-English quality loss — these often regress before headline benchmark scores do.
- If a 4-bit checkpoint underperforms, try a different quantizer (AWQ vs GPTQ) or a larger GGUF variant (`Q4_K_M` → `Q5_K_M`) before abandoning quantization entirely.
