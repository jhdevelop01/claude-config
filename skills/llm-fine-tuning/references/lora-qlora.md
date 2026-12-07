# LoRA / QLoRA / PEFT — mechanics, config, VRAM

Parameter-efficient fine-tuning (PEFT): freeze the base model, train tiny added matrices. This is
*how* you train efficiently at every stage (SFT, DPO, ORPO).

## How LoRA works (30-second version)

A weight update `ΔW` (huge) is approximated by a low-rank product `B·A` where `A` is `r×d` and `B` is
`d×r`, with `r` (rank) small (8–256). You train only `A` and `B` — millions of params instead of
billions. At inference the effective weight is `W + (alpha/r)·B·A`. The base `W` never changes, so
adapters are small (tens of MB), swappable, and composable.

- **`r` (rank):** capacity of the adapter. Higher = more expressive, more VRAM, more overfit risk.
- **`lora_alpha`:** scaling numerator. Effective scale = `alpha / r`. Common convention: `alpha ≈ 2×r`.
- **`target_modules`:** which linear layers get adapters. `"all-linear"` (every projection) beats the
  old `["q_proj","v_proj"]`-only recipe for quality; use it unless VRAM-bound.
- **`lora_dropout`:** regularization on adapter inputs (0–0.1; 0.05 typical).

## QLoRA = LoRA on a 4-bit base

QLoRA quantizes the frozen base to **4-bit NF4** (double-quantized), then trains LoRA adapters on top
in bf16. Gradients flow through the dequantized weights. Result: ~4× less base-model memory with
near-full-LoRA quality. This is what makes 7–8B trainable on a 12 GB consumer GPU and 70B on a single
A100 80GB.

### QLoRA 4-bit setup (TRL / transformers) {#qlora-4-bit}

```python
import torch
from transformers import AutoModelForCausalLM, BitsAndBytesConfig
from peft import LoraConfig, prepare_model_for_kbit_training
from trl import SFTConfig, SFTTrainer

bnb = BitsAndBytesConfig(
    load_in_4bit=True,
    bnb_4bit_quant_type="nf4",            # NormalFloat4 — better than fp4 for weights
    bnb_4bit_compute_dtype=torch.bfloat16, # compute in bf16
    bnb_4bit_use_double_quant=True,        # quantize the quant constants too (saves ~0.4GB)
)

model = AutoModelForCausalLM.from_pretrained(
    "NousResearch/Meta-Llama-3-8B",
    quantization_config=bnb,
    device_map="auto",
    torch_dtype=torch.bfloat16,
)
model = prepare_model_for_kbit_training(model)  # enables grad checkpointing + input grads

peft_config = LoraConfig(
    r=32, lora_alpha=16, lora_dropout=0.05, bias="none",
    task_type="CAUSAL_LM", target_modules="all-linear",
)

trainer = SFTTrainer(
    model=model,
    args=SFTConfig(
        output_dir="out-qlora", num_train_epochs=2,
        per_device_train_batch_size=2, gradient_accumulation_steps=4,
        learning_rate=2e-4, lr_scheduler_type="cosine", warmup_ratio=0.03,
        bf16=True, gradient_checkpointing=True, max_length=2048,
        optim="paged_adamw_8bit",   # paged optimizer avoids OOM spikes
        logging_steps=10, save_strategy="epoch",
    ),
    train_dataset=dataset,
    peft_config=peft_config,
)
trainer.train()
```

**Unsloth is the shortcut** for QLoRA on one GPU — pass `load_in_4bit=True` to
`FastLanguageModel.from_pretrained` and it wires all of the above with ~2× speed and ~70% less VRAM.
See [trl-axolotl-unsloth.md](trl-axolotl-unsloth.md).

## VRAM math and sizing

Approximate training VRAM = base weights + optimizer/grad state + activations.

- **Full FT:** weights(bf16, 2 B/param) + Adam state (~12 B/param) + activations ≈ **~16 B/param**.
  7B ≈ 112 GB+. Needs multi-GPU / DeepSpeed ZeRO.
- **LoRA:** base in bf16 (2 B/param, frozen, no optimizer state) + tiny adapter optimizer + acts.
  ≈ **~2.2 B/param** + activations.
- **QLoRA:** base in 4-bit (0.5 B/param) + adapter + acts. ≈ **~0.65 B/param** + activations.

Activations scale with `batch × seq_len`; gradient checkpointing trades ~20% compute for a big
activation-memory cut. Sizing table (single GPU, 2k seq, grad-checkpointing on, micro-batch 1–2):

| Model | Full FT | LoRA (bf16) | QLoRA (4-bit) |
|-------|:-------:|:-----------:|:-------------:|
| 3B    | ~48 GB  | ~8 GB       | ~5 GB         |
| 7–8B  | ~120 GB | ~18–20 GB   | ~10–12 GB     |
| 13B   | ~210 GB | ~30 GB      | ~16–18 GB     |
| 34B   | —       | ~72 GB      | ~24–28 GB     |
| 70B   | —       | ~160 GB     | ~40–48 GB     |

Fits-on: QLoRA 7–8B → RTX 3090/4090 (24 GB) or a free Colab T4 (16 GB) with short seq. QLoRA 70B →
one A100 80GB. If OOM: LoRA→QLoRA, lower micro-batch (raise grad-accum to keep effective batch),
shorten `max_length`, `optim="paged_adamw_8bit"`, `gradient_checkpointing=True`.

## Cost estimate (rough)

Cloud GPU rentals ≈ **A100 80GB ~$1.5–2/hr, H100 ~$2.5–4/hr** (spot cheaper). A QLoRA SFT on ~10k
examples / 2 epochs of a 7–8B model is typically **1–4 GPU-hours** → a few dollars. 70B QLoRA on
similar data: tens of GPU-hours. Data prep + eval usually costs more human time than the GPU costs
dollars. Estimate: `hours ≈ (num_examples × epochs × avg_tokens) / throughput`, where a 4090 does
~1–3k tok/s for 7B QLoRA and an A100 ~4–8k tok/s.

## Merging and exporting

Adapters can stay separate (small, hot-swappable) or be merged into the base for a standalone model.

```python
from peft import AutoPeftModelForCausalLM
from transformers import AutoTokenizer

model = AutoPeftModelForCausalLM.from_pretrained("out-qlora", torch_dtype="auto")
merged = model.merge_and_unload()          # fold adapters into base weights
merged.save_pretrained("merged-model")
AutoTokenizer.from_pretrained("out-qlora").save_pretrained("merged-model")
```

Note: merging a QLoRA adapter dequantizes the base to bf16 first (so the merged model is full-size).
To keep it quantized for serving, quantize the *merged* model afterward (AWQ/GPTQ) or serve the
adapter unmerged with vLLM `--enable-lora`. See the `llm-inference-serving` skill.

## Gotchas

- **alpha/r ratio matters more than absolute values.** Doubling both r and alpha ≈ same effective
  scale, more capacity.
- **`prepare_model_for_kbit_training` is required** for QLoRA (enables input grads + checkpointing);
  skipping it → "element 0 of tensors does not require grad" errors.
- **Don't set a huge `r` reflexively.** r=16 is plenty for style/format; reach for 64–256 only for
  hard reasoning/coding tasks with lots of data.
- **Save the tokenizer** alongside the adapter/merged model, or inference breaks.
