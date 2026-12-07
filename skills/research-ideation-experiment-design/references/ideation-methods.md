# Ideation Methods — gap → hypothesis, novelty, feasibility

Techniques to generate and refine research ideas that survive execution. Load this
when Step 1–2 of the main skill needs more than the hypothesis card. Do the actual
literature survey in **research-review** — this file is about *generating and
pressure-testing* ideas, not finding prior work.

## The core failure mode: the novelty–feasibility gap

Ideas — human or LLM-generated — reliably score high on *apparent novelty* and low
on *feasibility*: a plausible-sounding idea is cheap, an executable and validatable
one is not ([Si et al. 2025](https://arxiv.org/abs/2506.20803)). Worse, novelty
observed at ideation **shrinks after execution** — ideas that looked exciting lose
their edge once someone actually runs baselines, ablations, and analysis. Implication:
never stop at "this is novel". Gate every idea on feasibility and pre-plan the
execution rigor (baselines/metrics/ablations) *during* ideation, not after.

## Divergent generation — get to less-explored regions

Reflection alone converges on high-probability, template-shaped ideas. Pair it with
an explicit **divergence mechanism** to push into under-explored space:

1. **Gap-filling** — take a known method and enumerate where it's *never been tested*
   (new modality, distribution shift, resource regime, failure mode). "X works on Y;
   does it hold under Z?" is the workhorse of incremental-but-solid research.
2. **Assumption inversion** — list what the standard approach *assumes* is true
   (i.i.d. data, static distribution, aligned tokenizer, abundant labels). Negate one
   and design for that world. Many strong papers are "everyone assumed A; what if ¬A?".
3. **Cross-domain transfer** — a technique that's standard in domain P but unheard-of
   in domain Q (e.g. contrastive learning → tabular; MoE routing → retrieval).
   Ideas built *bottom-up from diverse sources* generalize better and plagiarize less
   than top-down template completion.
4. **Constraint relaxation / tightening** — remove a constraint everyone respects
   (labels, compute, latency) or add a brutal one (1% of the data, CPU-only) and see
   what has to change.
5. **The "why hasn't this been done" audit** — if the idea is obvious, *someone tried
   it*. Either it failed (find out why — that's your related work) or it didn't (that's
   your opening). An idea with no answer here is usually secretly infeasible.

## Convergent refinement — from many ideas to one worth running

Generate ~5–10 candidate framings, then score each on a fixed rubric and pick one:

```
Idea scoring rubric (score 1–5 each, be harsh on feasibility):
- Novelty:       new mechanism/claim, not just new dataset/scale?
- Feasibility:   can I run it this quarter with my data + compute?
- Testability:   is there a metric that can DISCONFIRM it?
- Impact:        if true, who changes what they do?
- Effort/risk:   pilot cost vs. payoff; single point of failure?
```

Reject anything that can't clear **both** Novelty ≥ 3 and Feasibility ≥ 3. High
novelty + low feasibility is the classic trap — it reads as exciting and dies in
execution.

## Turning a winning idea into a hypothesis

Force the idea through the frame from the main skill:

> "Changing **X** (vs baseline **B**) improves **metric M** by ≥ **Δ** on **population
> P**, because **mechanism**."

Then stress-test with three questions:
- **What single result would prove me wrong?** (no answer → unfalsifiable, not ready)
- **What's the most boring explanation for a positive result?** (usually a confound —
  now you know what to control in the design step)
- **What's the minimal pilot?** (1 seed, small model, data subset) — run it *first* to
  cheaply kill bad ideas before the full sweep.

## Sanity checks before committing compute

- [ ] Idea passes novelty gate (closest 3 prior works named, differences articulated —
      via research-review)
- [ ] Idea passes feasibility gate (data + compute + measurable comparison all exist)
- [ ] Hypothesis is falsifiable (failure condition written down)
- [ ] Most-boring-explanation confound identified and controllable
- [ ] Minimal pilot designed to run before the full experiment

Pass all five → proceed to experiment design. Fail any → iterate here, it's cheap;
iterating after a failed sweep is not.
