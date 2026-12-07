# Quantization Methods — GPTQ / AWQ / GGUF / bitsandbytes

How each method actually lowers precision, when to use which, and how the quantized checkpoint is *produced and saved*. This is the concept-and-authoring view. **Serving-time selection** (vLLM `--quantization`, `--kv-cache-dtype`, engine load commands, quant-per-engine) is **llm-inference-serving** (`references/quantization.md`) — don't duplicate it here. Facts cross-checked against HuggingFace `transformers` quantization docs (`BitsAndBytesConfig`, `GPTQConfig`) and bitsandbytes/AutoAWQ/GGUF conventions.

## Table of contents

1. The one decision — by what you're doing
2. How each method works
3. Accuracy vs memory table
4. The QLoRA path (bitsandbytes nf4)
5. Producing a GPTQ / AWQ checkpoint
6. Saving, loading, sharing
7. Validate before you trust
8. What NOT to do here (handoffs)

---

## 1. The one decision — by what you're doing

The fork is **why** you quantize, which maps to *when* quantization happens:

| Goal | Method | Quantized… | Reuse |
|------|--------|-----------|-------|
| Fine-tune a big model on one GPU (QLoRA) | **bitsandbytes nf4** | at load time, on the fly | not saved as a quant checkpoint (adapters are saved) |
| Just fit a model, minimal effort, quality-first | **bitsandbytes int8** | at load time | not a reusable format |
| Ship a 4-bit checkpoint for GPU serving | **GPTQ** / **AWQ** | ahead of time, calibrated | reusable checkpoint on the Hub |
| Run locally / CPU offload (Ollama, llama.cpp) | **GGUF** (`Q4_K_M`) | ahead of time (conversion) | reusable `.gguf` file |

The concept that explains it: **bitsandbytes quantizes weights as the model loads** (zero prep, ideal for training) — but it's slower at high-throughput inference and isn't a portable pre-quantized artifact. **GPTQ/AWQ/GGUF are ahead-of-time formats**: you run a one-time (often calibrated) pass, save the result, and everyone reuses it. That's why serving people ship AWQ/GPTQ/GGUF and training people load with bitsandbytes.

**Prefer an existing pre-quantized checkpoint** from the Hub over quantizing yourself — someone already ran and validated it. Quantize your own only for a private/fine-tuned model with no published quant.

## 2. How each method works

- **bitsandbytes nf4 (4-bit NormalFloat)** — a 4-bit datatype whose 16 levels are placed on the quantiles of a normal distribution, matching how NN weights are actually distributed (better than uniform int4). Weights are stored 4-bit and **dequantized to bf16/fp16 on the fly per matmul**; there's no calibration step. `bnb_4bit_use_double_quant=True` quantizes the quantization constants too (~0.4 bits/param more saved). This is the QLoRA substrate.
- **bitsandbytes int8 (LLM.int8())** — 8-bit vector-wise quantization with a fp16 fallback path for the rare high-magnitude "outlier" features that would otherwise blow up. Near-lossless, one flag, but slower than GPTQ/AWQ for serving throughput.
- **GPTQ** — post-training quantization that minimizes the *layer output error* using second-order (approximate Hessian) information, quantizing weights column-by-column with error compensation. Needs a small **calibration dataset** (~128 samples) to estimate activations. Produces a compact 4-bit (or 3/8-bit) checkpoint. Broadest checkpoint availability.
- **AWQ (Activation-aware Weight Quantization)** — observes that a small fraction of weight channels are *salient* (they matter most for activations) and scales them to protect them from quantization error, leaving the rest 4-bit. Also calibration-based. At 4-bit, AWQ typically retains accuracy better than plain GPTQ and decodes fast.
- **GGUF k-quants** — the llama.cpp/Ollama format. `Q4_K_M` = 4-bit with per-block scales (`K` = k-quant block-wise) and a `M`(edium) amount of scaling metadata. Read the tag `Q<bits>_K_<S|M|L>`: more metadata → more accurate, slightly bigger. Built for CPU+GPU offload. `Q4_K_M` default, `Q5_K_M` quality-sensitive, `Q8_0` near-lossless.

## 3. Accuracy vs memory table

| Precision | bytes/param | ~7B weights | Quality | Typical use |
|-----------|-------------|-------------|---------|-------------|
| FP16 / BF16 | 2.0 | ~14 GB | reference | full fine-tune, baseline |
| 8-bit (int8 / Q8_0) | 1.0 | ~7 GB | negligible loss | quality-first fit, near-lossless local |
| 4-bit (nf4 / GPTQ / AWQ / Q4_K_M) | ~0.5 | ~3.5–4 GB | small, usually fine | **the sweet spot** |
| 3-bit and below | <0.5 | smaller | noticeable degradation | avoid unless desperate |

**4-bit is the sweet spot** — big memory win, modest quality cost. Don't drop below 4-bit to save a little VRAM; the quality cliff isn't worth it — size up the GPU or shorten context instead. For accuracy-critical work (code, math, tool-calling) prefer 8-bit or validate the 4-bit model on your own eval first (§7).

Note this table is *weights only*. At long context / high concurrency the KV cache can rival weight size — but that's a serving concern → **llm-inference-serving**.

## 4. The QLoRA path (bitsandbytes nf4)

QLoRA = load the base model in 4-bit nf4 (frozen), attach trainable LoRA adapters in bf16, backprop only through the adapters. Lets you fine-tune a 70B on a single 48 GB card. The load:

```python
import torch
from transformers import AutoModelForCausalLM, BitsAndBytesConfig

bnb = BitsAndBytesConfig(
    load_in_4bit=True,
    bnb_4bit_quant_type="nf4",             # NormalFloat-4, not plain int4
    bnb_4bit_use_double_quant=True,        # quantize the quant constants too
    bnb_4bit_compute_dtype=torch.bfloat16, # matmul dtype after dequant
)
model = AutoModelForCausalLM.from_pretrained(
    model_id, quantization_config=bnb, device_map="auto",
)
# then: prepare_model_for_kbit_training(model) + get_peft_model(model, lora_config)
```

You do **not** save a "quantized checkpoint" here — you save the LoRA *adapter*. The base stays a normal fp16 model on the Hub; the 4-bit load is a training-time memory trick. The full LoRA/QLoRA hyperparameter and training-loop guidance is **llm-fine-tuning**'s job.

## 5. Producing a GPTQ / AWQ checkpoint

These are one-time calibrated passes that emit a reusable 4-bit checkpoint.

**GPTQ** via transformers `GPTQConfig`:

```python
from transformers import AutoModelForCausalLM, AutoTokenizer, GPTQConfig
tok = AutoTokenizer.from_pretrained(model_id)
gptq = GPTQConfig(bits=4, dataset="c4", tokenizer=tok)  # dataset = calibration corpus
model = AutoModelForCausalLM.from_pretrained(model_id, quantization_config=gptq,
                                             device_map="auto")
model.save_pretrained("./model-gptq-4bit")   # reusable checkpoint
tok.save_pretrained("./model-gptq-4bit")
```

**AWQ** via AutoAWQ (produces an AWQ checkpoint vLLM/transformers can load). Note: AutoAWQ
(casper-hansen) went into maintenance-end / archive in 2025-05 — for **new** AWQ checkpoints prefer
`llm-compressor` or vLLM's native AWQ path. The call shape below is still the standard one and the
produced checkpoint loads unchanged, so the example is kept as the canonical reference:

```python
from awq import AutoAWQForCausalLM
from transformers import AutoTokenizer
model = AutoAWQForCausalLM.from_pretrained(model_id)
tok = AutoTokenizer.from_pretrained(model_id)
model.quantize(tok, quant_config={"w_bit": 4, "q_group_size": 128, "version": "GEMM"})
model.save_quantized("./model-awq-4bit")
tok.save_pretrained("./model-awq-4bit")
```

Calibration matters: use a corpus representative of your deployment domain (code model → code samples). A mismatched calibration set is a common cause of a quant that benches fine but degrades on your real traffic.

**GGUF** is produced by conversion, not a Python calibration pass — `convert_hf_to_gguf.py` then `llama-quantize model-f16.gguf model-Q4_K_M.gguf Q4_K_M`. Those commands live in **llm-inference-serving** (local serving), since GGUF only exists to be served locally.

## 6. Saving, loading, sharing

- GPTQ/AWQ checkpoints reload like any model: `AutoModelForCausalLM.from_pretrained("./model-awq-4bit")` — the quant config travels in `config.json`, transformers reconstructs the quantized layers.
- Push to the Hub with `model.push_to_hub(...)` / `tokenizer.push_to_hub(...)` — mark the quant method and bit-width in the model card so consumers know calibration and hardware assumptions. (Hub/model-card mechanics → **huggingface-model-data**.)
- A bitsandbytes-loaded model is **not** a portable quant artifact — you'd re-quantize at each load. Save the fp16 base + adapters instead, or convert to GPTQ/AWQ if you want a shippable 4-bit checkpoint.

## 7. Validate before you trust

Quantization quality varies by model *and* by checkpoint author — "AWQ" isn't a guarantee. Before serving anything accuracy-sensitive:

- Run your task eval set (or a relevant public benchmark) on both fp16 and the quantized version and compare. A couple points of drop on general chat is normal; a large drop on code/math/tool-calling means step up a precision tier.
- Watch quant-specific failure modes that regress *before* headline scores: degraded long-context recall, worse JSON/structured-output adherence, non-English quality loss.
- If a 4-bit checkpoint underperforms, try the other quantizer (AWQ↔GPTQ) or a larger GGUF variant (`Q4_K_M`→`Q5_K_M`) before abandoning quantization.

## 8. What NOT to do here (handoffs)

- **Serving a quantized model** — engine `--quantization` flags, load commands, KV-cache quant, quant-per-engine choice → **llm-inference-serving**.
- **The fine-tuning run** that uses nf4 (LoRA rank/alpha/lr, trainer setup) → **llm-fine-tuning**.
- **GGUF conversion/serving commands** and local Ollama/llama.cpp quant tags → **llm-inference-serving**.
- **Hub upload / model card** for a quant checkpoint → **huggingface-model-data**.
