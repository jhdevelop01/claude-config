---
name: huggingface-model-data
description: Load and run open models with HuggingFace transformers (AutoModel/AutoTokenizer, dtype/device_map, safetensors, generate, pipeline), wrangle data with the datasets library (load/map/filter/streaming, format conversion, push_to_hub), apply chat templates, write a Model Card, and push models/datasets to the Hub (push_to_hub, repo management, gated/private). Use when loading or doing inference with a HF model, downloading/processing a HF dataset, converting dataset formats, writing a model card, or publishing to the Hub. Triggers on transformers, datasets, model card, hub, tokenizer, AutoModel, from_pretrained, load_dataset, push_to_hub, safetensors, chat template. Not for training/adapters (→ llm-fine-tuning), multi-GPU training (→ distributed-llm-training), production serving/throughput (→ llm-inference-serving), or deep tokenizer/quantization/chunking (→ quantization-tokenization).
---

# Hugging Face — Model Loading, Inference, Datasets & Hub

The plumbing layer under every HF workflow: **pull a model or dataset, run it, publish it.**
This skill covers loading + inference with `transformers`, data wrangling with `datasets`,
chat templates, Model Cards, and pushing to the Hub. It does NOT train — see the handoffs below.

## Route first — is this even the right skill?

| You want to… | Go to |
|---|---|
| Load a model and generate text / embeddings | **here** (Load & infer) |
| Download, map, filter, stream, or convert a dataset | **here** (datasets) |
| Write a Model Card / push a model or dataset to the Hub | **here** (Hub) |
| Fine-tune / train a LoRA adapter (SFT, DPO) | `llm-fine-tuning` |
| Train across multiple GPUs/nodes (FSDP, DeepSpeed) | `distributed-llm-training` |
| Serve for throughput/latency (vLLM, TGI, batching) | `llm-inference-serving` |
| Build/train a tokenizer, quantize, or chunk long text | `quantization-tokenization` |

If the task is "make a trained model fast in production," stop — that's `llm-inference-serving`.
`transformers.generate()` is for prototyping and batch jobs, not a serving stack.

## Install

```bash
pip install "transformers>=4.46" "datasets>=3.0" "huggingface_hub>=0.34" torch
pip install accelerate                 # needed for device_map="auto"
pip install bitsandbytes               # only if you 4-bit/8-bit quantize on load
hf auth login                          # new CLI (replaces `huggingface-cli login`); pastes a token
```

`hf` is the current CLI; `huggingface-cli` still works but is deprecated. Auth also reads the
`HF_TOKEN` env var — prefer that in CI over an interactive login.

## Load a model and run inference (the 90% path)

Use `AutoModelForCausalLM` + `AutoTokenizer` — the `Auto*` classes read the repo's `config.json`
and pick the right architecture, so the same code works across Llama/Qwen/Mistral/etc.

```python
import torch
from transformers import AutoModelForCausalLM, AutoTokenizer

model_id = "Qwen/Qwen2.5-3B-Instruct"

tokenizer = AutoTokenizer.from_pretrained(model_id)
model = AutoModelForCausalLM.from_pretrained(
    model_id,
    dtype=torch.bfloat16,     # transformers v5 arg; was `torch_dtype=` in v4 (still aliased)
    device_map="auto",        # shard across visible GPUs / CPU-offload; needs `accelerate`
)

messages = [{"role": "user", "content": "Explain KV cache in one sentence."}]
# Instruction models NEED their chat template — raw strings give garbage. add_generation_prompt
# appends the assistant-turn header so the model continues instead of predicting your next line.
inputs = tokenizer.apply_chat_template(
    messages, add_generation_prompt=True, return_dict=True, return_tensors="pt"
).to(model.device)

with torch.no_grad():
    out = model.generate(**inputs, max_new_tokens=128, do_sample=True, temperature=0.7)

# Slice off the prompt tokens so you decode only what the model added.
gen = out[0, inputs["input_ids"].shape[1]:]
print(tokenizer.decode(gen, skip_special_tokens=True))
```

**Why these choices**

- `dtype=torch.bfloat16` halves memory vs fp32 and is numerically safe on Ampere+ GPUs. Use
  `torch.float16` only on older cards without bf16; use `"auto"` to honor the checkpoint's saved dtype.
- `device_map="auto"` places layers for you. Single small GPU? `device_map="cuda"` (or `.to("cuda")`)
  is simpler and avoids offload overhead. CPU-only? drop `device_map` and expect it to be slow.
- **safetensors** is the default weight format on load/save — zero-copy, no arbitrary-code pickle risk.
  Only pass `use_safetensors=False` for an old repo that ships `.bin` only.
- Always slice `out[0, input_len:]` before decoding, or you'll re-print the prompt.

**Fastest prototype** — `pipeline` hides tokenizer/template/decode when you don't need control:

```python
from transformers import pipeline
pipe = pipeline("text-generation", model=model_id, dtype="auto", device_map="auto")
print(pipe(messages, max_new_tokens=128)[0]["generated_text"][-1]["content"])
```

Load quantized to fit a big model on a small GPU (needs `bitsandbytes`; pass quantization via
`quantization_config=` — the bare `load_in_4bit=` kwarg is deprecated/unsupported in v5):

```python
from transformers import BitsAndBytesConfig
bnb = BitsAndBytesConfig(load_in_4bit=True, bnb_4bit_quant_type="nf4",
                         bnb_4bit_compute_dtype=torch.bfloat16, bnb_4bit_use_double_quant=True)
model = AutoModelForCausalLM.from_pretrained(model_id, quantization_config=bnb, device_map="auto")
```

Embeddings, batching, streaming output, `AutoProcessor` for vision-language, and memory math:
**[references/transformers.md](references/transformers.md)**.

## Datasets — load, transform, stream

`load_dataset` pulls from the Hub (or local files) and returns a `DatasetDict` (arrow-backed,
memory-mapped — a 100 GB dataset does not load into RAM).

```python
from datasets import load_dataset

ds = load_dataset("imdb")                          # DatasetDict: train/test
ds = load_dataset("imdb", split="train[:1%]")      # slice syntax to sample quickly
ds = load_dataset("json", data_files="local.jsonl")  # local files: json/csv/parquet/text

# map = transform (batched is 10-100x faster); filter = keep rows; both are lazy on caches.
def add_len(batch): return {"n_words": [len(t.split()) for t in batch["text"]]}
ds = ds.map(add_len, batched=True)
ds = ds.filter(lambda ex: ex["n_words"] > 20)

small = ds["train"].shuffle(seed=42).select(range(1000))   # deterministic subsample
parts = ds["train"].train_test_split(test_size=0.1, seed=42)  # make an eval split
```

**Streaming** — for datasets too big to download, set `streaming=True` to get an
`IterableDataset` that fetches shards on the fly. `map`/`filter` become lazy; iterate to pull:

```python
stream = load_dataset("HuggingFaceFW/fineweb", split="train", streaming=True)
stream = stream.filter(lambda ex: ex["text"].startswith("San Francisco")).map(add_len)
first = next(iter(stream))          # nothing is materialized until you iterate
```

**Format conversion** — `with_format` swaps the output type without copying columns:

```python
ds = ds.with_format("torch")        # __getitem__ returns tensors — feed a DataLoader directly
ds = ds.with_format("pandas"); df = ds[:]      # or ds.to_pandas() for the whole split
# also: "numpy", "tf", "jax"; ds.to_parquet("out.parquet") to write.
```

`Dataset.from_dict` / `from_pandas` / `from_generator` to build one from memory, plus
`cast_column`, `Audio`/`Image` features, and dedup patterns:
**[references/datasets.md](references/datasets.md)**.

## Chat templates & tokenizers (basics)

The tokenizer carries the model's **chat template** (a Jinja string in `tokenizer_config.json`).
`apply_chat_template` renders `messages` into the exact special-token layout that model was trained
on. Mismatched formatting is the #1 cause of "the instruct model outputs nonsense."

```python
# Inspect what the template actually produces (debug wrong-output bugs by eyeballing this):
print(tokenizer.apply_chat_template(messages, add_generation_prompt=True, tokenize=False))
# Tool-calling / multimodal models accept a `tools=` or content-list; see the model card.
```

- `add_generation_prompt=True` for **inference** (you want the model to reply).
- `add_generation_prompt=False` when **formatting training data** (the assistant turn is already there).
- Set `tokenizer.pad_token = tokenizer.eos_token` if padding errors on a model with no pad token.

Building a tokenizer from scratch, BPE/Unigram internals, special-token surgery, and chunking long
documents are **out of scope here** — hand off to **`quantization-tokenization`**.

## Model Card + push to the Hub

A **Model Card** is the `README.md` at the repo root with a YAML metadata header (license, language,
base_model, tags, metrics). It drives Hub discovery and the license banner — never push without one.

```python
from huggingface_hub import ModelCard, ModelCardData

card = ModelCard.from_template(
    ModelCardData(license="apache-2.0", language="en",
                  base_model="Qwen/Qwen2.5-3B-Instruct", tags=["text-generation"]),
    model_description="Qwen2.5-3B SFT'd for terse SQL generation.",
    developers="Your Team",
)
card.save("out-model/README.md")     # or card.push_to_hub("user/repo")
```

Push a model + tokenizer (creates the repo, uploads safetensors + config + card in one commit):

```python
model.push_to_hub("user/my-model", private=True)       # private until you flip it public
tokenizer.push_to_hub("user/my-model")
ds.push_to_hub("user/my-dataset")                       # datasets have their own push_to_hub
```

- **private vs gated**: `private=True` = only you/org can see it. **Gated** = public listing but
  users must accept terms / request access — set that in repo Settings on the website, not via kwarg.
- For non-`push_to_hub` artifacts (adapters, GGUF, arbitrary files) use `HfApi().upload_folder(...)`
  after `create_repo(repo_id, exist_ok=True)` — one atomic commit.
- Download the other way with `snapshot_download(repo_id)` or `hf_hub_download(repo_id, filename)`.

Full card templates with eval tables, `HfApi` repo management (branches, PRs, delete), and CI upload
patterns: **[references/hub-and-modelcard.md](references/hub-and-modelcard.md)**.

## Common failure modes

- **Instruct model outputs gibberish / ignores the prompt** → you skipped `apply_chat_template`, or
  used `add_generation_prompt=False` at inference. Print the templated string and check.
- **Output re-prints the prompt** → you decoded `out[0]` instead of slicing off `input_ids.shape[1]`.
- **CUDA OOM on load** → drop to `dtype=torch.bfloat16`, add `device_map="auto"`, or 4-bit quantize.
  Still OOM at generate time? lower `max_new_tokens` / batch size (KV cache grows with both).
- **`torch_dtype` deprecation warning / bare `load_in_4bit=` rejected** → transformers v5: use
  `dtype=` and pass quantization via `quantization_config=BitsAndBytesConfig(...)`.
- **`load_dataset` eats all RAM** → it shouldn't (arrow is memory-mapped); if it does you likely
  called `.to_pandas()` or indexed `ds[:]` on a huge split. Use `streaming=True` or slice.
- **`map` is slow** → pass `batched=True` (and `num_proc=N` for CPU-bound Python), not row-by-row.
- **401 / gated repo on load** → `hf auth login` (or set `HF_TOKEN`) and accept the model's terms
  on its Hub page first.
- **push_to_hub silently public** → pass `private=True` at create time; changing later needs a
  Settings toggle.

## References

- **[references/transformers.md](references/transformers.md)** — model/tokenizer loading deep dive, dtype/device_map/quantization, generation params & streaming, embeddings, `AutoProcessor`, memory sizing, `save_pretrained`.
- **[references/datasets.md](references/datasets.md)** — `load_dataset` sources, `map`/`filter`/`batched`/`num_proc`, streaming, `with_format`, building from memory, features/casting, dedup, writing Parquet.
- **[references/hub-and-modelcard.md](references/hub-and-modelcard.md)** — Model Card structure + YAML metadata + templates, `push_to_hub`, `HfApi` (create_repo/upload_folder/branches/PRs), private vs gated, `snapshot_download`, CI auth.

## Resources

- transformers: https://github.com/huggingface/transformers · datasets: https://github.com/huggingface/datasets
- huggingface_hub: https://github.com/huggingface/huggingface_hub · Hub docs: https://huggingface.co/docs/hub
- Model Card spec: https://huggingface.co/docs/hub/model-cards
