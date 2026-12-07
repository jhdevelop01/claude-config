# FSDP — accelerate config, FSDP2, custom loops, Lightning

Fully Sharded Data Parallel is native PyTorch sharding — no extra dependency, roughly matches
DeepSpeed ZeRO-3. **FSDP2** (DTensor-based) is the current version; prefer it over FSDP1.

## TOC
- [ZeRO ↔ FSDP mapping](#mapping)
- [FSDP2 accelerate YAML](#yaml)
- [FSDP1 vs FSDP2](#versions)
- [Auto-wrap policy — the setting that matters](#wrap)
- [State dict: sharded vs full](#statedict)
- [Custom (non-Trainer) loop](#customloop)
- [PyTorch Lightning strategies](#lightning)

<a id="mapping"></a>
## ZeRO ↔ FSDP mapping

| DeepSpeed | FSDP equivalent | Shards |
|-----------|-----------------|--------|
| ZeRO-2 | `reshard_after_forward: false` (SHARD_GRAD_OP) | grads + optimizer states |
| ZeRO-3 | `reshard_after_forward: true` (FULL_SHARD) | + parameters |
| offload | `fsdp_offload_params: true` | to CPU |

Pick FSDP vs DeepSpeed by what your stack already uses — they're close in memory and speed. FSDP wins
on "no extra dep, pure PyTorch"; DeepSpeed wins on richer offload (NVMe/ZeRO-Infinity).

<a id="yaml"></a>
## FSDP2 accelerate YAML

Generate with `accelerate config` (answer the FSDP questions) or write directly:

```yaml
# fsdp2.yaml
compute_environment: LOCAL_MACHINE
distributed_type: FSDP
mixed_precision: bf16
num_machines: 1
num_processes: 8                    # total GPUs across ALL nodes
fsdp_config:
  fsdp_version: 2                   # FSDP2 (DTensor). Omit/1 = legacy FSDP1
  fsdp_auto_wrap_policy: TRANSFORMER_BASED_WRAP
  fsdp_reshard_after_forward: true          # true = ZeRO-3 behavior; false ≈ ZeRO-2 (keep params after fwd)
  fsdp_offload_params: false                # true → CPU offload (slower, fits bigger)
  fsdp_activation_checkpointing: true       # FSDP-native; do NOT also set TrainingArguments.gradient_checkpointing
  fsdp_state_dict_type: SHARDED_STATE_DICT  # fast per-rank save; FULL_STATE_DICT = one HF-loadable file
  fsdp_cpu_ram_efficient_loading: true      # rank-0 loads from disk, broadcasts — avoids N× host RAM
```

```bash
accelerate launch --config_file fsdp2.yaml train.py     # standard HF Trainer script
```

Multi-node: set `num_machines`, and per node pass `--machine_rank N` (0 on main) plus
`--main_process_ip`/`--main_process_port` (or bake into per-node configs). Run on every node.

<a id="versions"></a>
## FSDP1 vs FSDP2 — why FSDP2

FSDP2 represents each sharded parameter as a **DTensor** (one Parameter = one DTensor), which gives:
- simpler internals, easier **partial parameter freezing** (e.g. freeze embeddings, train the rest);
- mixing fp8 and other dtypes in the same model;
- faster checkpointing.

Migration: set `fsdp_version: 2`. `fsdp_activation_checkpointing` replaces `TrainingArguments`'
`gradient_checkpointing` — setting both double-wraps and errors. Note: with FSDP2, calling
`trainer.evaluate()` before `trainer.train()` can raise (model+optimizer must be prepared together);
train first or prepare explicitly.

<a id="wrap"></a>
## Auto-wrap policy — the setting that matters most

`fsdp_auto_wrap_policy` decides the granularity of sharding units:
- **`TRANSFORMER_BASED_WRAP`** (default, recommended) — wraps each transformer block as its own FSDP
  unit, so params are gathered/re-sharded a layer at a time. This is what keeps peak memory low. For
  a non-HF model you may need `fsdp_transformer_layer_cls_to_wrap: MyDecoderLayer` to name the block.
- `SIZE_BASED_WRAP` — wraps by parameter count threshold; use only when there's no clean layer class.

Wrong/absent policy = the whole model is one unit = no memory benefit (looks like it "did nothing").

<a id="statedict"></a>
## State dict — sharded vs full

- **`SHARDED_STATE_DICT`** — one checkpoint file per rank, fast, scales to huge models. Best for
  mid-training checkpoints; resume with the same layout.
- **`FULL_STATE_DICT`** — all-gathers into a single consolidated, `from_pretrained`-loadable file.
  Slower and rank-0 must hold the full model in memory. Use for the *final* export.

Common pattern: train with `SHARDED_STATE_DICT`, then convert/save final as `FULL_STATE_DICT`. If a
saved model is empty/garbage, you saved shards without gathering — use `FULL_STATE_DICT` for the
artifact.

<a id="customloop"></a>
## Custom (non-Trainer) loop

```python
from accelerate import Accelerator
accelerator = Accelerator()                       # picks up the FSDP config from `accelerate launch`
model, optimizer, dataloader = accelerator.prepare(model, optimizer, dataloader)
for batch in dataloader:
    with accelerator.accumulate(model):          # handles gradient accumulation
        loss = model(**batch).loss
        accelerator.backward(loss)               # NOT loss.backward()
        optimizer.step(); optimizer.zero_grad()
# Save (gathers full state dict on rank 0):
accelerator.wait_for_everyone()
accelerator.save_model(model, "out")             # respects fsdp_state_dict_type
```

Construct the `Accelerator` **before** loading the model so FSDP shards at init (same reasoning as
ZeRO-3). Use `accelerator.clip_grad_norm_` for gradient clipping under FSDP (raw `clip_grad_norm_`
won't see sharded grads correctly).

<a id="lightning"></a>
## PyTorch Lightning — one flag delegates to FSDP or DeepSpeed

Lightning doesn't implement its own sharding; it wraps the same backends. Flip the `strategy`:

```python
import lightning as L
from lightning.pytorch.strategies import FSDPStrategy, DeepSpeedStrategy

# FSDP (≈ ZeRO-3):
trainer = L.Trainer(accelerator="gpu", devices=8, num_nodes=2, precision="bf16-mixed",
                    strategy=FSDPStrategy(sharding_strategy="FULL_SHARD",
                                          activation_checkpointing_policy={MyDecoderLayer}))

# or DeepSpeed ZeRO-3 with offload:
trainer = L.Trainer(accelerator="gpu", devices=8, precision="bf16-mixed",
                    strategy=DeepSpeedStrategy(stage=3, offload_optimizer=True))
```

Multi-node in Lightning: set `num_nodes` and launch the same script on every node (via `srun`/torchrun
env). Choose `FSDPStrategy` if you want pure PyTorch, `DeepSpeedStrategy` for NVMe/richer offload. The
memory/comm tradeoffs are identical to using those backends directly.

## Source
- HF FSDP (accelerate): https://huggingface.co/docs/accelerate/usage_guides/fsdp
- FSDP1 vs FSDP2: https://huggingface.co/docs/accelerate/en/concept_guides/fsdp1_vs_fsdp2
- Transformers FSDP: https://huggingface.co/docs/transformers/main/fsdp
- Lightning strategies: https://lightning.ai/docs/pytorch/stable/extensions/strategy.html
