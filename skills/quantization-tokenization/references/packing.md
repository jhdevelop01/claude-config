# Sequence Packing, Padding & Masking

Efficient batching for training: pack short examples together so the GPU isn't grinding on padding, without letting examples contaminate each other. Facts cross-checked against HuggingFace TRL `SFTConfig`/`SFTTrainer` docs and the packing-strategy changes (`bfd` default).

## Table of contents

1. Why padding wastes money
2. Packing vs padding — the decision
3. Packing strategies: `bfd` vs `wrapped` (and the contamination bug)
4. Attention masks & position ids
5. Dynamic padding (no packing)
6. Truncation policy
7. Worked TRL configs
8. Verifying packing didn't corrupt anything

---

## 1. Why padding wastes money

Batches must be rectangular, so every sequence is padded to the batch's longest. If your median example is 200 tokens but one is 4000, the whole batch pads to 4000 — the model does ~20× the FLOPs of useful work on pad tokens (masked out of loss, but still computed). On a dataset of mostly-short instruction pairs this dominates the training bill.

Two fixes: **dynamic padding** (pad to the batch max, not a global max — cheap, always correct) and **packing** (concatenate examples so there's almost no padding — bigger win, needs care).

## 2. Packing vs padding — the decision

| Situation | Do this |
|-----------|---------|
| Examples vary a lot, many ≪ `max_length` | **Pack** (`packing=True`) — biggest throughput win |
| Examples roughly uniform length near `max_length` | **Don't pack** — little to gain; dynamic-pad |
| Small dataset, correctness paramount, debugging | **Don't pack** first — packing adds a variable; add it once the run is known-good |
| Pretraining on a long corpus | **Pack** — boundaries don't carry meaning; even `wrapped` is fine |

Rule: packing pays off in proportion to how much shorter your examples are than `max_length`. If padding is already <10% of tokens, skip it.

## 3. Packing strategies: `bfd` vs `wrapped` (and the contamination bug)

The core hazard: pack examples A and B into one sequence and, unless you intervene, self-attention lets B's tokens attend to A's. B is now trained on irrelevant context — **silent loss corruption, no error, degraded model.**

**`packing_strategy="bfd"` (best-fit-decreasing) — the modern default. Use this.**
- Bin-packs *whole* examples into `max_length` blocks (sorts by length, best-fit) to minimize padding.
- With a flash-attention path it keeps **per-example position ids** and **blocks cross-boundary attention**, so packed examples don't see each other. This is what makes packing safe for instruction SFT.
- `packing_strategy="bfd_split"` additionally splits examples longer than `max_length` across blocks instead of discarding the overflow.

**`packing_strategy="wrapped"` — the old concatenate-then-chop. Avoid for SFT.**
- Concatenates the whole dataset into one stream and slices it into `max_length` chunks. Fast, near-zero padding.
- But it splits examples mid-sequence *and* (without position-aware masking) lets attention cross boundaries. Fine for pretraining where the corpus is one continuous stream anyway; wrong for instruction data where each example is a self-contained unit.

If you're on an older TRL where `packing=True` meant the wrapped behavior with a naive block-causal mask, either upgrade or verify a position-aware attention implementation (flash-attention-2 with the packed-sequence path) is active. The mask is the whole ballgame.

## 4. Attention masks & position ids

Two separate things people conflate:

- **Attention mask** (`attention_mask`, 1/0 per token) — tells the model which tokens are real vs padding. Pad tokens get 0 so they contribute nothing to attention or (via label masking) loss. Always pass it; `apply_chat_template(..., return_dict=True)` and the tokenizer produce it.
- **Position ids** — the index each token thinks it's at. In a *packed* sequence, each sub-example must restart at 0 (example B's first token is position 0, not position len(A)). If position ids run monotonically across the whole packed block, rotary/absolute position encodings place B far downstream and the model sees garbage. The `bfd` flash-attention path resets these per example; a naive packing does not.

For packing specifically, a plain 2-D attention mask is insufficient — you need a **block-diagonal (per-example) attention pattern** so each example attends only within itself. Flash-attention-2 implements this efficiently from cumulative sequence lengths; that's why packed training pairs with `attn_implementation="flash_attention_2"`.

## 5. Dynamic padding (no packing)

When not packing, never pad to a global constant. Use a collator that pads to the longest in each batch:

```python
from transformers import DataCollatorWithPadding
collator = DataCollatorWithPadding(tokenizer, pad_to_multiple_of=8)  # 8 → tensor-core friendly
# For causal LM label handling, use DataCollatorForLanguageModeling(mlm=False)
# or TRL's collator which also builds `labels` with pads set to -100.
```

`pad_to_multiple_of=8` (or 16) rounds sequence length up to a hardware-friendly multiple — small padding cost, real matmul speedup on tensor cores.

## 6. Truncation policy

Packing/padding decides batch shape; truncation decides what you *keep* when an example exceeds `max_length`:

- Set `max_length` to the real distribution, not the model's max context — training at 8k when 99% of examples are <1k wastes memory for nothing. Inspect the token-length histogram first.
- Truncate the *document/context*, preserve the instruction and the assistant target. Losing the target teaches nothing.
- For multi-turn, drop whole oldest turns (left-truncate the conversation) rather than chopping mid-turn and leaving a dangling role marker.
- `bfd_split` (or `packing_strategy` split variants) handles over-length examples by splitting rather than discarding — prefer it if long examples are common and you can't afford to drop them.

## 7. Worked TRL configs

```python
from trl import SFTConfig, SFTTrainer

# Packed instruction SFT — safe modern setup
args = SFTConfig(
    packing=True,
    packing_strategy="bfd",          # per-example masking, no contamination
    max_length=4096,
    assistant_only_loss=True,        # loss on completion only (needs {% generation %} in template)
    per_device_train_batch_size=1,   # each "example" is already a full packed block
    bf16=True,
)
trainer = SFTTrainer(model=model, args=args, train_dataset=ds,
                     processing_class=tokenizer)

# Not packing — dynamic padding, completion-only via collator
from trl import DataCollatorForCompletionOnlyLM
args = SFTConfig(packing=False, max_length=2048, per_device_train_batch_size=8, bf16=True)
collator = DataCollatorForCompletionOnlyLM(response_template="<|assistant|>\n", tokenizer=tokenizer)
```

CLI equivalent (TRL script): `--packing --packing_strategy bfd --max_seq_length 4096 --attn_implementation flash_attention_2`.

## 8. Verifying packing didn't corrupt anything

Packing bugs are silent — the loss just trains to a worse model. Check before a long run:

- **Decode a packed batch** and confirm example boundaries land where you expect and each block contains whole examples (with `bfd`) rather than mid-sentence cuts.
- **Confirm flash-attention is active** (`model.config._attn_implementation == "flash_attention_2"`) when relying on `bfd` per-example masking — the position-aware path depends on it.
- **Sanity-check loss magnitude** against a no-packing run on a small subset. If packed loss is meaningfully lower "for free," you're probably leaking context across boundaries (the model is cheating by attending to neighbors) — a contamination red flag.
- **Watch generation quality**, not just loss — contamination and prompt-loss bugs show up as the model bleeding one example's content into another far more than as a loss delta.
