# Preference Alignment: DPO, ORPO, KTO

SFT teaches the model to *imitate* good answers. Preference alignment teaches it to *prefer* better
answers over worse ones — reducing refusals, improving helpfulness/safety, matching a ranked
quality bar. Use it after SFT when you have **comparison data**, not just demonstrations.

## Table of contents
- [When you need this](#when-you-need-this)
- [DPO vs ORPO vs KTO](#dpo-vs-orpo-vs-kto)
- [Preference data format](#preference-data-format)
- [DPO with TRL (from an SFT checkpoint)](#dpo-with-trl-from-an-sft-checkpoint)
- [ORPO with TRL (single stage, no SFT)](#orpo-with-trl-single-stage-no-sft)
- [The beta knob](#the-beta-knob)
- [Hyperparameters](#hyperparameters)
- [Pitfalls: reward hacking & divergence](#pitfalls-reward-hacking--divergence)

## When you need this

- You can *rank* outputs ("A is better than B") but can't always write the single perfect answer.
- You want to steer *away* from a behavior (verbosity, refusals, unsafe completions) — SFT only
  steers *toward* examples; preference data encodes the negative signal too.
- Classic RLHF used PPO + a trained reward model; **DPO** skips both — it optimizes preferences
  directly with a simple classification-style loss. Much simpler and stabler. Prefer DPO/ORPO over
  PPO unless you specifically need online RL.

## DPO vs ORPO vs KTO

| Method | Stages | Data | Needs SFT first? | Note |
|--------|:------:|------|:----------------:|------|
| **DPO** | SFT → DPO | `{prompt, chosen, rejected}` pairs | Yes (strongly recommended) | Default. Ref model = frozen SFT model. |
| **ORPO** | 1 (combined) | `{prompt, chosen, rejected}` pairs | **No** | Odds-ratio penalty folds SFT + preference into one run. Cheapest. |
| **KTO** | SFT → KTO | `{prompt, completion, label:bool}` | Yes | Uses *unpaired* thumbs-up/down signals — easier data to collect. |

Rule of thumb: have paired comparisons and an SFT model already → **DPO**. Want one training run
from a base model → **ORPO**. Only have per-example good/bad labels (not pairs) → **KTO**.

## Preference data format

Verified against TRL's dataset spec. **Conversational, explicit prompt (recommended):**

```jsonl
{"prompt": [{"role": "user", "content": "What color is the sky?"}], "chosen": [{"role": "assistant", "content": "It is blue during the day due to Rayleigh scattering."}], "rejected": [{"role": "assistant", "content": "It is green."}]}
```

**Standard (non-chat) form:**
```python
{"prompt": "The sky is", "chosen": " blue.", "rejected": " green."}
```

Rules:
- `chosen` and `rejected` must answer the **same** `prompt`. Mismatched prompts teach nothing.
- Use the **explicit-prompt** form (separate `prompt`) over implicit — it's less ambiguous and the
  trainer applies the chat template correctly.
- The pair should differ on the axis you care about (quality/safety/format), holding topic constant.
  Random good-vs-bad-topic pairs give a noisy signal.

Where pairs come from: human ranking, an LLM-judge ranking two candidates, or "SFT output (rejected)
vs edited/gold output (chosen)".

## DPO with TRL (from an SFT checkpoint)

With a PEFT config, `DPOTrainer` needs **no separate reference model** — it uses the frozen base as
the reference automatically.

```python
from datasets import load_dataset
from peft import LoraConfig
from trl import DPOConfig, DPOTrainer

prefs = load_dataset("json", data_files="prefs.jsonl", split="train")

trainer = DPOTrainer(
    model="out-sft",                      # your SFT checkpoint (adapter merged or base+adapter)
    args=DPOConfig(
        output_dir="out-dpo",
        learning_rate=5e-6,               # ~40× smaller than SFT — DPO is sensitive
        beta=0.1,                         # KL strength; see below
        num_train_epochs=1,
        per_device_train_batch_size=2,
        gradient_accumulation_steps=8,
        lr_scheduler_type="cosine",
        warmup_ratio=0.1,
        bf16=True,
        gradient_checkpointing=True,
        logging_steps=10,
    ),
    train_dataset=prefs,
    peft_config=LoraConfig(r=16, lora_alpha=32, lora_dropout=0.05,
                           bias="none", task_type="CAUSAL_LM"),
)
trainer.train()
```

Watch these logged metrics: `rewards/chosen` should rise above `rewards/rejected` (positive
`rewards/margins`), and `rewards/accuracies` should climb toward ~0.6–0.9. Flat margins = no signal
(check your pairs); exploding margins with rising loss = too-high lr.

## ORPO with TRL (single stage, no SFT)

ORPO trains directly from a base model — same paired data, one run, no reference model:

```python
from trl.experimental.orpo import ORPOConfig, ORPOTrainer  # ORPO lives under experimental
from peft import LoraConfig
from datasets import load_dataset

prefs = load_dataset("json", data_files="prefs.jsonl", split="train")
trainer = ORPOTrainer(
    model="Qwen/Qwen2.5-3B",              # a BASE model is fine — ORPO does the SFT part too
    args=ORPOConfig(output_dir="out-orpo", learning_rate=8e-6, beta=0.1,
                    num_train_epochs=2, per_device_train_batch_size=2,
                    gradient_accumulation_steps=8, bf16=True, gradient_checkpointing=True),
    train_dataset=prefs,
    peft_config=LoraConfig(r=16, lora_alpha=32, task_type="CAUSAL_LM"),
)
trainer.train()
```
Here `beta` weights the odds-ratio (preference) term against the SFT term.

## The beta knob

`beta` controls how far the aligned model may drift from the reference/SFT policy (a KL-style leash):

- **Low beta (0.01–0.1):** looser leash, stronger preference optimization, but higher risk of
  drifting off-distribution / degrading general quality. `0.1` is the common default.
- **High beta (0.3–0.5):** tighter leash, stays close to the SFT model, safer but weaker steering.

Start at `0.1`. If the model over-optimizes (weird/degenerate outputs, general skills drop) → raise
beta. If preferences barely move → lower beta *or* check the data.

## Hyperparameters

| Param | DPO | ORPO | Note |
|-------|:---:|:----:|------|
| `learning_rate` | 5e-6 | 8e-6 | Much lower than SFT's 2e-4 |
| `beta` | 0.1 | 0.1 | KL/odds-ratio strength |
| `num_train_epochs` | 1–2 | 2–3 | Over-training DPO degrades fast |
| `r` / `lora_alpha` | 16 / 32 | 16 / 32 | Same LoRA settings as SFT |
| effective batch | 16–64 | 16–64 | `micro × grad_accum × gpus` |

## Pitfalls: reward hacking & divergence

- **Reward hacking / degenerate outputs** (e.g. always longer, or gaming a length bias in the
  judge): pairs must isolate the intended axis; balance lengths between chosen/rejected; raise beta.
- **DPO diverges (loss climbs, outputs break):** lr too high — drop to 5e-6 or lower; verify `chosen`
  is actually better than `rejected` and both share the prompt.
- **No movement in margins:** pairs too similar or mislabeled; the model can't tell them apart.
- **Alignment tax (general skills regress):** raise beta, fewer epochs, or blend a little SFT data.
- **Skipping SFT before DPO:** DPO assumes the policy already produces reasonable outputs. From a raw
  base model, use ORPO instead (or SFT first).

## Evaluate alignment

Loss alone isn't enough. Use pairwise **win-rate** vs the SFT baseline (LLM-as-judge or human on a
held-out prompt set), plus a safety/refusal check and a general-ability regression check (see the
`evaluating-llms-harness` skill). A good DPO run *raises win-rate* without tanking general benchmarks.
