# Parallelism concepts, Megatron, VRAM math, and troubleshooting

The conceptual backbone plus the two things that go wrong most: OOM and communication bottlenecks.

## TOC
- [The four parallelism axes](#axes)
- [Megatron-LM — TP/PP/3D parallelism](#megatron)
- [VRAM estimation — formula + table](#vram)
- [Multi-node & NCCL](#nccl)
- [OOM playbook](#oom)
- [Communication-bottleneck playbook](#comm)

<a id="axes"></a>
## The four parallelism axes

| Axis | Splits | Comm pattern | Keep it… | Cost |
|------|--------|-------------|----------|------|
| **Data (DDP)** | the batch (full model replicated) | all-reduce grads once/step | anywhere | no memory help |
| **Sharding (ZeRO/FSDP)** | model *states* (opt→grad→param) | gather/reduce per layer | anywhere | comm ∝ stage |
| **Tensor (TP)** | individual weight matrices | all-reduce **inside every layer** | **inside a node** (NVLink) | very high comm |
| **Pipeline (PP)** | layers across GPUs | point-to-point activations | across nodes ok | "bubble" idle time |

**Decision:** exhaust sharding (+offload) before TP/PP — they're far simpler and cover ~90% of cases.
Add **TP** only when a *single layer* won't fit one GPU or you must cut per-layer latency; because TP
all-reduces twice per transformer layer, its comm only pays off over fast intra-node links → keep
`TP_size ≤ GPUs-per-node`. Add **PP** to span nodes cheaply, accepting pipeline-bubble idle time
(mitigate with more micro-batches / interleaved schedules).

**3D parallelism** = TP × PP × DP composed. Total GPUs = `TP × PP × DP`. Typical large-scale recipe:
TP within a node (e.g. 8), PP across a few nodes, DP for the rest. **Sequence parallel (SP)** further
splits the sequence dimension in LayerNorm/dropout regions to cut activation memory — pairs with TP.

<a id="megatron"></a>
## Megatron-LM — when sharding isn't enough

Reach for Megatron-LM (or Megatron-Core / NeMo) to **pretrain 20B+ from scratch** or when a layer is
too wide for one GPU. It rewrites the model with fused, parallel-aware layers — not a drop-in wrapper.
Parallelism is set by CLI args to the training script:

```bash
torchrun --nproc_per_node 8 --nnodes 4 pretrain_gpt.py \
  --tensor-model-parallel-size 8 \        # TP: split each layer across 8 GPUs (one node)
  --pipeline-model-parallel-size 4 \      # PP: 4 pipeline stages (across nodes)
  --context-parallel-size 1 \             # CP: split the sequence (long context)
  --sequence-parallel \                   # SP: shard LN/dropout activations (needs TP>1)
  --num-layers 80 --hidden-size 8192 --num-attention-heads 64 \
  --micro-batch-size 1 --global-batch-size 512 \
  --bf16 --use-distributed-optimizer      # ZeRO-1-style optimizer sharding over the DP dim
# Data-parallel size is implied: world_size / (TP × PP) = 32 / (8×4) = 1 here.
```

Constraints: `TP × PP` must divide world size; `TP_size` ≤ GPUs/node; `num_layers` must be divisible
by `pipeline_model_parallel_size`. `--use-distributed-optimizer` adds ZeRO-1-style optimizer sharding
over the data-parallel dimension on top of TP/PP. For most fine-tuning, **you do not need Megatron** —
prefer DeepSpeed/FSDP.

<a id="vram"></a>
## VRAM estimation

**Full-parameter Adam training, per parameter (bytes):**
```
weights (bf16)      2
gradients (bf16)    2
Adam m + v (fp32)   8
fp32 master weights 4     (mixed-precision keeps an fp32 copy)
------------------------
≈ 16 bytes / param        → "16× rule"
```
Plus **activations**, which scale with `batch × seq_len × hidden × num_layers` (this is what gradient
checkpointing attacks, cutting it ~4×).

- **DDP:** every GPU holds the full 16× — no division. 7B ⇒ ~112 GB ⇒ won't fit one 80 GB GPU.
- **ZeRO-2 / FSDP grad-shard:** the 12× (grads+opt+master) term ÷ N GPUs; weights still replicated.
- **ZeRO-3 / FSDP full-shard:** the whole 16× ÷ N (params gathered transiently) + activations.

| Model | DDP (per GPU) | ZeRO-3 / FSDP on 8 GPUs (per GPU, approx) |
|------:|:-------------:|:-----------------------------------------:|
| 7B  | ~112 GB (OOM) | ~14 GB states + activations → fits 24–40 GB |
| 13B | ~208 GB | ~26 GB states + act → fits 40–80 GB |
| 70B | ~1.1 TB | ~140 GB/GPU states + act → too big for one 80 GB GPU; needs offload or >8 GPUs |

**LoRA/QLoRA changes this entirely** — only adapter params get gradients/optimizer states, so the 12×
term nearly vanishes and one GPU often suffices → that's the `llm-fine-tuning` skill, not this one.
Rule of thumb to fit: raise N (more sharding), then gradient-checkpoint, then offload, then NVMe.

<a id="nccl"></a>
## Multi-node & NCCL

Launchers (pick one, run per node): `deepspeed --hostfile` (head node SSHes out — easiest for
DeepSpeed), `accelerate launch` (set `machine_rank`/`main_process_ip`/`main_process_port`), or
`torchrun --nnodes --node_rank --rdzv_endpoint` (lowest level).

**NCCL is the top multi-node failure.** If ranks hang at startup with no error, the comm backend
picked the wrong network interface. Set on every node:
```bash
export NCCL_DEBUG=INFO                 # see which interface/transport NCCL selects
export NCCL_SOCKET_IFNAME=eth0         # your real inter-node NIC (ib0 for InfiniBand); NOT docker0/lo
export NCCL_IB_DISABLE=0               # 1 to force TCP if IB is misconfigured (slower but unblocks)
# export NCCL_P2P_DISABLE=1            # only if intra-node P2P/NVLink is broken
```
Also confirm the `main_process_port` isn't firewalled between nodes, and that all nodes have identical
library versions (PyTorch/NCCL/CUDA). With DeepSpeed, env vars must be in `.deepspeed_env` (SSH
sessions don't inherit your shell).

<a id="oom"></a>
## OOM playbook — apply in this order

1. **Gradient checkpointing** on (`fsdp_activation_checkpointing` / `gradient_checkpointing=True`) —
   biggest single activation-memory win.
2. **`per_device_train_batch_size = 1`**, recover effective batch via `gradient_accumulation_steps`.
3. **Deeper sharding** — ZeRO-2 → ZeRO-3 / FSDP FULL_SHARD.
4. **CPU offload** — `offload_optimizer` then `offload_param` (ZeRO-3).
5. **8-bit optimizer** — `paged_adamw_8bit` (`optim="paged_adamw_8bit"`), ~75% of optimizer memory back.
6. **Shorten `max_length`** — activations scale linearly with sequence length.
7. **NVMe offload (ZeRO-Infinity)** — when it doesn't fit CPU RAM. Needs fast local NVMe.
8. **More GPUs / TP** — if a single layer itself won't fit, only tensor parallelism helps.

Also: OOM *at save time* on ZeRO-3/FSDP = the full-weight gather; use sharded save or save on rank 0
with more host RAM. OOM only after many steps = memory fragmentation → set
`PYTORCH_CUDA_ALLOC_CONF=expandable_segments:True`.

<a id="comm"></a>
## Communication-bottleneck playbook (GPUs idle, low utilization)

Symptom: `nvidia-smi` shows low GPU-util / high step time; profiler shows time in NCCL/all-gather.

1. **Over-sharding** — ZeRO-3 all-gathers params every fwd+bwd. If the model fits under ZeRO-2, drop
   to it; comm falls sharply. FSDP: `reshard_after_forward: false`.
2. **Bucket sizes** — raise `reduce_bucket_size` / `allgather_bucket_size` so collectives are fewer &
   larger (better bandwidth use); ensure `overlap_comm: true` so comm hides behind compute.
3. **Topology** — keep TP inside a node (NVLink); never let TP cross a slow NIC. Verify you're not
   accidentally cross-node when a single node would do.
4. **Network** — on multi-node, confirm InfiniBand/RDMA is actually used (`NCCL_DEBUG=INFO` shows
   `[send] via NET/IB` vs `NET/Socket`). Falling back to TCP sockets tanks throughput.
5. **Pipeline bubble** (Megatron PP) — increase micro-batch count or use interleaved/1F1B schedule to
   shrink idle stage time.
6. **Gradient accumulation** reduces sync frequency (grads all-reduce once per *optimizer* step, not
   per micro-batch) — a free way to amortize comm.

Measure before guessing: use the PyTorch profiler or `torch.cuda` timing to confirm the time is in
communication vs compute; the fix differs completely.

## Source
- Megatron-LM: https://github.com/NVIDIA/Megatron-LM · parallelism guide: https://docs.nvidia.com/megatron-core/developer-guide/latest/user-guide/parallelism-guide.html
- NCCL env: https://docs.nvidia.com/deeplearning/nccl/user-guide/docs/env.html
- Ultra-Scale Playbook (ZeRO/parallelism theory & memory math): https://huggingface.co/spaces/nanotron/ultrascale-playbook
