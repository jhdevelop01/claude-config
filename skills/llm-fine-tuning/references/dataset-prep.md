# Dataset Preparation for Fine-tuning

Data quality dominates every hyperparameter you'll tune. This file covers formats, chat templates,
cleaning, dedup/leakage prevention, sizing, and a validation script.

## Table of contents
- [Which format for which stage](#which-format-for-which-stage)
- [The messages/chat format (use this)](#the-messageschat-format-use-this)
- [Chat templates — the #1 silent failure](#chat-templates--the-1-silent-failure)
- [Prompt masking (loss only on the answer)](#prompt-masking-loss-only-on-the-answer)
- [Quality rules](#quality-rules)
- [Deduplication and leakage](#deduplication-and-leakage)
- [How much data](#how-much-data)
- [Train/eval split](#traineval-split)
- [Validation script](#validation-script)

## Which format for which stage

| Stage | Required columns | Example |
|-------|------------------|---------|
| SFT (conversational) | `messages` | `{"messages":[{"role":"user","content":"..."},{"role":"assistant","content":"..."}]}` |
| SFT (prompt-completion) | `prompt`, `completion` | `{"prompt":"Translate: hi","completion":"안녕하세요"}` |
| SFT (raw text / continued pretrain) | `text` | `{"text":"long document ..."}` |
| DPO/ORPO (preference) | `prompt`, `chosen`, `rejected` | see [dpo-preference.md](dpo-preference.md) |

Prefer the **messages** format for anything conversational — it lets the trainer apply the model's
own chat template and mask the prompt automatically.

## The messages/chat format (use this)

Store JSONL, one example per line:

```jsonl
{"messages": [{"role": "system", "content": "You are a terse SQL assistant."}, {"role": "user", "content": "users older than 30"}, {"role": "assistant", "content": "SELECT * FROM users WHERE age > 30;"}]}
{"messages": [{"role": "user", "content": "capital of France?"}, {"role": "assistant", "content": "Paris."}]}
```

Multi-turn is just more messages in the list. TRL's `SFTTrainer` and Axolotl (`type: chat_template`)
detect the `messages` column and handle templating + masking for you.

Load it:
```python
from datasets import load_dataset
ds = load_dataset("json", data_files="train.jsonl", split="train")
```

## Chat templates — the #1 silent failure

Every instruct model has a **chat template** (a Jinja string in `tokenizer_config.json`) that turns
messages into the exact token sequence the model was trained on — with the right special tokens
(`<|im_start|>`, `[INST]`, `<|start_header_id|>`, …). **Never hand-write these tokens.** If your
training format doesn't match the model's inference-time template, the model learns a format nobody
will ever prompt it in, and quality silently collapses.

Rules:
- Let the trainer apply `tokenizer.apply_chat_template(...)`. Don't pre-render special tokens into
  your `content` fields.
- If you fine-tune a **base** (non-instruct) model, it has no chat template — either pick a template
  and set it on the tokenizer, or train on raw `text`. Be consistent between train and serve.
- Verify once, by hand:
```python
from transformers import AutoTokenizer
tok = AutoTokenizer.from_pretrained("Qwen/Qwen2.5-3B-Instruct")
print(tok.apply_chat_template(
    [{"role":"user","content":"hi"},{"role":"assistant","content":"hello"}],
    tokenize=False))
# Inspect: are the special tokens what you expect? Is there a trailing EOS after the assistant turn?
```

## Prompt masking (loss only on the answer)

You want the model to learn to *produce* assistant turns, not to *parrot* user/system text. So loss
must be computed only on assistant tokens; the rest is masked (label `-100`). TRL and Axolotl do this
automatically for `messages`/chat and prompt-completion formats. If you train on raw `text`, you get
no masking — only use raw text for continued pretraining, not instruction tuning.

Symptom of missing masking: the model starts echoing the user's question before answering.

## Quality rules

- **Consistency of behavior.** Every example should demonstrate the behavior you want. One
  off-style example per ~100 is enough to muddy a small dataset.
- **Cover the distribution.** Include the edge cases, formats, and refusal/negative cases you expect
  at inference. The model only reliably does what it saw.
- **Right length.** Match `max_length` to your real data; truncating mid-answer teaches truncated
  outputs. Check the token-length histogram (script below).
- **No degenerate labels.** Strip empty assistant turns, near-empty completions, and boilerplate
  ("As an AI...") unless you want them reproduced.
- **Balance.** If 90% of examples are one intent, the model over-serves it. Sample toward balance or
  weight.

## Deduplication and leakage

Leakage = an eval example (or a paraphrase) also appears in train → inflated eval scores, false
confidence. Prevent it:

1. **Exact dedup** on normalized text (lowercase, collapse whitespace) via a hash set.
2. **Near-dup detection** with MinHash/embeddings for paraphrases (`datasketch`, or embed +
   cosine > 0.95).
3. **Split BEFORE augmentation.** Do train/eval split on the raw pool, then augment/paraphrase only
   the train side. Never let an augmented copy of an eval item into train.
4. **Cross-source check** if you merge datasets — the same public example can live in two of them.

## How much data

Rough starting points (clean, on-distribution examples):

| Goal | Examples |
|------|----------|
| Style / tone / format transfer | 200–1,000 |
| New narrow task (classification, extraction, fixed schema) | 1,000–10,000 |
| Broad instruction-following | 10,000–100,000 |
| Preference alignment (DPO/ORPO) | 1,000–20,000 pairs |

More clean data helps; more noisy data hurts. When unsure, start small, evaluate, then scale the
data before scaling epochs. 500 great examples > 50k mediocre ones.

## Train/eval split

Always hold out an eval set the model never trains on (5–10%). Track eval loss per epoch to find the
overfit elbow. For task metrics, keep a *separate* held-out test set you look at rarely, so you don't
overfit to the eval set via hyperparameter tuning.

```python
split = ds.train_test_split(test_size=0.05, seed=42)
train_ds, eval_ds = split["train"], split["test"]
```

## Validation script

Run this before every training job. It checks schema, roles, empties, dupes, and token lengths.

```python
# validate_dataset.py
import json, sys, hashlib
from collections import Counter
from transformers import AutoTokenizer

PATH = sys.argv[1] if len(sys.argv) > 1 else "train.jsonl"
MODEL = sys.argv[2] if len(sys.argv) > 2 else "Qwen/Qwen2.5-3B-Instruct"
tok = AutoTokenizer.from_pretrained(MODEL)

rows, seen, dupes, bad, lengths, role_counts = 0, set(), 0, 0, [], Counter()
with open(PATH) as f:
    for i, line in enumerate(f):
        rows += 1
        try:
            ex = json.loads(line)
            msgs = ex["messages"]
            assert isinstance(msgs, list) and len(msgs) >= 2
            assert msgs[-1]["role"] == "assistant" and msgs[-1]["content"].strip()
            for m in msgs:
                assert m["role"] in {"system", "user", "assistant"}
                role_counts[m["role"]] += 1
            rendered = tok.apply_chat_template(msgs, tokenize=False)
            h = hashlib.md5(rendered.strip().lower().encode()).hexdigest()
            if h in seen: dupes += 1
            seen.add(h)
            lengths.append(len(tok(rendered)["input_ids"]))
        except Exception as e:
            bad += 1
            if bad <= 5: print(f"  bad row {i}: {e}")

lengths.sort()
p = lambda q: lengths[int(len(lengths) * q)] if lengths else 0
print(f"rows={rows} bad={bad} exact_dupes={dupes} roles={dict(role_counts)}")
print(f"token len: min={lengths[0]} p50={p(.5)} p95={p(.95)} max={lengths[-1]}")
print("→ set SFTConfig(max_length=) at/above p95 to avoid truncating answers")
if bad: print("FIX bad rows before training."); 
if dupes: print("Consider deduping; check eval set for leakage.")
```

Run: `python validate_dataset.py train.jsonl Qwen/Qwen2.5-3B-Instruct`
