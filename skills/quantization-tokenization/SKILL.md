---
name: quantization-tokenization
description: Get the text-in/model-out plumbing right — tokenization, chat templates, and quantization concepts. Use when picking or training a tokenizer (BPE/WordPiece/SentencePiece/Unigram), managing vocab and special tokens, writing or debugging a chat template (Jinja, apply_chat_template, add_generation_prompt, role tokens), aligning train-time vs inference-time formatting, doing sequence packing / truncation / padding / attention masks for efficient training, or choosing a quantization method (GPTQ, AWQ, GGUF, bitsandbytes nf4) by the accuracy-vs-memory trade-off and how it stores/loads. Reach for this whenever the model "ignores" its chat format, outputs the wrong special tokens, a fine-tune won't stop generating / rambles after its answer, packing corrupts loss, a tokenizer mismatch garbles output, or someone asks "which quantization method/format to use, and how the checkpoint is produced." Not for serving-time quantization tuning (KV-cache dtype, vLLM --quantization, engine loads → llm-inference-serving), the fine-tuning run itself (→ llm-fine-tuning), or HF dataset loading/streaming (→ huggingface-model-data).
---

# Quantization & Tokenization

The layer between raw text and a training/inference step: how strings become token ids, how a conversation becomes one flat sequence the model was trained on, how many examples you pack into a batch, and how you shrink the weights. Get any of these wrong and the model silently misbehaves — right code, wrong bytes. This page is the decision layer; deep commands live in `references/`.

**Scope boundary — read before you start.** This skill owns the *data pipeline and quantization concepts*: tokenizer choice/training, chat-template authoring and train/inference alignment, packing/padding/masking, and quantization method selection + how the model is quantized and saved. It does **not** cover serving-time quantization (KV-cache dtype, `--quantization` engine flags, load commands) — that's **llm-inference-serving**. It does not cover the training loop, LoRA/QLoRA hyperparameters, or the trainer itself — that's **llm-fine-tuning**. Dataset loading/streaming/`.map()` at scale — **huggingface-model-data**.

## The three things that break, in order of how often

1. **Chat template mismatch** — you formatted training data one way and inference another, or you hand-built prompt strings instead of using the model's template. The model was trained to expect exact role markers (`<|im_start|>assistant`, `[/INST]`, `<start_of_turn>model`); feed it anything else and quality craters with no error. **Never concatenate role strings by hand.** Use `tokenizer.apply_chat_template`.
2. **Packing contamination** — you packed multiple examples into one sequence but let attention cross the boundary, so example B attends to example A. Silent loss corruption. Use a packing strategy that resets position ids and masks across boundaries.
3. **Tokenizer/precision mismatch** — wrong tokenizer for the checkpoint, or a quantized model whose quality you never validated. Garbled or subtly degraded output.

## Step 1 — Tokenization: pick, don't train (usually)

**Default: load the checkpoint's own tokenizer and move on.** `AutoTokenizer.from_pretrained(model_id)` — it carries the vocab, merges, special tokens, and (usually) the chat template the weights were trained with. Training your own tokenizer is for pretraining from scratch or a genuinely new domain/script; for fine-tuning an existing model it's almost always a mistake (it invalidates the embeddings).

Know the four algorithms so you can reason about vocab behavior — full comparison and training recipe in `references/tokenization-chat-template.md`:

| Algorithm | Used by | One-line mental model |
|-----------|---------|-----------------------|
| **BPE** (byte-level) | GPT-2/3/4, Llama, most modern | Merge most-frequent adjacent pairs; byte-level = never OOV |
| **WordPiece** | BERT, DistilBERT | Like BPE but merges by likelihood gain; `##` continuation marks |
| **Unigram** | T5, ALBERT, mBART | Start big, prune tokens that hurt a probabilistic LM least |
| **SentencePiece** | Llama, T5, Gemma | *Framework* (wraps BPE/Unigram) that treats text as raw bytes with `▁` spaces — language-agnostic, reversible |

The two facts that actually bite you: **(a)** adding special tokens means you must `model.resize_token_embeddings(len(tokenizer))` or you index past the embedding table; **(b)** `padding_side` must be **left** for decoder-only generation (right-padding shifts the generated position) but **right** is fine for training with an attention mask. Details and gotchas: `references/tokenization-chat-template.md`.

## Step 2 — Chat templates: the format the model actually expects

A chat template is a **Jinja string stored on the tokenizer** (`tokenizer.chat_template`) that turns `[{"role":..., "content":...}]` into the exact token stream the model was trained on. Always go through it:

```python
messages = [
    {"role": "system", "content": "You are a helpful assistant."},
    {"role": "user", "content": "How many moons does Mars have?"},
]
# Inference — add_generation_prompt=True appends the assistant-turn opener
ids = tokenizer.apply_chat_template(messages, tokenize=True,
                                    add_generation_prompt=True, return_tensors="pt")

# Training — the assistant reply is already in `messages`; DON'T add a generation prompt
text = tokenizer.apply_chat_template(full_conversation, tokenize=False,
                                     add_generation_prompt=False)
```

The one rule that prevents most bugs: **`add_generation_prompt=True` at inference, `False` at training.** At inference you want the template to end with the opener that tells the model "your turn now"; at training the assistant text is already present, so adding the opener would double it and misalign labels.

Two more high-value moves, expanded in `references/tokenization-chat-template.md`:
- **Mask the prompt, train only on the completion.** You usually don't want loss on the user's tokens. TRL does this with `assistant_only_loss=True` (needs a template with `{% generation %}` tags) or a completion-only collator. Get this wrong and the model learns to generate *user* turns.
- **Verify by decoding.** After templating, `print(tokenizer.decode(ids))` and eyeball the special tokens. This 10-second check catches double-BOS, missing EOS, and wrong role markers — the top causes of "my fine-tune won't stop talking."

## Step 3 — Packing, padding, masking: train efficiently without contaminating

Short sequences waste GPU on padding. **Packing** concatenates many examples into fixed-length blocks so almost every token is real work. The catch: the model must not attend across example boundaries.

```python
from trl import SFTConfig
SFTConfig(packing=True, packing_strategy="bfd", max_length=4096)
```

- **`packing_strategy="bfd"` (best-fit-decreasing) is the modern default** — it bin-packs whole examples and, with a flash-attention path, keeps per-example position ids and blocks cross-boundary attention. This is the safe one.
- The **old `wrapped` strategy** (concatenate-then-chop) is faster but lets examples bleed across boundaries and splits examples mid-sequence — only acceptable for pretraining-style data where boundaries don't matter. Don't use it for instruction SFT.
- **Not packing?** Then pad to the longest in the batch (dynamic padding via a data collator, not to global `max_length`) and pass the **attention mask** so pad tokens are ignored. Padding to a fixed 4096 when your median example is 200 tokens burns ~20× the compute.

The mental check: packing trades a little bookkeeping for big throughput; only reach for it when many examples are much shorter than `max_length`. Full decision table, attention-mask mechanics, and the loss-contamination failure mode: `references/packing.md`.

## Step 4 — Quantization: choose the method by *what you're doing with it*

Quantization stores weights at lower precision (4/8-bit) to cut memory ~2–4×, at some accuracy cost. The method you pick depends on **why** you're quantizing — this is the fork that matters:

| Your goal | Method | Why |
|-----------|--------|-----|
| **Fine-tune** a big model on one GPU (QLoRA) | **bitsandbytes nf4** | On-the-fly 4-bit load, trainable adapters on top; no calibration step |
| **Quick 8-bit load** to just fit a model, quality-first | **bitsandbytes int8** | One flag, no calibration; slower than GPTQ/AWQ at inference |
| **Ship a 4-bit checkpoint** for GPU serving | **GPTQ** or **AWQ** | Post-training, calibrated, saved as a reusable checkpoint; AWQ usually edges GPTQ on quality at 4-bit |
| **Run locally** (Ollama / llama.cpp / CPU offload) | **GGUF** (`Q4_K_M`) | The only format the local stack serves; CPU+GPU split friendly |

The concept that explains the table: **bitsandbytes quantizes at load time (great for training), while GPTQ/AWQ/GGUF are ahead-of-time calibrated formats you produce once and reuse (great for shipping/serving).** QLoRA is the killer app for nf4 — fine-tune a 70B on a single 48 GB card. GGUF is a *format*, not a training-time thing.

```python
# bitsandbytes nf4 — the QLoRA load (this is a TRAIN-time load)
from transformers import AutoModelForCausalLM, BitsAndBytesConfig
import torch
bnb = BitsAndBytesConfig(load_in_4bit=True, bnb_4bit_quant_type="nf4",
                         bnb_4bit_use_double_quant=True,
                         bnb_4bit_compute_dtype=torch.bfloat16)
model = AutoModelForCausalLM.from_pretrained(model_id, quantization_config=bnb,
                                             device_map="auto")
```

**Rule of thumb:** 4-bit is the sweet spot (big memory win, modest quality loss); don't go below 4-bit to save a little VRAM. For accuracy-critical work (code, math, tool-calling) validate the quantized model against fp16 on your own eval before trusting it. Method internals (how GPTQ/AWQ/nf4 actually work), calibration, save/load, and the accuracy-vs-memory table: `references/quantization-methods.md`.

**Handoff — serving-time quantization is a different skill.** Choosing `--quantization awq` on a vLLM launch, `--kv-cache-dtype fp8`, engine load commands, and picking a quant *for a given serving engine* live in **llm-inference-serving** (`references/quantization.md`). This skill stops at "which method, and how the checkpoint is produced/stored."

## Where the pieces connect

The pipeline in one line: **tokenizer → chat template → pack/pad/mask → (optionally quantized) model**. A break anywhere upstream looks like a model bug downstream. When output is wrong, check in this order: decode the templated input (Step 2), confirm the tokenizer matches the checkpoint (Step 1), confirm packing isn't contaminating (Step 3) — before you touch weights or hyperparameters.

Handoffs: fine-tuning run and LoRA/QLoRA hyperparameters → **llm-fine-tuning**. Serving-time quant and engine loads → **llm-inference-serving**. Dataset loading/streaming/`.map()` → **huggingface-model-data**.

## References

- `references/tokenization-chat-template.md` — BPE/WordPiece/SentencePiece/Unigram compared; training a tokenizer; special tokens & embedding resize; padding side; `apply_chat_template` deep dive; authoring/debugging a Jinja chat template; prompt-masking / completion-only loss; train↔inference alignment checklist. Read when the format is wrong or you're touching the tokenizer.
- `references/packing.md` — packing strategies (`bfd` vs `wrapped`) and the contamination failure mode; attention masks and position ids; dynamic padding vs fixed-length; truncation policy; when packing pays off. Read when setting up efficient training or debugging corrupted loss.
- `references/quantization-methods.md` — how GPTQ / AWQ / GGUF k-quants / bitsandbytes nf4+int8 actually work; calibration; accuracy-vs-memory table; QLoRA path; producing and saving a quantized checkpoint; validating before trust. Read when choosing or producing a quantization.
