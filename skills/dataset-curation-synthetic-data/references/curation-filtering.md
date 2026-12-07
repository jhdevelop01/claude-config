# Curation — Filtering, Deduplication, PII

The full curation toolkit: normalization, heuristic + classifier filtering, exact and near-duplicate
removal, PII scrubbing, and balancing. Apply in the order given in SKILL.md.

## Table of contents
- [Normalization](#normalization)
- [Language filtering](#language-filtering)
- [Quality filtering (heuristics)](#quality-filtering-heuristics)
- [Quality filtering (classifier)](#quality-filtering-classifier)
- [Toxicity / safety](#toxicity--safety)
- [Deduplication](#deduplication)
  - [Exact](#exact)
  - [Near-dup: MinHash-LSH](#near-dup-minhash-lsh)
  - [Scaling](#scaling)
  - [Semantic dedup (SemDeDup)](#semantic-dedup-semdedup)
- [PII scrubbing](#pii-scrubbing)
- [Balancing](#balancing)

## Normalization

Cheap, always first — bad encoding silently poisons every downstream filter and dedup hash.

```python
import unicodedata, re
try:
    from ftfy import fix_text          # pip install ftfy — fixes mojibake ("Ã©" → "é")
except ImportError:
    fix_text = lambda t: t

def normalize(t):
    t = fix_text(t)
    t = unicodedata.normalize("NFC", t)               # canonical unicode
    t = "".join(c for c in t if c == "\n" or unicodedata.category(c)[0] != "C")  # strip control chars
    t = re.sub(r"[ \t]+", " ", t)                      # collapse spaces
    t = re.sub(r"\n{3,}", "\n\n", t)                   # collapse blank lines
    return t.strip()
```

## Language filtering

fastText `lid.176` is the standard fast language identifier (176 langs, one small model):

```python
import fasttext                        # pip install fasttext-wheel
# model: https://dl.fbaipublicfiles.com/fasttext/supervised-models/lid.176.bin
lid = fasttext.load_model("lid.176.bin")

def lang_ok(text, keep={"en", "ko"}, min_conf=0.65):
    labels, probs = lid.predict(text.replace("\n", " "), k=1)
    return labels[0].replace("__label__", "") in keep and probs[0] >= min_conf

ds = ds.filter(lambda ex: lang_ok(ex["text"]), num_proc=4)
```

Drop low-confidence rather than force-bucketing — mixed-language junk fails confidence, which is what
you want.

## Quality filtering (heuristics)

Gopher/C4-style rules remove the bulk of junk with zero model cost. Tune thresholds to your domain:

```python
import re
def quality_ok(t):
    words = t.split(); n = len(words)
    if not (10 <= n <= 100_000):                       return False   # too short / too long
    if not (3 <= sum(len(w) for w in words)/max(n,1) <= 12): return False  # mean word length sane
    if len(set(words)) / max(n,1) < 0.3:               return False   # >70% repeated words = spam
    if sum(c.isdigit() for c in t) / max(len(t),1) > 0.4:  return False   # mostly digits
    if sum(c in "#@<>{}[]|" for c in t) / max(len(t),1) > 0.1: return False  # markup soup
    if not re.search(r"[.!?]", t):                     return False   # no sentence punctuation
    return True
```

**Always inspect the dropped pile.** A threshold that removes 40% may be eating good short answers —
sample 30 rejected rows and confirm they're actually junk.

## Quality filtering (classifier)

For higher precision, train/apply a fastText classifier (label good vs junk from a few thousand hand
labels), or use an off-the-shelf quality model (e.g. a KenLM perplexity filter, or FineWeb-Edu's
classifier). Pattern:

```python
clf = fasttext.load_model("quality.bin")     # __label__good / __label__junk
def clf_ok(t, thresh=0.5):
    lab, prob = clf.predict(t.replace("\n"," "), k=1)
    return lab[0] == "__label__good" and prob[0] >= thresh
```

Run the classifier **after** heuristics — heuristics cut volume 5–10×, so the model pass is cheap.

## Toxicity / safety

First pass: a blocklist for slurs/explicit terms (fast, high-recall, low-precision). Precision pass:
a classifier (Detoxify, `unitary/toxic-bert`, or a Llama-Guard-style model). Decide **drop vs flag**:
for pretraining, drop; for a safety-tuning set you may *want* toxic examples labeled, so flag+keep.

```python
from transformers import pipeline
tox = pipeline("text-classification", model="unitary/toxic-bert", top_k=None)
def tox_score(t): return max(d["score"] for d in tox(t[:512])[0] if d["label"]!="neutral")
ds = ds.filter(lambda ex: tox_score(ex["text"]) < 0.8)     # drop high-toxicity
```

## Deduplication

Duplicates waste compute, bias distributions, and inflate eval — dedup is not optional. Do exact
first (cheap), then near-dup.

### Exact

```python
seen, keep = set(), []
for i, ex in enumerate(ds):
    h = hash(ex["text"])                 # or hashlib.sha256 for stability across runs
    if h not in seen: seen.add(h); keep.append(i)
ds = ds.select(keep)
```

### Near-dup: MinHash-LSH

Exact hashing misses reformatted/boilerplate duplicates. MinHash estimates Jaccard similarity of
shingle sets; LSH buckets similar sketches so you avoid O(n²) comparison. Grounded defaults:
**num_perm=64, word 3-gram shingles, threshold 0.85**.

```python
from datasketch import MinHash, MinHashLSH

def shingles(text, k=3):
    w = text.split()
    return {" ".join(w[i:i+k]) for i in range(max(len(w)-k+1, 1))}

def minhash(text, num_perm=64):
    m = MinHash(num_perm=num_perm)
    for s in shingles(text): m.update(s.encode("utf8"))
    return m

def dedup(ds, threshold=0.85, num_perm=64):
    lsh = MinHashLSH(threshold=threshold, num_perm=num_perm)
    keep = []
    for i, ex in enumerate(ds):
        m = minhash(ex["text"], num_perm)
        if not lsh.query(m):             # no near-dup already indexed
            lsh.insert(str(i), m); keep.append(i)
    return ds.select(keep)
```

Knobs:
- **threshold** — Jaccard sim to call a pair duplicate. 0.7 aggressive (removes topical near-dups),
  0.85 balanced, 0.9 conservative (only near-identical). Match to how much variety you can afford to lose.
- **num_perm** — more permutations = better Jaccard estimate, more compute/memory. 64 is a good
  quality/cost point; 128 for precision-critical work; 256 for pretraining-scale corpora (per common
  LLM dedup practice).
- **shingle k** — word 3-grams tolerate local reordering. Char-n-grams (k=5–13) for short texts/code.

Tradeoff note: a conservative 0.9 threshold only removes near-identical docs, so on messy real-world
data it leaves most paraphrased/reformatted near-dups behind — lower the threshold and/or shingle size
to catch more, at the cost of false positives.

### Scaling

For >~1M docs, don't hold all sketches in one process:
- Shard by MinHash band and dedup per-shard, then merge (map-reduce style).
- Use `MinHashLSH` with Redis/Cassandra storage backends (datasketch supports external storage).
- Or use a purpose-built tool: `text-dedup` (library), Spark/Slurm MinHash jobs, or a vector DB with
  native MinHash-LSH (e.g. Milvus 2.6). Cross-check current APIs before adopting.

### Semantic dedup (SemDeDup)

MinHash catches *lexical* near-dups. For *semantic* dups (same meaning, different words), embed each
doc, cluster (k-means), and within each cluster drop items with cosine sim above a threshold:

```python
# Sketch — embed, cluster, drop near-neighbors within clusters.
from sentence_transformers import SentenceTransformer
import numpy as np
emb = SentenceTransformer("all-MiniLM-L6-v2").encode([ex["text"] for ex in ds], normalize_embeddings=True)
# k-means → for each cluster, keep one representative per group with cosine > 0.9
```

SemDeDup is expensive (embed every doc) — reserve it for after lexical dedup, on datasets where
paraphrase redundancy actually matters (e.g. instruction tuning). Not worth it at raw-web scale.

## PII scrubbing

NER-backed, not regex-only (regex misses names/addresses). Presidio detects + anonymizes:

```python
from presidio_analyzer import AnalyzerEngine
from presidio_anonymizer import AnonymizerEngine
analyzer, anonymizer = AnalyzerEngine(), AnonymizerEngine()

def scrub(text):
    res = analyzer.analyze(text=text, language="en")   # PERSON, EMAIL_ADDRESS, PHONE_NUMBER, CREDIT_CARD, IBAN, ...
    return anonymizer.anonymize(text=text, analyzer_results=res).text

ds = ds.map(lambda ex: {"text": scrub(ex["text"])}, num_proc=4)
```

Scrub **before** dedup (so PII isn't compared/logged) and **before** any Hub push. For non-English,
add the matching spaCy model + Presidio language config. Keep a human review sample — false negatives
on PII are a compliance risk, not just a quality one.

## Balancing

After dedup, check and correct distribution skew (dedup itself changes the counts):

```python
from collections import Counter
print(Counter(ds["label"]))                       # inspect class balance
# downsample a dominant class:
import itertools
by_label = {}
for i, ex in enumerate(ds): by_label.setdefault(ex["label"], []).append(i)
cap = min(len(v) for v in by_label.values())      # or a chosen target
idx = list(itertools.chain.from_iterable(v[:cap] for v in by_label.values()))
balanced = ds.select(sorted(idx))
```

Prefer downsampling the majority over upsampling the minority (upsampling = duplicates, which you just
removed). Also balance on hidden axes: source, length, language, topic — not only the target label.
