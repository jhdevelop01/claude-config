# transformers — Loading & Inference Deep Dive

Everything past the SKILL.md quick path: how loading kwargs actually behave, generation control,
embeddings, multimodal, memory sizing, and saving. All grounded in transformers ≥4.46 / v5.

## Table of contents
- [Auto classes — what maps to what](#auto-classes--what-maps-to-what)
- [from_pretrained kwargs that matter](#from_pretrained-kwargs-that-matter)
- [dtype and device placement](#dtype-and-device-placement)
- [Quantized loading](#quantized-loading)
- [Generation — decoding parameters](#generation--decoding-parameters)
- [Streaming tokens](#streaming-tokens)
- [Batched generation](#batched-generation)
- [Embeddings / feature extraction](#embeddings--feature-extraction)
- [Multimodal with AutoProcessor](#multimodal-with-autoprocessor)
- [Memory sizing](#memory-sizing)
- [Saving locally](#saving-locally)

## Auto classes — what maps to what

`Auto*` reads `config.json` (`architectures` field) and instantiates the correct concrete class.
Pick the Auto class by **task head**, not by model family:

| Task | Auto class |
|---|---|
| Text generation (decoder LLM) | `AutoModelForCausalLM` |
| Masked LM (BERT-style fill) | `AutoModelForMaskedLM` |
| Sequence classification | `AutoModelForSequenceClassification` |
| Token classification (NER) | `AutoModelForTokenClassification` |
| Seq2seq (T5/BART translate/summarize) | `AutoModelForSeq2SeqLM` |
| Raw encoder (embeddings) | `AutoModel` |
| Vision-language / multimodal | `AutoModelForImageTextToText` or model-specific `*ForConditionalGeneration` |

Tokenizer/processor: `AutoTokenizer` (text), `AutoProcessor` (multimodal — wraps tokenizer + image/audio
processor), `AutoImageProcessor`, `AutoFeatureExtractor`.

## from_pretrained kwargs that matter

```python
model = AutoModelForCausalLM.from_pretrained(
    model_id,
    dtype=torch.bfloat16,          # weight dtype (v5 name; v4 used torch_dtype)
    device_map="auto",             # placement (needs accelerate)
    attn_implementation="sdpa",    # "sdpa" (default, fast), "flash_attention_2" (needs flash-attn), "eager" (debug)
    trust_remote_code=False,       # True only for repos shipping custom modeling code you trust
    revision="main",               # pin a commit/branch/tag for reproducibility
    low_cpu_mem_usage=True,        # stream weights to device without a full CPU copy (default True in v5)
    cache_dir="/data/hf",          # override ~/.cache/huggingface
)
```

- `attn_implementation="flash_attention_2"` needs the `flash-attn` package + Ampere+; big speed/memory
  win on long sequences. `"sdpa"` (PyTorch built-in) is the safe default.
- `trust_remote_code=True` executes Python from the repo — only for repos you audit.
- Pin `revision=` in production so a repo update can't silently change behavior.

## dtype and device placement

- `dtype=torch.bfloat16` — default choice on Ampere (A100/30xx/40xx) and newer. bf16 has fp32's
  exponent range, so no loss scaling needed.
- `dtype=torch.float16` — older GPUs (T4/V100) without bf16. Watch for overflow in long generations.
- `dtype="auto"` — use the dtype stored in the checkpoint (respects a model saved in bf16).
- `dtype=torch.float32` — CPU inference or debugging numerics. 2x the memory.

Placement options:

```python
device_map="auto"        # shard across all visible GPUs, offload overflow to CPU/disk
device_map="cuda"        # whole model on GPU 0 (simplest for a model that fits)
device_map={"": 0}       # explicit single GPU
# or no device_map, then: model.to("cuda")   # classic, fine for single fitting model
```

`device_map="auto"` is for **models bigger than one GPU**; it adds offload overhead, so skip it when
the model fits. After loading with a device_map, move inputs to `model.device` (the input embedding's
device) — the library handles cross-device forward passes.

## Quantized loading

4-bit (QLoRA-style) to fit ~8B in ~6 GB or ~70B in ~40 GB. v5 requires `quantization_config=`:

```python
from transformers import BitsAndBytesConfig
bnb = BitsAndBytesConfig(
    load_in_4bit=True,
    bnb_4bit_quant_type="nf4",              # "nf4" (best) or "fp4"
    bnb_4bit_compute_dtype=torch.bfloat16,  # matmuls run in this dtype
    bnb_4bit_use_double_quant=True,         # quantize the quant constants too (~0.4 GB saved on 7B)
)
model = AutoModelForCausalLM.from_pretrained(model_id, quantization_config=bnb, device_map="auto")

# 8-bit is simpler, higher quality, ~2x the memory of 4-bit:
bnb8 = BitsAndBytesConfig(load_in_8bit=True)
```

bitsandbytes quantizes at load time (CPU→GPU). For pre-quantized checkpoints (GPTQ/AWQ/FP8) the config
is already in the repo — just load normally. Deep quantization theory/tradeoffs → `quantization-tokenization`
and `llm-inference-serving`.

## Generation — decoding parameters

```python
out = model.generate(
    **inputs,
    max_new_tokens=256,        # cap OUTPUT length (not total); the knob that bounds latency/memory
    do_sample=True,            # False = greedy/deterministic; True = sample
    temperature=0.7,           # <1 sharper, >1 more random (only with do_sample)
    top_p=0.9,                 # nucleus sampling
    top_k=50,
    repetition_penalty=1.1,    # >1 discourages loops
    num_beams=1,               # >1 = beam search (better for translation/summary, slower, no sampling)
    eos_token_id=tokenizer.eos_token_id,
    pad_token_id=tokenizer.eos_token_id,   # silence the "no pad token" warning
)
```

- **Deterministic output**: `do_sample=False` (greedy) or set `transformers.set_seed(42)` before a
  sampled call.
- `max_new_tokens` bounds generation; `max_length` bounds prompt+output (easy to mis-set — prefer
  `max_new_tokens`).
- Reuse a `GenerationConfig` object or pass a `generation_config=` to keep calls tidy.

## Streaming tokens

Print tokens as they're produced (CLI/UX) with `TextStreamer`, or feed a queue with `TextIteratorStreamer`:

```python
from transformers import TextIteratorStreamer
from threading import Thread

streamer = TextIteratorStreamer(tokenizer, skip_prompt=True, skip_special_tokens=True)
thread = Thread(target=model.generate, kwargs=dict(**inputs, max_new_tokens=256, streamer=streamer))
thread.start()
for token in streamer:      # yields text chunks as generated
    print(token, end="", flush=True)
```

For real serving-grade streaming (SSE, continuous batching), don't hand-roll this — use
`llm-inference-serving` (vLLM/TGI).

## Batched generation

Left-pad for decoder models so all sequences end at the same position:

```python
tokenizer.padding_side = "left"
tokenizer.pad_token = tokenizer.pad_token or tokenizer.eos_token
batch = tokenizer(["Q1?", "A longer question 2?"], return_tensors="pt", padding=True).to(model.device)
out = model.generate(**batch, max_new_tokens=64)
for row in out:
    print(tokenizer.decode(row, skip_special_tokens=True))
```

Throughput note: naive batching in `transformers` is far slower than a real inference server. For >a
handful of concurrent requests, use vLLM (`llm-inference-serving`).

## Embeddings / feature extraction

For sentence embeddings prefer `sentence-transformers`; with raw transformers, mean-pool the last hidden
state over the attention mask:

```python
import torch, torch.nn.functional as F
from transformers import AutoModel, AutoTokenizer
tok = AutoTokenizer.from_pretrained("sentence-transformers/all-MiniLM-L6-v2")
enc = AutoModel.from_pretrained("sentence-transformers/all-MiniLM-L6-v2")
b = tok(["hello world", "goodbye"], padding=True, truncation=True, return_tensors="pt")
with torch.no_grad(): out = enc(**b)
mask = b["attention_mask"].unsqueeze(-1).float()
emb = (out.last_hidden_state * mask).sum(1) / mask.sum(1)   # mean pooling
emb = F.normalize(emb, dim=1)                               # cosine-ready
```

Embeddings for retrieval pipelines → `rag-engineering`.

## Multimodal with AutoProcessor

Vision-language models take a content-list message and an `AutoProcessor` (tokenizer + image processor):

```python
from transformers import AutoModelForImageTextToText, AutoProcessor
proc = AutoProcessor.from_pretrained(model_id)
messages = [{"role": "user", "content": [
    {"type": "image", "url": "https://.../cat.jpg"},
    {"type": "text", "text": "What is this?"}]}]
inputs = proc.apply_chat_template(messages, add_generation_prompt=True, tokenize=True,
                                  return_dict=True, return_tensors="pt").to(model.device)
out = model.generate(**inputs, max_new_tokens=64)
print(proc.decode(out[0][inputs["input_ids"].shape[1]:], skip_special_tokens=True))
```

## Memory sizing

Rough VRAM to **load** (weights only), add ~1–3 GB for CUDA context + activations, and KV cache
grows with batch × sequence length:

| dtype | bytes/param | 3B | 8B | 70B |
|---|:--:|:--:|:--:|:--:|
| fp32 | 4 | 12 GB | 32 GB | 280 GB |
| bf16/fp16 | 2 | 6 GB | 16 GB | 140 GB |
| 8-bit | 1 | 3 GB | 8 GB | 70 GB |
| 4-bit | 0.5 | 1.5 GB | 4 GB | 35 GB |

Rule: **params × bytes/param + ~20% overhead**. If it doesn't fit, quantize or add `device_map="auto"`
to offload (slow) to CPU/disk.

## Saving locally

```python
model.save_pretrained("out-model")      # writes model.safetensors + config.json
tokenizer.save_pretrained("out-model")  # tokenizer.json + config — save BOTH together, always
# reload: AutoModelForCausalLM.from_pretrained("out-model")
```

`save_pretrained` writes safetensors by default. Always save the tokenizer alongside the model — a
model without its tokenizer is unusable and a common publishing bug.
