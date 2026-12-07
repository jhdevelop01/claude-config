# DeepSpeed ZeRO — configs, offload, launch, checkpoints

DeepSpeed's ZeRO (Zero Redundancy Optimizer) shards training *state* across data-parallel GPUs so a
model that won't fit under DDP fits across N GPUs. Each stage shards more, trading memory for comm.

## TOC
- [ZeRO stages — what each shards](#stages)
- [Stage 1/2/3 config JSON](#configs)
- [`"auto"` and the TrainingArguments contract](#auto)
- [Offload: CPU, NVMe, ZeRO-Infinity](#offload)
- [Launch: single node, multi-node hostfile](#launch)
- [Checkpoints: gather 16-bit, zero_to_fp32](#checkpoints)
- [accelerate instead of Trainer](#accelerate)

<a id="stages"></a>
## ZeRO stages — what each shards

| Stage | Shards across GPUs | Memory cut | Comm overhead | Use when |
|:-----:|--------------------|:----------:|:-------------:|----------|
| **1** | optimizer states | ~4× opt | ~DDP | Rarely alone; small win |
| **2** | + gradients | ~8× | slightly > DDP | Fits after sharding grads+opt. **Preferred if it fits.** |
| **3** | + parameters | linear in N GPUs | highest (gather params every fwd/bwd) | Model params too big to replicate; ZeRO-2 OOMs |

Every GPU still sees *different data* (it's data-parallel). Params/grads/opt-states are gathered
just-in-time then re-sharded. **Go to stage 3 only when stage 2 OOMs** — stage 3 all-gathers
parameters on every forward and backward, so it costs materially more communication.

<a id="configs"></a>
## Stage config JSON (grounded in current HF Transformers integration)

**ZeRO-2** — `ds_z2.json`:
```json
{
  "bf16": { "enabled": "auto" },
  "zero_optimization": {
    "stage": 2,
    "overlap_comm": true,
    "allgather_bucket_size": 2e8,
    "reduce_bucket_size": 2e8,
    "contiguous_gradients": true
  },
  "gradient_clipping": "auto",
  "train_micro_batch_size_per_gpu": "auto",
  "train_batch_size": "auto",
  "gradient_accumulation_steps": "auto"
}
```

**ZeRO-3** — `ds_z3.json` (add `offload_*` blocks only if you still OOM):
```json
{
  "bf16": { "enabled": "auto" },
  "zero_optimization": {
    "stage": 3,
    "overlap_comm": true,
    "contiguous_gradients": true,
    "reduce_bucket_size": "auto",
    "stage3_prefetch_bucket_size": "auto",
    "stage3_param_persistence_threshold": "auto",
    "stage3_max_live_parameters": 1e9,
    "stage3_gather_16bit_weights_on_model_save": true
  },
  "gradient_clipping": "auto",
  "train_micro_batch_size_per_gpu": "auto",
  "train_batch_size": "auto",
  "gradient_accumulation_steps": "auto"
}
```

Key knobs and *why*:
- `overlap_comm: true` — hide all-reduce/all-gather latency behind compute. Almost always on.
- `reduce_bucket_size` / `allgather_bucket_size` — bigger buckets = fewer, larger collectives (faster
  comm, more memory); smaller = less memory, slower. Set `"auto"` on ZeRO-3 to size from hidden dim.
- `stage3_prefetch_bucket_size` — prefetch next layer's params during current compute; `"auto"`.
- `contiguous_gradients: true` — reduces fragmentation, avoids some OOM.

<a id="auto"></a>
## `"auto"` and the TrainingArguments contract

`"auto"` tells DeepSpeed to read the value from HF `TrainingArguments` at runtime. Use it for
`train_micro_batch_size_per_gpu`, `gradient_accumulation_steps`, `train_batch_size`,
`gradient_clipping`, and `bf16.enabled`. **If you hard-code a value that disagrees with
`TrainingArguments`, training silently runs with the wrong one** — no error. Only set explicit values
for DeepSpeed-native features (e.g. a LAMB optimizer) that have no `TrainingArguments` equivalent.

Optimizer/scheduler default to whatever `TrainingArguments` configures. Override only for a
DeepSpeed-native optimizer:
```json
"optimizer": { "type": "AdamW", "params": { "lr": "auto", "betas": "auto", "eps": "auto", "weight_decay": "auto" } },
"scheduler": { "type": "WarmupDecayLR", "params": { "total_num_steps": "auto", "warmup_num_steps": "auto", "warmup_max_lr": "auto" } }
```

<a id="offload"></a>
## Offload — CPU, NVMe, ZeRO-Infinity

Push state off the GPU when even ZeRO-3 OOMs. **Slow (PCIe round-trip) — last resort, not default.**

- **CPU offload** (ZeRO 1/2/3 for optimizer; params ZeRO-3 only). Add inside `zero_optimization`:
  ```json
  "offload_optimizer": { "device": "cpu", "pin_memory": true },
  "offload_param":     { "device": "cpu", "pin_memory": true }
  ```
  `pin_memory: true` speeds CPU↔GPU transfer but locks that RAM from other processes.
  `zero_force_ds_cpu_optimizer` defaults to `true`, forcing DeepSpeed's own `DeepSpeedCPUAdam` when
  the optimizer is offloaded to CPU. Set it to `false` only to **use a non-DeepSpeed optimizer**
  (e.g. HF/torch `AdamW`) *with* CPU offload — that bypasses the startup assertion that otherwise
  demands `DeepSpeedCPUAdam`. (Leaving it default and letting DeepSpeed supply its CPU Adam is fine
  and usually faster.)

- **NVMe offload / ZeRO-Infinity** (ZeRO-3 only) — offload to an NVMe SSD when the model doesn't even
  fit CPU RAM. Point `device: "nvme"` at a fast local NVMe path:
  ```json
  "offload_param":     { "device": "nvme", "nvme_path": "/local_nvme", "pin_memory": true, "buffer_count": 5 },
  "offload_optimizer": { "device": "nvme", "nvme_path": "/local_nvme", "pin_memory": true }
  ```
  Needs a genuinely fast NVMe (not network storage) or it's unusably slow. This is how 70B+ trains on
  modest GPU counts. Order of escalation: **no offload → CPU optimizer → CPU params → NVMe.**

<a id="launch"></a>
## Launch — single node and multi-node

```bash
# Single node
deepspeed --num_gpus 8 train.py --deepspeed ds_z3.json
torchrun --nproc_per_node 8 train.py            # also works; Trainer reads deepspeed= from args
accelerate launch --num_processes 8 train.py    # if using an accelerate DeepSpeed config

# Multi-node — hostfile lists "hostname slots=GPUS_PER_NODE" per line:
#   node1 slots=8
#   node2 slots=8
deepspeed --hostfile hostfile --num_nodes 2 --num_gpus 8 train.py --deepspeed ds_z3.json
```

The head node SSHes to the others (passwordless SSH must work). Env vars needed on all nodes go in
`.deepspeed_env` (one `KEY=VALUE` per line) since SSH sessions don't inherit your shell env. If ranks
hang at startup, see NCCL in `parallelism-and-troubleshooting.md` (`NCCL_SOCKET_IFNAME` first).

<a id="checkpoints"></a>
## Checkpoints — get a usable model out

DeepSpeed saves a *sharded* checkpoint (one dir of per-rank shards) that `from_pretrained` can't read
directly. Two ways to a normal checkpoint:

1. **Save consolidated 16-bit at train time** — set `stage3_gather_16bit_weights_on_model_save: true`,
   then `trainer.save_model("out/final")` all-gathers shards into normal HF weights. Required for
   ZeRO-3 or the saved model is empty/broken.
2. **Convert an existing sharded checkpoint offline** — DeepSpeed drops a `zero_to_fp32.py` in the
   checkpoint dir:
   ```bash
   python zero_to_fp32.py . pytorch_model.bin      # reconstruct fp32 weights from shards
   ```

`load_best_model_at_end=True` needs the full optimizer state, so it's incompatible with
`save_only_model=True` (Trainer raises). To resume across a *different* GPU count/parallelism, use
DeepSpeed Universal Checkpointing.

<a id="accelerate"></a>
## accelerate instead of Trainer

Point an accelerate config at your DeepSpeed JSON — accelerate **ignores** `TrainingArguments.deepspeed`
and uses this instead:
```yaml
distributed_type: DEEPSPEED
deepspeed_config:
  deepspeed_config_file: ds_z3.json
num_machines: 1
num_processes: 8
```
```bash
accelerate launch --config_file accel_ds.yaml train.py
```
For a custom (non-Trainer) loop, `accelerator.prepare(model, optimizer, dataloader)` wires DeepSpeed in;
call `accelerator.backward(loss)` instead of `loss.backward()`.

## Source
- HF DeepSpeed integration: https://huggingface.co/docs/transformers/en/deepspeed
- Config JSON reference: https://www.deepspeed.ai/docs/config-json/
- ZeRO tutorial: https://www.deepspeed.ai/tutorials/zero/ · ZeRO-Infinity: https://www.deepspeed.ai/tutorials/zero-offload/
