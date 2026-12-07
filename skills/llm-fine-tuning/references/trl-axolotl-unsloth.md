# Tools: HuggingFace TRL, Axolotl, Unsloth

Three ways to run the same job. Pick by the table in SKILL.md. Full runnable examples below.

## Table of contents
- [TRL — full SFT script](#trl--full-sft-script)
- [TRL — multi-GPU](#trl--multi-gpu)
- [Axolotl — full QLoRA YAML + CLI](#axolotl--full-qlora-yaml--cli)
- [Axolotl — DPO YAML](#axolotl--dpo-yaml)
- [Unsloth — fast QLoRA + GGUF export](#unsloth--fast-qlora--gguf-export)
- [Which to choose](#which-to-choose)

## TRL — full SFT script

The canonical stack. `SFTTrainer` + `SFTConfig` + PEFT `LoraConfig`. Verified against current TRL.

```python
# sft.py — python sft.py   |   accelerate launch sft.py (multi-GPU)
from datasets import load_dataset
from peft import LoraConfig
from trl import SFTConfig, SFTTrainer

train = load_dataset("json", data_files="train.jsonl", split="train")
eval_ = load_dataset("json", data_files="eval.jsonl", split="train")

trainer = SFTTrainer(
    model="Qwen/Qwen2.5-3B-Instruct",
    args=SFTConfig(
        output_dir="out-sft",
        num_train_epochs=2,
        per_device_train_batch_size=2,
        gradient_accumulation_steps=8,
        learning_rate=2e-4,
        lr_scheduler_type="cosine",
        warmup_ratio=0.03,
        max_length=2048,
        packing=True,               # pack short samples → higher GPU utilization
        bf16=True,
        gradient_checkpointing=True,
        optim="adamw_8bit",
        eval_strategy="epoch",
        save_strategy="epoch",
        load_best_model_at_end=True,  # keep the checkpoint with lowest eval loss
        logging_steps=10,
        report_to="none",           # "wandb" / "trackio" to track curves
    ),
    train_dataset=train,
    eval_dataset=eval_,
    peft_config=LoraConfig(
        r=16, lora_alpha=32, lora_dropout=0.05, bias="none",
        task_type="CAUSAL_LM", target_modules="all-linear",
    ),
)
trainer.train()
trainer.save_model("out-sft")   # adapter only
```

Notes:
- Pass `model=` a name or a pre-loaded (e.g. 4-bit) model. For QLoRA, load 4-bit first — see
  [lora-qlora.md](lora-qlora.md#qlora-4-bit).
- With a `messages` column TRL applies the chat template and masks the prompt automatically.
- `packing=True` concatenates short examples to fill `max_length`; big speedup for short data.

## TRL — multi-GPU

TRL rides on 🤗 Accelerate. One-time config, then launch:

```bash
accelerate config          # answer prompts: multi-GPU, bf16, how many GPUs
accelerate launch sft.py   # data-parallel across all GPUs
```

For models too big to fit per-GPU, use DeepSpeed ZeRO-3:
```bash
accelerate launch --config_file deepspeed_zero3.yaml sft.py
```
(Axolotl wraps this more ergonomically — see below.)

## Axolotl — full QLoRA YAML + CLI

YAML-first. Reproducible, no Python boilerplate, first-class multi-GPU/DeepSpeed. Config verified
against current Axolotl examples.

```yaml
# qlora-llama3.yml
base_model: NousResearch/Meta-Llama-3-8B
model_type: AutoModelForCausalLM
tokenizer_type: AutoTokenizer

load_in_4bit: true
adapter: qlora                 # 'lora' for bf16 LoRA, omit for full FT

datasets:
  - path: ./train.jsonl        # local file or a hub dataset id
    type: chat_template        # conversational data with a "messages" column
dataset_prepared_path: last_run_prepared
val_set_size: 0.05
output_dir: ./outputs/qlora-out

sequence_len: 4096
sample_packing: true           # pack samples (Axolotl's equivalent of packing=True)
pad_to_sequence_len: true

lora_r: 32
lora_alpha: 16
lora_dropout: 0.05
lora_target_linear: true       # target all linear layers

gradient_accumulation_steps: 4
micro_batch_size: 2
num_epochs: 2
optimizer: paged_adamw_8bit
lr_scheduler: cosine
learning_rate: 0.0002
warmup_ratio: 0.1
weight_decay: 0.0

bf16: auto
gradient_checkpointing: true
flash_attention: true

# safety rails: abort a diverging run automatically
loss_watchdog_threshold: 5.0
loss_watchdog_patience: 3

evals_per_epoch: 4
saves_per_epoch: 1
logging_steps: 1

special_tokens:
  pad_token: "<|end_of_text|>"
```

Run:
```bash
pip install axolotl
axolotl train qlora-llama3.yml
# multi-GPU:
accelerate launch -m axolotl.cli.train qlora-llama3.yml
# merge the adapter into the base afterward:
axolotl merge-lora qlora-llama3.yml --lora-model-dir ./outputs/qlora-out
```

## Axolotl — DPO YAML

Preference alignment in Axolotl — set `rl: dpo` and point at a preference dataset:

```yaml
base_model: ./outputs/qlora-out-merged   # start from your SFT model
rl: dpo
datasets:
  - path: ./prefs.jsonl
    type: chat_template.default          # {prompt, chosen, rejected}
adapter: lora
lora_r: 16
lora_alpha: 32
lora_target_linear: true
learning_rate: 5.0e-6                     # DPO wants a tiny lr
num_epochs: 1
micro_batch_size: 2
gradient_accumulation_steps: 8
optimizer: paged_adamw_8bit
lr_scheduler: cosine
bf16: auto
gradient_checkpointing: true
dpo_beta: 0.1
output_dir: ./outputs/dpo-out
```
`axolotl train dpo.yml`. See [dpo-preference.md](dpo-preference.md) for beta and data format.

## Unsloth — fast QLoRA + GGUF export

Single-GPU speed/VRAM champion (~2× faster, ~70% less VRAM via custom Triton kernels). Great on
Colab/consumer GPUs. Verified against current Unsloth docs.

```python
# unsloth_sft.py
from unsloth import FastLanguageModel
import torch
from datasets import load_dataset
from trl import SFTTrainer, SFTConfig

max_seq_length = 2048

model, tokenizer = FastLanguageModel.from_pretrained(
    model_name = "unsloth/Meta-Llama-3.1-8B-Instruct",  # unsloth/ = pre-quantized, faster download
    max_seq_length = max_seq_length,
    load_in_4bit = True,            # QLoRA
)

model = FastLanguageModel.get_peft_model(
    model,
    r = 16,
    target_modules = ["q_proj","k_proj","v_proj","o_proj",
                      "gate_proj","up_proj","down_proj"],
    lora_alpha = 16,
    lora_dropout = 0,               # 0 is optimized (fused) in Unsloth
    bias = "none",
    use_gradient_checkpointing = "unsloth",  # Unsloth's long-context-friendly checkpointing
    random_state = 3407,
)

dataset = load_dataset("json", data_files="train.jsonl", split="train")

trainer = SFTTrainer(
    model = model,
    tokenizer = tokenizer,
    train_dataset = dataset,
    args = SFTConfig(
        max_seq_length = max_seq_length,
        per_device_train_batch_size = 2,
        gradient_accumulation_steps = 4,
        warmup_steps = 10,
        num_train_epochs = 2,
        learning_rate = 2e-4,
        optim = "adamw_8bit",
        lr_scheduler_type = "cosine",
        logging_steps = 1,
        bf16 = True,
        output_dir = "outputs",
        seed = 3407,
    ),
)
trainer.train()

# --- save / export ---
model.save_pretrained("lora_adapter"); tokenizer.save_pretrained("lora_adapter")   # adapter only
model.save_pretrained_merged("merged_16bit", tokenizer, save_method="merged_16bit") # full model
model.save_pretrained_gguf("gguf_model", tokenizer, quantization_method="q4_k_m")   # for llama.cpp/Ollama
```

Unsloth also exposes `FastLanguageModel.for_inference(model)` for 2× faster generation and can push
straight to Ollama. It works with TRL's `DPOTrainer`/`ORPOTrainer` too — same `get_peft_model` model.

## Which to choose

- **Prototyping / Colab / one GPU, want it fast and cheap** → Unsloth.
- **Team recipes, reproducibility, multi-GPU without writing Python** → Axolotl.
- **Custom training loop, novel loss, tight integration into a codebase** → TRL directly.

All three ultimately produce a PEFT adapter (or merged model) you evaluate and serve the same way.
