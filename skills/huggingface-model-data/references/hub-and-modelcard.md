# Hub & Model Card — Publishing to Hugging Face

How to write a Model Card, push models/datasets/arbitrary files, manage repos, and control access.
Grounded in huggingface_hub ≥0.34 (the `hf` CLI, `HfApi`, `ModelCard`).

## Table of contents
- [Auth](#auth)
- [Model Card structure](#model-card-structure)
- [Write a Model Card in code](#write-a-model-card-in-code)
- [push_to_hub — models, tokenizers, datasets](#push_to_hub--models-tokenizers-datasets)
- [HfApi — repo management](#hfapi--repo-management)
- [Upload arbitrary files](#upload-arbitrary-files)
- [private vs gated](#private-vs-gated)
- [Download](#download)
- [Branches and PRs](#branches-and-prs)
- [CI / headless auth](#ci--headless-auth)

## Auth

```bash
hf auth login              # interactive; stores token in ~/.cache/huggingface/token
hf auth whoami             # verify
```
```python
from huggingface_hub import login, whoami
login(token="hf_...")      # or set HF_TOKEN env var and skip this
print(whoami()["name"])
```

`hf` is the current CLI (huggingface_hub ≥0.34). `huggingface-cli` is the legacy alias — same actions.
In CI, set the `HF_TOKEN` env var; the library reads it automatically — never hardcode a token.

## Model Card structure

A Model Card is `README.md` at the repo root. It has a **YAML metadata block** (drives Hub filters,
the license banner, and the model-index leaderboard) followed by human-readable Markdown:

```markdown
---
license: apache-2.0
language: en
library_name: transformers
base_model: Qwen/Qwen2.5-3B-Instruct
pipeline_tag: text-generation
tags:
  - sql
  - fine-tuned
datasets:
  - your-org/sql-instructions
metrics:
  - accuracy
model-index:
  - name: my-sql-model
    results:
      - task: {type: text-generation}
        dataset: {name: SQL-Eval, type: sql-eval}
        metrics:
          - {type: accuracy, value: 0.87}
---

# My SQL Model

## Model Description
Qwen2.5-3B fine-tuned to emit terse, correct SQL from natural-language questions.

## Intended Use & Limitations
Read-only SELECT generation. NOT validated for DDL/DML; do not run generated SQL unsanitized.

## Training Data / Procedure
...  ## Evaluation  ...  ## Bias, Risks, and Limitations  ...
```

Required-in-practice YAML keys: `license` (Hub blocks/flags a repo without one), `language`,
`pipeline_tag` (enables the inline widget), `base_model` (links lineage), `tags` (discovery).

## Write a Model Card in code

```python
from huggingface_hub import ModelCard, ModelCardData

card_data = ModelCardData(
    license="apache-2.0", language="en", library_name="transformers",
    base_model="Qwen/Qwen2.5-3B-Instruct", pipeline_tag="text-generation",
    tags=["sql", "fine-tuned"], datasets=["your-org/sql-instructions"],
)
card = ModelCard.from_template(
    card_data,
    model_id="my-sql-model",
    model_description="Qwen2.5-3B fine-tuned for terse SQL generation.",
    developers="Your Team",
)
card.save("out-model/README.md")            # write locally next to the weights
card.push_to_hub("username/my-sql-model")   # or push straight to an existing repo
card.push_to_hub("username/my-sql-model", create_pr=True)   # propose via PR instead
```

`ModelCard.from_template()` fills the official template; `ModelCard(content="---\n...\n---\n# ...")`
builds one from a raw string when you want full control.

## push_to_hub — models, tokenizers, datasets

The high-level path: `push_to_hub` creates the repo (if missing) and uploads in one commit.

```python
model.push_to_hub("username/my-model", private=True)   # safetensors + config
tokenizer.push_to_hub("username/my-model")             # ALWAYS push the tokenizer too
ds.push_to_hub("username/my-dataset")                  # datasets have their own push_to_hub
```

- Pushing model then tokenizer to the **same repo_id** assembles a complete, loadable repo.
- Forgetting the tokenizer is the #1 "my pushed model won't load for others" bug.
- `commit_message=`, `revision=` (target a branch), and `create_pr=True` are supported.

## HfApi — repo management

`HfApi` is the low-level client for everything `push_to_hub` hides:

```python
from huggingface_hub import HfApi
api = HfApi()

api.create_repo("username/my-model", repo_type="model", private=True, exist_ok=True)
api.repo_exists("username/my-model")
api.list_repo_files("username/my-model")
api.delete_repo("username/old-model", repo_type="model")
api.move_repo("username/old", "username/new")
api.update_repo_settings("username/my-model", private=False)   # flip public
```

CLI equivalents: `hf repos create username/my-model --private`, `hf upload`, `hf download`.

## Upload arbitrary files

For adapters, GGUF, quantized weights, or anything without a `push_to_hub` method:

```python
from huggingface_hub import HfApi
api = HfApi()
api.create_repo("username/my-model", exist_ok=True)

api.upload_folder(folder_path="out-model", repo_id="username/my-model",
                  commit_message="Add merged weights + card")     # one atomic commit
api.upload_file(path_or_fileobj="adapter.safetensors",
                path_in_repo="adapter.safetensors", repo_id="username/my-model")
```

`upload_folder` respects `.gitignore`-style `ignore_patterns=` and uploads large files via the Hub's
LFS/Xet backend automatically. Prefer it over many `upload_file` calls (single commit, resumable).

## private vs gated

Two different access controls — don't confuse them:

| | private | gated |
|---|---|---|
| Listed publicly | No | Yes |
| Who can download | You / your org only | Anyone who accepts terms / is approved |
| How to set | `private=True` at create, or `update_repo_settings` | **Repo Settings page** on the website (Automatic or Manual approval) |
| Use for | WIP, internal models | Public release with a license gate / access log |

Gating is **not** a Python kwarg — enable it in the repo's Settings → "Gated model" on huggingface.co.
Users then hit a 401 on load until they accept, and must pass a `token=`/`HF_TOKEN`.

## Download

```python
from huggingface_hub import snapshot_download, hf_hub_download

snapshot_download("username/my-model")                          # whole repo → cache, returns path
snapshot_download("username/my-model", allow_patterns=["*.safetensors", "*.json"])  # subset
hf_hub_download("username/my-model", filename="config.json")    # one file → cache, returns path
snapshot_download("username/my-dataset", repo_type="dataset")
```

Both cache under `~/.cache/huggingface/hub` and return a local path. `allow_patterns`/`ignore_patterns`
avoid pulling huge unneeded files (e.g. skip `.bin` when `.safetensors` exists). CLI: `hf download`.

## Branches and PRs

```python
api.create_branch("username/my-model", branch="v2")
api.upload_folder(repo_id="username/my-model", folder_path="out", revision="v2")   # commit to branch
# create_pr=True on any upload/push opens a Pull Request (draft ref refs/pr/N) instead of committing
api.upload_file(..., create_pr=True)
```

Use a PR (`create_pr=True`) when uploading to a repo you don't fully own, or to stage a review before
it lands on `main`.

## CI / headless auth

```yaml
# GitHub Actions
- run: pip install huggingface_hub transformers
- run: python push.py
  env:
    HF_TOKEN: ${{ secrets.HF_TOKEN }}      # library auto-reads this; no `hf auth login` needed
```

Create a **write-scoped** token at https://huggingface.co/settings/tokens, store it as a CI secret,
expose it as `HF_TOKEN`. Every `HfApi`/`push_to_hub`/`snapshot_download` call picks it up. Never commit
a token or print it in logs.
