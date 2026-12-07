---
name: distributed-llm-training
description: Train LLMs across many GPUs/nodes when one GPU can't hold the model or training is too slow — data/tensor/pipeline parallelism, ZeRO sharding, and multi-node launch. Covers DeepSpeed (ZeRO stage 1/2/3 config JSON, offload), FSDP via HF accelerate (FSDP2), PyTorch Lightning strategies, and Megatron-LM (TP/PP) — which to pick, with a comparison table. Also gradient checkpointing/accumulation, mixed precision (bf16), activation/optimizer offload, NCCL/launcher multi-node runs, VRAM estimation, and OOM/comm-bottleneck troubleshooting. Use when the model or optimizer states won't fit one GPU, scaling a full fine-tune or pretrain to multiple GPUs/nodes, hitting OOM at scale, seeing GPUs idle on communication, or choosing between DeepSpeed/FSDP/Megatron. Triggers on distributed training, multi-GPU, multi-node, DeepSpeed, ZeRO, ZeRO-3, FSDP, FSDP2, sharding, tensor parallel, pipeline parallel, Megatron, accelerate launch, torchrun, NCCL. Not for single-GPU LoRA/QLoRA fine-tuning (see llm-fine-tuning) or serving a trained model (see llm-inference-serving).
---

# Distributed LLM Training — ZeRO, FSDP, Tensor/Pipeline Parallel

Scale training when **one GPU can't hold the model + optimizer states**, or a run is too slow on one
device. This skill decides *which* parallelism you need, gives you a working config for the right
tool (DeepSpeed / FSDP / Megatron), and fixes OOM and communication bottlenecks at scale.

**Handoff — reach for a sibling skill instead when:**
- Fitting a **single GPU** with **LoRA/QLoRA/PEFT** adapters → **`llm-fine-tuning`**. Parameter-efficient
  tuning avoids the whole distributed problem; only come here when full-parameter training or a model
  too big for one GPU forces sharding.
- **Serving/deploying** an already-trained model (throughput, quantization, tensor-parallel *inference*)
  → **`llm-inference-serving`**. Inference TP is a different tuning problem from training TP.

## First decision: which parallelism do you actually need?

Diagnose by **what doesn't fit**, not by what sounds powerful. Walk this in order:

```
Does the model + gradients + optimizer states fit on ONE GPU (train batch of 1)?
  └─ YES → you don't need model sharding. Use plain DDP (data parallel) for speed, or
           just add gradient_accumulation. Multi-GPU only to go faster. STOP.
Fits after sharding OPTIMIZER STATES / GRADIENTS across GPUs?
  └─ YES → ZeRO-2 (DeepSpeed) or FSDP with SHARD_GRAD_OP. Lowest comm overhead that still helps.
Model PARAMETERS themselves too big to replicate per GPU?
  └─ YES → ZeRO-3 (DeepSpeed) or FSDP full-shard. Shards params too; more comm.
Still OOM with ZeRO-3, or a SINGLE LAYER doesn't fit one GPU (very wide model)?
  └─ YES → add offload (CPU/NVMe) first; if a layer itself is too big, you need
           TENSOR parallelism (Megatron / ND-parallel) to split individual matrices.
Training a 20B+ model from scratch on a large cluster for max throughput?
  └─ Combine: Tensor × Pipeline × Data (3D parallelism) — Megatron-LM territory.
```

**The three axes (know what each splits):**
- **Data parallel (DP/DDP):** replicate the whole model per GPU, split the *batch*. Each GPU computes
  gradients on its shard, then all-reduce to sync. Scales throughput; does nothing for memory.
- **Sharding (ZeRO / FSDP):** still "data parallel" in that every GPU sees different data, but the
  model *states* (opt states → grads → params, in stages) are partitioned across GPUs and gathered
  just-in-time. This is how you fit a model that DDP can't. **90% of LLM scaling stops here.**
- **Tensor parallel (TP):** split individual weight matrices (and their matmuls) across GPUs *within*
  a layer. Needed only when one layer is too big or you want to cut per-layer latency. High comm →
  keep TP *inside* a node (fast NVLink).
- **Pipeline parallel (PP):** put different *layers* on different GPUs, stream micro-batches through.
  Cross-node friendly, but introduces "bubble" idle time.

## Tool comparison — which framework, when

| Tool | Parallelism | Interface | Reach for it when |
|------|-------------|-----------|-------------------|
| **DeepSpeed (ZeRO)** | DP + sharding (1/2/3) + offload | JSON config | Default for fitting a big model on multi-GPU. Best offload (CPU/NVMe/ZeRO-Infinity). Integrates with HF `Trainer`. |
| **FSDP (via HF accelerate)** | DP + full/grad sharding | `accelerate config` YAML | Native PyTorch, no extra dep, cleanest with pure-PyTorch/`Trainer` loops. FSDP2 (DTensor) is the current version. Rough parity with ZeRO-3. |
| **PyTorch Lightning** | Wraps FSDP *or* DeepSpeed | `strategy=` flag | You already use Lightning; flip one flag to shard. Delegates to the same backends. |
| **Megatron-LM / Megatron-Core** | TP + PP + SP + DP (3D/ND) | CLI args | Pretraining 20B+ from scratch, or a single layer that won't fit. Only tool with mature tensor+pipeline parallel. Steep setup. |

**Rules of thumb:** Fine-tuning an existing HF model on 2–8 GPUs → **DeepSpeed ZeRO-3 or FSDP** (pick
by which your stack already uses; they're close). Pretraining a large model on a cluster →
**Megatron**. Don't reach for TP/PP unless sharding + offload genuinely can't fit you — they're much
more complex and Megatron rewrites your model.

DeepSpeed config JSON, all three ZeRO stages, offload, and `deepspeed`/multi-node launch:
**[references/deepspeed.md](references/deepspeed.md)**. FSDP2 accelerate config + `Trainer`/custom loop:
**[references/fsdp.md](references/fsdp.md)**. TP/PP concepts, Megatron args, VRAM math, and the full
troubleshooting playbook: **[references/parallelism-and-troubleshooting.md](references/parallelism-and-troubleshooting.md)**.

## Quick start A — DeepSpeed ZeRO-3 with HF Trainer

Grounded in current HF Transformers DeepSpeed integration. Use `"auto"` so DeepSpeed reads values from
`TrainingArguments` — hard-coding a *different* value makes training silently use the wrong one.

```bash
pip install deepspeed "transformers>=4.46" accelerate datasets
```

`ds_z3.json` — minimal ZeRO-3 (add the `offload_*` blocks only if you still OOM):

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
    "stage3_gather_16bit_weights_on_model_save": true
  },
  "gradient_clipping": "auto",
  "train_micro_batch_size_per_gpu": "auto",
  "train_batch_size": "auto",
  "gradient_accumulation_steps": "auto"
}
```

```python
# train.py — MUST construct TrainingArguments BEFORE loading the model:
# ZeRO-3 shards params at init; a model already fully on each GPU saves no memory.
from transformers import AutoModelForCausalLM, TrainingArguments, Trainer
args = TrainingArguments(
    output_dir="out", deepspeed="ds_z3.json",
    per_device_train_batch_size=4, gradient_accumulation_steps=8,
    bf16=True, gradient_checkpointing=True, learning_rate=2e-5,
    num_train_epochs=1, logging_steps=10, save_strategy="epoch",
)
model = AutoModelForCausalLM.from_pretrained("meta-llama/Llama-3.1-8B")  # after args ✓
trainer = Trainer(model=model, args=args, train_dataset=ds)
trainer.train()
trainer.save_model("out/final")   # gather_16bit_weights lets this write a normal checkpoint
```

```bash
deepspeed --num_gpus 8 train.py          # single node, 8 GPUs
```

**When to pick which stage:** ZeRO-2 shards grads + optimizer states with *lower comm* than ZeRO-3 —
use it if the model fits that way. Go to ZeRO-3 (shards params too) **only** when ZeRO-2 still OOMs.
Every stage/offload level trades peak memory for inter-GPU communication. Full stage-by-stage configs
and offload: **[references/deepspeed.md](references/deepspeed.md)**.

## Quick start B — FSDP2 via HF accelerate

FSDP is native PyTorch (no extra dep) and roughly matches ZeRO-3. **FSDP2** (DTensor-based) is the
current version — set `fsdp_version: 2`. Generate `accelerate config` or write this YAML:

```yaml
# fsdp2.yaml
compute_environment: LOCAL_MACHINE
distributed_type: FSDP
mixed_precision: bf16
num_processes: 8                     # total GPUs across all nodes
fsdp_config:
  fsdp_version: 2
  fsdp_auto_wrap_policy: TRANSFORMER_BASED_WRAP   # wrap each transformer block as an FSDP unit
  fsdp_reshard_after_forward: true                # = ZeRO-3 (re-shard after fwd). false ≈ ZeRO-2
  fsdp_offload_params: false                      # true → CPU offload (slower, more memory)
  fsdp_activation_checkpointing: true             # use THIS, not TrainingArguments.gradient_checkpointing
  fsdp_state_dict_type: SHARDED_STATE_DICT        # fast; FULL_STATE_DICT for one HF-loadable file
  fsdp_cpu_ram_efficient_loading: true            # rank-0 loads, broadcasts — avoids N× host RAM
```

```bash
accelerate launch --config_file fsdp2.yaml train.py   # same train.py as above, minus deepspeed=
```

`TRANSFORMER_BASED_WRAP` is the key setting — wrapping per transformer block is what lets params be
gathered/re-sharded a layer at a time. FSDP1↔FSDP2 differences, custom (non-`Trainer`) loop with
`accelerator.prepare`, and checkpoint gotchas: **[references/fsdp.md](references/fsdp.md)**.

## Memory levers — apply these before adding GPUs

These cut per-GPU memory *without* more hardware. Stack them:

- **Mixed precision `bf16`** — half the activation/param memory vs fp32, and (unlike fp16) no loss
  scaler needed, no NaN drama. Default to bf16 on Ampere+ (A100/H100/RTX 30xx+). Use fp16 only on
  older cards (V100/T4) and expect to tune loss scaling.
- **Gradient checkpointing (activation recomputation)** — don't store activations; recompute them in
  the backward pass. ~30–40% activation-memory cut for ~20–30% more compute. Nearly always worth it
  for LLMs. In FSDP use `fsdp_activation_checkpointing`, **not** both it and
  `gradient_checkpointing=True` (double-wrapping errors/slowdowns).
- **Gradient accumulation** — simulate a large effective batch with a small per-device batch:
  `effective = per_device_batch × grad_accum × num_gpus`. Raise `grad_accum` to hit a target batch
  (LLM SFT: 32–256 sequences) when memory caps `per_device_batch` at 1–4. Costs no extra memory.
- **Offload (CPU/NVMe)** — push optimizer states (and params, ZeRO-3) to CPU RAM or NVMe. Last resort:
  it works, but the PCIe round-trip is slow. NVMe (ZeRO-Infinity) fits models that don't fit in RAM.
- **8-bit optimizer** (`paged_adamw_8bit`) — quantizes optimizer states, ~75% of that memory back.

**VRAM budget (rough, per-GPU, full-parameter Adam training):** a model needs ≈ `params × (2 bytes
weights + 2 grads + 12 optimizer states) = 16 × params` bytes replicated (DDP), i.e. a 7B model ≈
**112 GB** — won't fit one GPU. ZeRO-3 across N GPUs divides the 14× states term by N: 7B on 8×
GPUs ≈ `16GB/gpu` + activations. Full formula, activation term, and a sizing table:
**[references/parallelism-and-troubleshooting.md](references/parallelism-and-troubleshooting.md)**.

## Multi-node execution

Two things must be right: the **launcher** (spawns ranks with correct env) and **NCCL** (the GPU
comm backend finds the right network interface).

- **`accelerate launch`** (FSDP or DeepSpeed) — set `num_machines`, `machine_rank` (0 on the main
  node, 1.. on others), `main_process_ip`/`main_process_port` in the config or CLI; run on every node.
- **`deepspeed --hostfile`** — list `hostname slots=N` per node; DeepSpeed SSHes and launches all
  ranks from the head node with one command.
- **`torchrun`** — `--nnodes --node_rank --rdzv_endpoint` per node; the lowest-level option.

```bash
# DeepSpeed, 2 nodes × 8 GPUs, from the head node:
#   hostfile:  node1 slots=8  \n  node2 slots=8
deepspeed --hostfile hostfile --num_nodes 2 --num_gpus 8 train.py --deepspeed ds_z3.json
```

**NCCL is the #1 multi-node footgun.** If ranks hang at startup, it's almost always the network
interface. Set `NCCL_SOCKET_IFNAME` to your real inter-node NIC (e.g. `eth0`/`ib0`), enable
`NCCL_IB_DISABLE=0` for InfiniBand, and `NCCL_DEBUG=INFO` to see what it picks. Full launcher
commands and NCCL env recipes: **[references/parallelism-and-troubleshooting.md](references/parallelism-and-troubleshooting.md)**.

## Common failure modes (symptom → fix)

- **OOM even with ZeRO-3** → enable `offload_optimizer` then `offload_param` (CPU); add gradient
  checkpointing; lower `per_device_train_batch_size` to 1 and raise `grad_accum`; shorten `max_length`;
  switch to `paged_adamw_8bit`. Order: checkpointing → batch=1 → offload → NVMe.
- **GPUs idle, low utilization / step time dominated by comm** → ZeRO-3 over-communicates for your
  case; drop to ZeRO-2. Keep any tensor parallelism *inside* a node. Raise bucket sizes
  (`reduce_bucket_size`) so fewer, bigger all-reduces. Check you're not accidentally cross-node on a
  slow NIC.
- **Hang at startup, no error** → NCCL wrong interface (`NCCL_SOCKET_IFNAME`) or a firewalled
  `main_process_port`. Set `NCCL_DEBUG=INFO`.
- **ZeRO-3 saved a broken/empty checkpoint** → set `stage3_gather_16bit_weights_on_model_save: true`
  (DeepSpeed) or `FULL_STATE_DICT` (FSDP) to reconstruct full tensors before save.
- **ZeRO-3 saves no memory** → you loaded the model *before* configuring DeepSpeed. Construct
  `TrainingArguments` (or `accelerator`) first, then load the model.
- **Loss diverges/NaN only at scale** → fp16 loss-scale underflow (switch to bf16); or effective
  batch ballooned (`per_device × grad_accum × num_gpus`) so the LR is now too high — scale LR or fix
  the batch. `gradient_clipping: 1.0`.

Deeper diagnosis (per-stage comm volume, pinpointing the bottleneck, NVMe offload, activation offload):
**[references/parallelism-and-troubleshooting.md](references/parallelism-and-troubleshooting.md)**.

## References

- **[references/deepspeed.md](references/deepspeed.md)** — ZeRO 1/2/3 full configs, CPU/NVMe offload, ZeRO-Infinity, `deepspeed`/hostfile launch, `zero_to_fp32.py` checkpoint conversion, HF `Trainer` + accelerate integration.
- **[references/fsdp.md](references/fsdp.md)** — FSDP2 accelerate YAML, FSDP1 vs FSDP2, auto-wrap policies, custom loop with `accelerator.prepare`, sharded vs full state dict, Lightning `FSDPStrategy`/`DeepSpeedStrategy`.
- **[references/parallelism-and-troubleshooting.md](references/parallelism-and-troubleshooting.md)** — DP/TP/PP/SP concepts, ZeRO stages mapped to FSDP, Megatron-LM TP/PP args + 3D parallelism, VRAM estimation formula + table, NCCL/multi-node, OOM and comm-bottleneck playbook.

## Resources

- DeepSpeed: https://www.deepspeed.ai/docs/config-json/ · HF DeepSpeed: https://huggingface.co/docs/transformers/en/deepspeed
- HF FSDP/accelerate: https://huggingface.co/docs/accelerate/usage_guides/fsdp · FSDP1 vs FSDP2: https://huggingface.co/docs/accelerate/en/concept_guides/fsdp1_vs_fsdp2
- Megatron-LM: https://github.com/NVIDIA/Megatron-LM · Megatron-Core: https://docs.nvidia.com/megatron-core/developer-guide/latest/user-guide/parallelism-guide.html
- Ultra-Scale Playbook (ZeRO/parallelism theory): https://huggingface.co/spaces/nanotron/ultrascale-playbook
