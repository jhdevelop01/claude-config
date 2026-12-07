# Tokenization & Chat Templates

Everything between raw text and token ids: which tokenizer algorithm, when to train your own, special-token hazards, and the chat-template mechanics that decide whether a fine-tune works at all. Facts cross-checked against HuggingFace `transformers` chat-templating docs and the `tokenizers` library.

## Table of contents

1. Pick vs train — the default
2. The four algorithms compared
3. Training a tokenizer (when you must)
4. Special tokens & the embedding-resize trap
5. Padding side & truncation
6. `apply_chat_template` — the API in full
7. Authoring a Jinja chat template
8. Prompt masking / completion-only loss
9. Train ↔ inference alignment checklist
10. Debugging a broken format

---

## 1. Pick vs train — the default

**Fine-tuning an existing model → use its tokenizer, full stop.** `AutoTokenizer.from_pretrained(model_id)` loads the exact vocab, merges, special tokens, and chat template the weights were trained with. Swapping tokenizers invalidates the learned embedding↔token mapping — the model's vocab embeddings are keyed to *those* ids.

Train your own only when: pretraining from scratch, a new language/script the base vocab tokenizes into single bytes (huge sequences, wasted context), or a specialized domain (code, protein sequences, DNA) where a purpose-built vocab meaningfully shortens sequences.

## 2. The four algorithms compared

| Property | BPE | WordPiece | Unigram | SentencePiece |
|----------|-----|-----------|---------|---------------|
| Type | subword merge | subword merge | subword prune | *framework* (wraps BPE/Unigram) |
| Direction | bottom-up (merge pairs) | bottom-up (merge by likelihood) | top-down (prune from big vocab) | either |
| Merge criterion | most frequent adjacent pair | pair that most raises corpus likelihood | token whose removal least hurts LM likelihood | — |
| Continuation mark | none (byte-level) or `</w>` | `##suffix` | none | `▁` marks a *preceding space* |
| Handles raw bytes / no pretokenize | byte-level BPE: yes | no (needs whitespace pretok) | — | yes — treats input as raw stream, reversible |
| OOV | impossible (byte fallback) | `[UNK]` possible | `<unk>` possible | impossible (byte fallback option) |
| Used by | GPT-2/3/4, Llama, Mistral, Falcon | BERT, DistilBERT, ELECTRA | T5, ALBERT, XLNet, mBART | Llama, T5, Gemma, NLLB |

Mental models:
- **BPE** — greedily merge the most frequent adjacent symbol pair, repeat to target vocab size. *Byte-level* BPE (GPT-2 onward) starts from 256 bytes so anything is representable — no OOV ever.
- **WordPiece** — like BPE but picks the merge that maximizes training-corpus likelihood, not raw frequency. `playing` → `play`, `##ing`.
- **Unigram** — start with a huge candidate vocab, iteratively drop the tokens whose removal least reduces a unigram LM's likelihood, until target size. Tokenization is then probabilistic (can sample segmentations — useful for regularization).
- **SentencePiece** — not an algorithm but a *framework* that runs BPE or Unigram directly on raw Unicode (spaces become `▁`), so it's language-agnostic and losslessly reversible (`decode(encode(x)) == x`). This is why Llama/Gemma tokenizers round-trip whitespace perfectly.

Why this matters in practice: the algorithm determines how your domain text fragments. Code and non-English text tokenize into *many more* tokens under an English-tuned BPE vocab — that's real context budget and real cost. Measure `len(tokenizer(text).input_ids)` on representative samples before assuming a model's context window fits your documents.

## 3. Training a tokenizer (when you must)

Fast path — train a new BPE tokenizer from an existing one's structure (keeps normalization/pretokenization sane):

```python
from transformers import AutoTokenizer
base = AutoTokenizer.from_pretrained("gpt2")
def corpus():
    for i in range(0, len(dataset), 1000):
        yield dataset[i:i+1000]["text"]
new_tok = base.train_new_from_iterator(corpus(), vocab_size=32000)
new_tok.save_pretrained("./my-tokenizer")
```

Raw `tokenizers` library for full control (byte-level BPE):

```python
from tokenizers import Tokenizer, models, trainers, pre_tokenizers, decoders
tok = Tokenizer(models.BPE(unk_token="<unk>"))
tok.pre_tokenizer = pre_tokenizers.ByteLevel(add_prefix_space=False)
tok.decoder = decoders.ByteLevel()
trainer = trainers.BpeTrainer(
    vocab_size=32000,
    special_tokens=["<unk>", "<s>", "</s>", "<pad>"],
)
tok.train_from_iterator(corpus(), trainer=trainer)
tok.save("tokenizer.json")
```

Choosing vocab size: bigger vocab = shorter sequences but a larger embedding/output matrix (more params, slower softmax) and more rare tokens seen too little to learn well. 32k–128k is the common band for general LMs; go larger only for multilingual coverage.

## 4. Special tokens & the embedding-resize trap

Special tokens (`bos`, `eos`, `pad`, `unk`, plus custom role/tool markers) get reserved ids and are excluded from normal merging. The trap: **adding tokens grows the vocab, but the model's embedding matrix is still the old size.**

```python
tokenizer.add_special_tokens({"additional_special_tokens": ["<tool_call>", "<tool_result>"]})
model.resize_token_embeddings(len(tokenizer))   # MANDATORY — else index-out-of-range or garbage
# New rows are randomly initialized; they need training/fine-tuning to mean anything.
```

Common footguns:
- **Missing `pad_token`.** Many decoder-only models ship without one. Set `tokenizer.pad_token = tokenizer.eos_token` (and be aware loss must mask pads). Don't invent a new pad id without resizing embeddings.
- **Double BOS.** If your chat template already emits `<s>`/`<bos>` and you *also* call the tokenizer with `add_special_tokens=True`, you get two. When templating, the template owns the special tokens — pass the string through with `add_special_tokens=False` if you tokenize separately.
- **Missing EOS in training targets** → the model never learns to stop, and rambles at inference. Ensure the template appends `eos_token` after the assistant turn.

## 5. Padding side & truncation

- **`tokenizer.padding_side`** — for **decoder-only generation, pad LEFT.** Right-padding puts pad tokens after the prompt, shifting the position where generation continues and corrupting output. For *training* with a proper attention mask, right-padding is fine (and conventional). Set explicitly: `tokenizer.padding_side = "left"` before batch generation.
- **`truncation_side`** — default `"right"` drops the *end*. For chat, the end often holds the most recent (most relevant) turn and the generation prompt, so consider `truncation_side="left"` to drop old history instead. Never silently truncate away the assistant-turn opener.
- **Truncation policy** — `tokenizer(text, truncation=True, max_length=N)`. Prefer truncating the *input document*, not the instruction/template scaffolding. For multi-turn data, drop whole old turns rather than chopping mid-turn.

## 6. `apply_chat_template` — the API in full

```python
ids = tokenizer.apply_chat_template(
    messages,                    # [{"role": "system"|"user"|"assistant"|"tool", "content": ...}]
    tokenize=True,               # False → return the formatted string (inspect / feed elsewhere)
    add_generation_prompt=True,  # True at INFERENCE, False at TRAINING (see below)
    return_tensors="pt",         # only when tokenize=True
    return_dict=True,            # get attention_mask too
    tools=[...],                 # optional: tool/function schemas, if the template supports them
    documents=[...],             # optional: RAG docs, for templates with a documents loop
)
```

The pivotal flag — **`add_generation_prompt`**:
- **Inference:** `True`. The template appends the assistant-turn opener (e.g. `<|im_start|>assistant\n`) so the model knows to speak next. Without it the model may continue the *user* turn.
- **Training:** `False`. The assistant reply is already in `messages`; adding the opener would duplicate it and misalign the labels you compute over the sequence.

Multi-turn tool use: pass `tools=` and include `{"role": "tool", "content": ...}` messages; the template renders them into the model's expected tool-call format. If the template ignores `tools`, that model wasn't trained for native tool calling — don't fake it.

## 7. Authoring a Jinja chat template

A chat template is a Jinja2 string on `tokenizer.chat_template`. Minimal example:

```jinja
{%- for message in messages %}
    {{- '<|' + message['role'] + '|>\n' + message['content'] + eos_token + '\n' }}
{%- endfor %}
{%- if add_generation_prompt %}
    {{- '<|assistant|>\n' }}
{%- endif %}
```

Rules that keep templates correct:
- **`{%- -%}` whitespace control** — Jinja is whitespace-sensitive and so is the model. Use `-` to strip newlines the template structure introduces but the format doesn't want. Verify by decoding, not by reading.
- **`add_generation_prompt` branch is required** for any template used at inference.
- **`{% generation %}...{% endgeneration %}`** — wrap the assistant content in these tags if you want TRL/`return_assistant_tokens_mask` to know which tokens are the completion (enables `assistant_only_loss`).
- Set and persist:
  ```python
  tokenizer.chat_template = open("template.jinja").read()
  tokenizer.save_pretrained("./model")   # writes chat_template into tokenizer_config
  ```
- **Don't invent a format.** If you're fine-tuning a base model with no chat template, adopt an established one (ChatML: `<|im_start|>role\n...<|im_end|>`) consistently for both training and inference rather than a bespoke one.

## 8. Prompt masking / completion-only loss

You almost never want gradient on the *user*/system tokens — only on the assistant's reply. Otherwise the model learns to generate user turns and instructions.

- **TRL, template-aware:** `SFTConfig(assistant_only_loss=True)` — requires the chat template to mark assistant spans with `{% generation %}` tags (§7). Cleanest for multi-turn.
- **TRL, completion-only collator:** `DataCollatorForCompletionOnlyLM(response_template="<|assistant|>\n", tokenizer=tokenizer)` — masks everything before the response marker. Works when a single unambiguous marker precedes each completion.
- **Manual:** build `labels` = input_ids with prompt positions set to `-100` (the ignore index for cross-entropy). Verify the boundary lands exactly at the assistant opener by decoding the unmasked span.

Failure signature: train on the full sequence unmasked and the fine-tune starts *asking itself questions* or echoing the system prompt — that's loss on prompt tokens.

## 9. Train ↔ inference alignment checklist

The single most common fine-tuning failure is train/inference format drift. Enforce:

- [ ] Same tokenizer object saved with the model and loaded at inference.
- [ ] Same chat template at both times (persist it into the checkpoint — §7).
- [ ] Training used `add_generation_prompt=False`; inference uses `True`.
- [ ] EOS token present after each assistant turn in training data (so the model learns to stop).
- [ ] No double BOS (template owns special tokens; don't also add them at tokenize time).
- [ ] Loss masked to completion only (§8).
- [ ] `padding_side="left"` for generation.

## 10. Debugging a broken format

When a fine-tune "ignores instructions," won't stop, or emits stray markers, run this before touching hyperparameters:

```python
# 1. See exactly what the model receives
ids = tokenizer.apply_chat_template(messages, tokenize=True, add_generation_prompt=True)
print(repr(tokenizer.decode(ids)))          # eyeball special tokens, BOS/EOS, role markers

# 2. Confirm tokenizer matches checkpoint
print(tokenizer.name_or_path, len(tokenizer))
print(model.get_input_embeddings().weight.shape[0])   # must be >= len(tokenizer)

# 3. Round-trip a sample
t = "특수문자 and code: def f(x): return x"
assert tokenizer.decode(tokenizer(t, add_special_tokens=False).input_ids) == t  # SentencePiece should pass
```

Symptom → cause:
- **Won't stop generating** → missing EOS in training targets, or wrong/missing eos in template.
- **Repeats or continues the user turn** → `add_generation_prompt=False` at inference, or wrong assistant marker.
- **Stray `##`, `▁`, or double `<s>`** → tokenizer/template mismatch or double special-token addition.
- **Garbled non-English / code** → wrong tokenizer for the checkpoint, or you swapped tokenizers.
