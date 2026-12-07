---
name: llm-fine-tuning
description: Fine-tune open LLMs with LoRA/QLoRA/PEFT — SFT then preference alignment (DPO/ORPO) using HuggingFace TRL, Axolotl (YAML), and Unsloth. Use when adapting a base model to a style, format, domain vocabulary, or task; deciding fine-tuning vs RAG vs prompting; preparing SFT/preference datasets; picking rank/alpha/lr/epochs; estimating VRAM/cost; or checking overfitting. Triggers on fine-tuning, finetune, LoRA, QLoRA, SFT, DPO, ORPO, PEFT, adapter, instruction-tuning, Unsloth, Axolotl, TRL. Not for serving an already-trained model/adapter (see llm-inference-serving) or injecting knowledge/facts (see rag-engineering); for chat-template / tokenizer / special-token or train-vs-inference formatting problems (model outputs wrong special tokens, won't stop) see quantization-tokenization.
---

# LLM Fine-tuning — LoRA/QLoRA, SFT, and Preference Alignment

Adapt an open-weight base model to your **style, output format, domain vocabulary, or task**
with parameter-efficient fine-tuning. This skill covers the full pipeline: decide whether to
fine-tune at all → prepare data → SFT with LoRA/QLoRA → optionally align with DPO/ORPO → evaluate
→ serve.

## Decide first: fine-tune vs RAG vs prompting

Do NOT fine-tune to inject facts. Fine-tuning changes **behavior** (how the model responds), not
its **knowledge store**. New facts learned via SFT are lossy, hard to update, and hallucinate at
the edges. Use this tree:

```
Need the model to KNOW new/changing facts (docs, prices, tickets, policies)?
  └─ YES → RAG (retrieval). Fine-tuning will hallucinate and go stale. STOP.
Need a specific STYLE / FORMAT / TONE / domain jargon / strict JSON schema / shorter outputs?
  └─ YES → Fine-tune (SFT). This is what SFT is best at.
Behavior is close but has ranked preferences ("A is better than B", less refusal, safer)?
  └─ YES → SFT first, THEN DPO/ORPO on preference pairs.
Can a better prompt / few-shot examples / a bigger model get you there?
  └─ YES → Do that first. It's 100× cheaper and instantly reversible.
Task needs tools/actions, not text mimicry?
  └─ Consider an agent + tools before fine-tuning.
```

**Why fine-tuning wins at style/format but loses at knowledge:** gradient updates reshape the
output distribution toward your examples' *form* (structure, phrasing, register), which generalizes
well. Individual facts are stored diffusely across billions of weights; a few hundred examples can't
reliably overwrite them, and any fact you bake in is frozen at training time. RAG keeps facts in an
external, updatable index where they belong. **Common combo:** SFT for format/tone + RAG for facts.

## The pipeline (mental model)

```
base model ──SFT (LoRA/QLoRA)──▶ instruction/style-tuned ──DPO/ORPO──▶ preference-aligned
   │              │                        │                              │
 pick base    dataset:                 held-out eval                 preference pairs:
 (Instruct    {messages:[...]}         (loss + task metric)          {prompt, chosen, rejected}
  or Base)    chat template                                         ORPO = 1 stage (no SFT needed)
```

- **SFT (Supervised Fine-Tuning)** is always the workhorse. Start here.
- **DPO/ORPO** are optional alignment stages that need *preference pairs*, not just demonstrations.
  ORPO folds SFT + preference into one stage (odds-ratio penalty), so it can skip a separate SFT run.
- **LoRA/QLoRA** are *how* you train efficiently at every stage — see below.

## Full FT vs LoRA vs QLoRA — pick by VRAM

| Method | What trains | VRAM (7–8B) | When |
|--------|-------------|:-----------:|------|
| **Full FT** | all weights | ~80–160 GB | You have H100s and need max quality on a big data change |
| **LoRA** | small adapter matrices (base frozen, bf16) | ~18–24 GB | Default on a 24 GB+ GPU; adapters are swappable/composable |
| **QLoRA** | LoRA on a 4-bit NF4-quantized base | ~10–14 GB | Consumer GPU (T4/3090/4090); 7–8B fits in ~12 GB |

**Rule of thumb VRAM:** LoRA ≈ `2 × params(GB in bf16)` + activations; QLoRA ≈ `0.55 × params` +
activations. A 7B model: LoRA ~16–20 GB, QLoRA ~7–10 GB. 70B QLoRA needs ~40–48 GB (one A100 80GB).
Full VRAM math + a sizing table: **[references/lora-qlora.md](references/lora-qlora.md)**.

## Quick start — SFT with LoRA in TRL (the reference stack)

Grounded in current HuggingFace TRL (`SFTTrainer` + `SFTConfig` + PEFT `LoraConfig`). TRL applies
the model's chat template automatically when your dataset has a `messages` column.

```bash
pip install "trl>=0.12" peft transformers datasets bitsandbytes accelerate
```

```python
# sft_lora.py — run: python sft_lora.py   (or: accelerate launch sft_lora.py)
from datasets import load_dataset
from peft import LoraConfig
from trl import SFTConfig, SFTTrainer

# Dataset must expose a "messages" column: [{"role": "user"/"assistant", "content": ...}, ...]
dataset = load_dataset("HuggingFaceH4/ultrachat_200k", split="train_sft[:5000]")

peft_config = LoraConfig(
    r=16,                       # rank — capacity of the adapter (8–32 typical for SFT)
    lora_alpha=32,             # scaling; keep alpha ≈ 2×r as a sane default
    lora_dropout=0.05,
    bias="none",
    task_type="CAUSAL_LM",
    target_modules="all-linear",  # target every linear layer (recommended over q/v only)
)

training_args = SFTConfig(
    output_dir="out-sft-lora",
    num_train_epochs=1,             # 1–3; watch eval loss, stop at the elbow
    per_device_train_batch_size=2,
    gradient_accumulation_steps=8,   # effective batch = 2 × 8 × num_gpus
    learning_rate=2e-4,             # LoRA wants ~10× a full-FT lr
    lr_scheduler_type="cosine",
    warmup_ratio=0.03,
    max_length=2048,
    bf16=True,
    gradient_checkpointing=True,
    logging_steps=10,
    save_strategy="epoch",
    report_to="none",               # or "wandb"/"trackio"
)

trainer = SFTTrainer(
    model="Qwen/Qwen2.5-3B-Instruct",  # pass a name OR a loaded model
    args=training_args,
    train_dataset=dataset,
    peft_config=peft_config,          # <- makes it LoRA; omit for full FT
)
trainer.train()
trainer.save_model("out-sft-lora")     # saves the adapter only (~tens of MB)
```

**For QLoRA** (4-bit base), load the model quantized before passing it in — see
[references/lora-qlora.md](references/lora-qlora.md#qlora-4-bit) for the `BitsAndBytesConfig` block.

## Tool choice — TRL vs Axolotl vs Unsloth

| Tool | Interface | Reach for it when |
|------|-----------|-------------------|
| **HF TRL** | Python (`SFTTrainer`/`DPOTrainer`) | Max control, custom loops, integrate into existing code. The canonical base. |
| **Axolotl** | YAML config + CLI | Reproducible recipes, no boilerplate, multi-GPU/DeepSpeed, teams sharing configs. |
| **Unsloth** | Python (`FastLanguageModel`) | Single-GPU speed/VRAM: ~2× faster, ~70% less VRAM. Best on Colab/consumer cards. |

Full runnable examples for all three (including a complete Axolotl QLoRA YAML and Unsloth 4-bit
recipe with GGUF export): **[references/trl-axolotl-unsloth.md](references/trl-axolotl-unsloth.md)**.

Minimal Axolotl (QLoRA, Llama-3-8B) — `qlora.yml` then `axolotl train qlora.yml`:

```yaml
base_model: NousResearch/Meta-Llama-3-8B
load_in_4bit: true
adapter: qlora
datasets:
  - path: your/dataset
    type: chat_template          # use chat_template for conversational data
val_set_size: 0.05
sequence_len: 4096
sample_packing: true
lora_r: 32
lora_alpha: 16
lora_target_linear: true
num_epochs: 2
micro_batch_size: 2
gradient_accumulation_steps: 4
optimizer: paged_adamw_8bit
lr_scheduler: cosine
learning_rate: 0.0002
bf16: auto
gradient_checkpointing: true
```

## Dataset preparation (the part that decides success)

Data quality dominates every hyperparameter. Key rules:

- **Format = chat/messages.** Store `{"messages": [{"role","content"}, ...]}`. Let the trainer apply
  the model's own chat template — do NOT hand-format special tokens; a template mismatch silently
  wrecks results.
- **Quality > quantity.** 500–1,000 clean, on-distribution examples beat 50k noisy ones. For style
  transfer, a few hundred can suffice; for a new task, aim 1k–10k.
- **Prevent leakage.** De-dupe (near-dup detection), and split train/eval BEFORE augmentation so no
  eval example (or its paraphrase) appears in train. Leakage = fake-high eval scores.
- **Mask the prompt** so loss is computed only on assistant turns (TRL/Axolotl do this for
  chat/completion formats). Otherwise the model learns to parrot user text.

Formats, templates, cleaning, dedup, sizing heuristics, and a validation script:
**[references/dataset-prep.md](references/dataset-prep.md)**.

## Preference alignment (DPO / ORPO)

After SFT, if you have **ranked pairs** (`prompt`, `chosen`, `rejected`), align with DPO. TRL's
`DPOTrainer` with a PEFT config needs **no separate reference model** — it uses the frozen base.

```python
from peft import LoraConfig
from trl import DPOConfig, DPOTrainer
# dataset rows: {"prompt":[...], "chosen":[{"role":"assistant",...}], "rejected":[{"role":"assistant",...}]}
trainer = DPOTrainer(
    model="out-sft-lora",                         # start from your SFT checkpoint
    args=DPOConfig(output_dir="out-dpo", learning_rate=5e-6, beta=0.1,
                   per_device_train_batch_size=2, gradient_accumulation_steps=8, bf16=True),
    train_dataset=pref_dataset,
    peft_config=LoraConfig(r=16, lora_alpha=32, task_type="CAUSAL_LM"),
)
trainer.train()
```

DPO lr is **much lower** than SFT (~5e-6). ORPO does preference alignment in one stage from a base
model (no prior SFT). Data format, `beta` tuning, ORPO vs DPO vs KTO, and reward-hacking pitfalls:
**[references/dpo-preference.md](references/dpo-preference.md)**.

## Hyperparameters — sane starting points

| Param | SFT LoRA | DPO LoRA | Why |
|-------|:--------:|:--------:|-----|
| `learning_rate` | `2e-4` | `5e-6` | LoRA tolerates high lr; DPO is sensitive, keep tiny |
| `r` (rank) | 16 (8–32) | 16 | Higher r = more capacity + overfit risk; 256 for hard tasks |
| `lora_alpha` | 32 (≈2×r) | 32 | Effective scale = alpha/r |
| `epochs` | 1–3 | 1–2 | Stop at eval-loss elbow; >3 usually overfits |
| `target_modules` | `all-linear` | `all-linear` | Beats q/v-only in quality |
| `warmup_ratio` | 0.03 | 0.1 | Stabilizes early steps |
| `optimizer` | `adamw_8bit`/`paged_adamw_8bit` | same | 8-bit optimizer saves VRAM |

`lora_dropout=0.05`, `weight_decay=0.0`, `lr_scheduler=cosine`, `gradient_checkpointing=True` are
good defaults. Effective batch size = `micro_batch × grad_accum × num_gpus`; target 16–64.

## Evaluate — did it work, and did it overfit?

1. **Held-out eval set** the model never saw. Track eval loss each epoch; the point where eval loss
   turns up while train loss keeps falling is your overfit line — take the checkpoint *before* it.
2. **Task metric, not just loss.** Exact-match, ROUGE/BLEU for format tasks, LLM-as-judge for
   open-ended, or academic benchmarks. For standardized benchmarking (MMLU/GSM8K/etc.), use the
   **`evaluating-llms-harness`** skill on your merged checkpoint.
3. **Regression check.** Fine-tuning can degrade general ability ("alignment tax" / catastrophic
   forgetting). Run a small general benchmark before *and* after; if it dropped a lot, lower lr/epochs
   or mix in general data.
4. **Eyeball real prompts.** 20–30 hand-written prompts covering edge cases catch what metrics miss.

## Serve the result

Merge the adapter into the base for standalone deployment, or keep it separate to hot-swap adapters:

```python
from peft import AutoPeftModelForCausalLM
model = AutoPeftModelForCausalLM.from_pretrained("out-sft-lora")
model = model.merge_and_unload()          # fold LoRA into base weights
model.save_pretrained("merged-model"); # push to hub or serve
# Unsloth shortcut: model.save_pretrained_merged("merged", tokenizer, save_method="merged_16bit")
```

vLLM can serve LoRA adapters *without* merging (`--enable-lora`), letting one base host many
adapters. For throughput/latency serving, quantization for inference, and adapter hot-swapping, see
the **`llm-inference-serving`** skill.

## Common failure modes

- **"It learned facts wrong / hallucinates specifics"** → wrong tool; use RAG for knowledge.
- **Loss goes to ~0, outputs are garbage / repeats** → overfit or template mismatch. Fewer epochs,
  verify the chat template, confirm prompt is masked from loss.
- **OOM** → switch LoRA→QLoRA, lower `micro_batch_size`, raise `grad_accum`, enable gradient
  checkpointing, shorten `max_length`, use `paged_adamw_8bit`.
- **DPO diverges / reward hacking** → lr too high (use 5e-6), raise `beta` (0.1→0.3), verify pairs
  are genuinely ranked and share the same prompt.
- **Model forgot general skills** → alignment tax; lower lr/epochs, add a slice of general SFT data.

## References

- **[references/dataset-prep.md](references/dataset-prep.md)** — formats, chat templates, cleaning, dedup/leakage, sizing, validation script
- **[references/lora-qlora.md](references/lora-qlora.md)** — PEFT mechanics, rank/alpha, QLoRA 4-bit setup, VRAM math + sizing table, merging
- **[references/trl-axolotl-unsloth.md](references/trl-axolotl-unsloth.md)** — full runnable examples for all three tools, multi-GPU, GGUF export
- **[references/dpo-preference.md](references/dpo-preference.md)** — DPO/ORPO/KTO, preference data format, beta, pipeline from SFT

## Resources

- TRL: https://github.com/huggingface/trl · PEFT: https://github.com/huggingface/peft
- Axolotl: https://github.com/axolotl-ai-cloud/axolotl · Unsloth: https://github.com/unslothai/unsloth
- QLoRA paper: https://arxiv.org/abs/2305.14314 · DPO paper: https://arxiv.org/abs/2305.18290
