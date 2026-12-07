# datasets — Loading, Transforming, Streaming

The `datasets` library backs data with Apache Arrow (memory-mapped, zero-copy) so multi-GB datasets
never load fully into RAM. This file covers sources, transforms, streaming, format conversion,
building datasets, features, and dedup. Grounded in datasets ≥3.0.

## Table of contents
- [load_dataset sources](#load_dataset-sources)
- [Splits and slicing](#splits-and-slicing)
- [map / filter — the workhorses](#map--filter--the-workhorses)
- [Streaming (IterableDataset)](#streaming-iterabledataset)
- [Format conversion (with_format)](#format-conversion-with_format)
- [Build a dataset from memory](#build-a-dataset-from-memory)
- [Features and casting](#features-and-casting)
- [Dedup and cleaning](#dedup-and-cleaning)
- [Save and write](#save-and-write)

## load_dataset sources

```python
from datasets import load_dataset

load_dataset("imdb")                                   # Hub dataset repo → DatasetDict
load_dataset("username/my-dataset", split="train")     # a user/org dataset repo
load_dataset("json",  data_files="data.jsonl")         # local/remote JSON lines
load_dataset("csv",   data_files={"train": "tr.csv", "test": "te.csv"})
load_dataset("parquet", data_files="data/*.parquet")   # globs work
load_dataset("text",  data_files="corpus.txt")         # one row per line
load_dataset("imagefolder", data_dir="imgs/")          # folder-name = label
```

- Returns a `DatasetDict` (splits as keys) unless you pass `split=`.
- `data_files` accepts a str, list, glob, or `{split: files}` dict.
- Add `token=True` (or `HF_TOKEN`) for private/gated dataset repos.
- `num_proc=N` parallelizes the download/prepare step for many-file datasets.

## Splits and slicing

Slice **at load time** to sample fast without downloading logic:

```python
load_dataset("imdb", split="train")          # whole split
load_dataset("imdb", split="train[:1%]")     # first 1%
load_dataset("imdb", split="train[:1000]")   # first 1000 rows
load_dataset("imdb", split="train[-500:]")   # last 500
load_dataset("imdb", split="train+test")     # concatenate splits
```

In code, on a loaded `Dataset`:

```python
ds.select(range(1000))                          # by index
ds.shuffle(seed=42).select(range(1000))         # deterministic random subsample
ds.train_test_split(test_size=0.1, seed=42)     # make an eval split → DatasetDict
```

## map / filter — the workhorses

`map` transforms rows (add/replace columns); `filter` keeps rows. **Always pass `batched=True`** for
non-trivial work — it hands your function a dict of column→list and is 10–100× faster.

```python
def tokenize(batch):
    return tokenizer(batch["text"], truncation=True, max_length=512)
ds = ds.map(tokenize, batched=True, num_proc=4,           # num_proc for CPU-bound Python
            remove_columns=["text"])                       # drop source col to save space

ds = ds.filter(lambda ex: ex["label"] == 1)                # single-row filter
ds = ds.filter(lambda b: [n > 20 for n in b["len"]], batched=True)   # batched filter
```

- `remove_columns=` prevents Arrow from carrying dead columns.
- Results are **cached to disk** keyed by a hash of your function + data — a re-run is instant.
  Cache getting stale from a lambda change? pass `load_from_cache_file=False`.
- `map(..., with_indices=True)` gives your fn the row index; `batch_size=` tunes the batch (default 1000).

## Streaming (IterableDataset)

For datasets too large to download, `streaming=True` returns an `IterableDataset` that pulls shards on
demand. `map`/`filter` are applied lazily on iteration — nothing materializes until you iterate.

```python
stream = load_dataset("HuggingFaceFW/fineweb", split="train", streaming=True)
stream = stream.map(clean).filter(lambda ex: len(ex["text"]) > 100)   # lazy, chained

for ex in stream.take(1000):        # take() = first N; skip() = drop first N
    ...
first = next(iter(stream))          # pull one

# Shuffle needs a buffer (can't random-access a stream):
stream = stream.shuffle(seed=42, buffer_size=10_000)
```

Streaming trades random access + length (`len()` unavailable) for near-zero disk/RAM. Use it for
web-scale corpora or quick peeks at giant datasets.

## Format conversion (with_format)

`with_format` changes what `__getitem__` returns **without copying** the underlying Arrow data:

```python
ds = ds.with_format("torch")     # tensors — feed torch DataLoader directly
ds = ds.with_format("numpy")
ds = ds.with_format("pandas");  df = ds[:]        # slice returns a DataFrame
# also "tf", "jax". Reset with ds.with_format(None) / ds.reset_format().

df  = ds.to_pandas()             # materialize whole split to DataFrame (loads into RAM!)
ds.to_parquet("out.parquet")     # write Arrow → Parquet
ds.to_json("out.jsonl")          # write JSON lines
```

`with_format("pandas")` is a *view* (cheap); `to_pandas()` *copies* the whole split into memory — only
on splits that fit. For row-wise pandas transforms, use `with_format("pandas")` + `map(..., batched=True)`.

## Build a dataset from memory

```python
from datasets import Dataset, DatasetDict

Dataset.from_dict({"text": ["a", "b"], "label": [0, 1]})
Dataset.from_pandas(df)                       # from a DataFrame (drop the index col if unwanted)
Dataset.from_list([{"text": "a"}, {"text": "b"}])
Dataset.from_generator(my_gen)                # lazy build from a Python generator

DatasetDict({"train": train_ds, "test": test_ds})   # bundle splits
```

## Features and casting

`Features` declare column types; casting fixes wrong-typed columns and enables special decoders:

```python
from datasets import Features, Value, ClassLabel, Image, Audio

ds = ds.cast_column("label", ClassLabel(names=["neg", "pos"]))   # int ↔ string label mapping
ds = ds.cast_column("img_path", Image())                          # lazily decode files as PIL images
ds = ds.cast_column("audio", Audio(sampling_rate=16_000))         # decode + resample audio
ds = ds.rename_column("old", "new")
ds = ds.remove_columns(["junk"])
print(ds.features)     # inspect the schema
```

`Image`/`Audio` features decode lazily on access — the dataset stores paths/bytes, not decoded arrays.

## Dedup and cleaning

No built-in dedup; do it with a set on a key column:

```python
seen = set()
def is_new(ex):
    h = hash(ex["text"])
    if h in seen: return False
    seen.add(h); return True
ds = ds.filter(is_new)     # exact-dedup by content hash (stateful filter, keep num_proc=1)
```

For near-duplicate (MinHash/embedding) dedup — important before training — see
`dataset-curation-synthetic-data` (MinHash-LSH dedup, decontamination). Basic cleaning is just
`map`/`filter` with string ops.

## Save and write

```python
ds.save_to_disk("out_dir")                 # Arrow on disk (fast reload, preserves features)
from datasets import load_from_disk
ds = load_from_disk("out_dir")

ds.to_parquet("out.parquet")               # portable, columnar
ds.push_to_hub("username/my-dataset")      # publish to the Hub (see hub-and-modelcard.md)
ds.push_to_hub("username/my-dataset", private=True, num_proc=4)
```

`save_to_disk` is for your own reload (keeps Arrow + features exactly). `to_parquet`/`push_to_hub` are
for sharing. Prefer Parquet over CSV for anything non-trivial — types survive, files are smaller.
