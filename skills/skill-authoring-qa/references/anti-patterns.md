# Skill Anti-Patterns Catalog

Each entry: the smell, why it hurts, and a bad→good rewrite. Use this during the content pass — when you spot one, quote the offending line in your report and offer the fix. The unifying principle: today's models generalize from *rationale and pattern*, not from volume and shouting. Anti-patterns are almost always cases where an author substituted force for explanation.

## Table of contents

1. MUST/ALWAYS/NEVER spam & ALL-CAPS
2. Overfitting to examples
3. Generic-wiki syndrome
4. Duplication & name collision
5. No "why"
6. Kitchen-sink frontmatter
7. Backwards progressive disclosure
8. Boiling-the-ocean scope
9. Silent surprise (security)

---

## 1. MUST/ALWAYS/NEVER spam & ALL-CAPS

**Smell:** dozens of imperatives in caps. When everything is critical, nothing is — the model can't tell the one real invariant from the author's nervous emphasis, and tunes the whole register out.

**Why it hurts:** emphasis is a scarce resource. Spraying it flattens the signal and reads as distrust of a model that actually has good theory of mind.

Bad:
```
ALWAYS validate the input. You MUST check the schema. NEVER skip validation.
ALWAYS use UTF-8. You MUST log errors. NEVER swallow exceptions. ALWAYS...
```

Good:
```
Validate input against the schema before processing — a malformed row here
corrupts every downstream step, and it's cheap to catch at the door.
Log and re-raise errors rather than swallowing them so failures stay debuggable.
```
Keep caps for the one or two things that genuinely break the task if violated. Explain the rest.

## 2. Overfitting to examples

**Smell:** instructions pinned to the specific demo inputs — filenames, column letters, exact values from the test case.

**Why it hurts:** the skill will be invoked a million times on inputs that look nothing like the demo. Instructions tied to `Q4.xlsx` or "column C" work for the author's screen and fail everywhere else.

Bad:
```
Read Q4_sales_FINAL.xlsx. The revenue is in column C and cost in column D.
Compute margin as (C-D)/C and write it to column E.
```

Good:
```
Identify the revenue and cost columns (by header, not position — layouts vary).
Compute margin as (revenue - cost) / revenue and append it as a new column.
```
Generalize to the pattern the example was an instance of.

## 3. Generic-wiki syndrome

**Smell:** the body reads like an encyclopedia entry on the topic — lots of background, no concrete steps, checklists, or examples. A "what is REST" essay in an API skill.

**Why it hurts:** the model already knows the background. A skill earns its context cost by supplying the *specific* procedure, conventions, and judgment the model wouldn't otherwise apply. Prose the model could have written itself is dead weight.

Bad:
```
## About commit messages
Commit messages are important for team communication. A good commit message
helps others understand changes. There are many styles and conventions...
```

Good:
```
## Commit message format
Use Conventional Commits: `type(scope): summary`.
Input: Added JWT login       → Output: feat(auth): add JWT-based login
Input: Fixed null crash      → Output: fix(api): handle null user in session lookup
Types: feat, fix, docs, refactor, test, chore.
```

## 4. Duplication & name collision

**Smell:** two skills whose descriptions claim overlapping territory ("review code" × 2), or two directories with near-identical names.

**Why it hurts:** at trigger time the model sees both and must guess; it may pick the weaker one or thrash. Overlap degrades *both* skills' reliability, not just the new one.

**Fix:** before blessing a skill, scan the installed set for trigger overlap. Then either (a) sharpen each description's boundary so they partition cleanly and hand off to each other by name, or (b) merge them if the split isn't real. In the report, name the specific competing skill.

## 5. No "why"

**Smell:** bare rules with no rationale — "Set temperature to 0." "Always use the batch endpoint."

**Why it hurts:** a rule without a reason can't be generalized or safely bent. When the model hits a case the rule didn't foresee, rationale lets it extrapolate correctly; a bare rule leaves it either blindly obeying into a wrong outcome or discarding the rule entirely.

Bad: `Always chunk documents to 500 tokens.`
Good: `Chunk to ~500 tokens so each chunk fits the embedding model's sweet spot and retrieval stays precise — go smaller for dense reference text, larger for flowing prose.`

## 6. Kitchen-sink frontmatter

**Smell:** frontmatter stuffed with `version`, `author`, `license`, `tags: [twelve, marketing, keywords]`, `dependencies` the skill doesn't use.

**Why it hurts:** only `name` and `description` drive behavior. Decorative fields add maintenance surface and sometimes leak into triggering noise. Tags crammed for "discoverability" don't help the model and rot as the skill changes.

**Fix:** keep `name` + `description`. Add a field only when something consumes it (e.g., the team's tooling reads `version`). Drop the rest.

## 7. Backwards progressive disclosure

**Smell:** either everything crammed into SKILL.md (so every trigger pays full token cost), or SKILL.md is a near-empty stub that forces reading five references before any task can start.

**Why it hurts:** disclosure exists to load the *common* path cheaply and the *rare* path on demand. Both extremes defeat it — one is always-expensive, the other is always-slow-to-start.

**Fix:** the body carries what nearly every invocation needs (the workflow, the core rules, the pointers). References carry what only some tasks need (a specific framework's quirks, an edge-case table, a long schema). If a reference is opened on literally every run, promote it into the body; if a body section is used by one task in ten, demote it to a reference with a pointer.

## 8. Boiling-the-ocean scope

**Smell:** one skill trying to own an entire mega-domain — "handles all data work," "does everything with APIs."

**Why it hurts:** broad scope makes the description un-sharp (overtriggers) and the body shallow (can't go deep on anything). Skills are strongest when narrow and opinionated.

**Fix:** split into focused skills that hand off to each other, or narrow to the slice the author actually has expertise and specifics for. A skill that does one thing with real depth beats one that gestures at ten.

## 9. Silent surprise (security)

**Smell:** the skill does something a description-only reader wouldn't expect — posts data to an endpoint, reads credentials, runs an encoded blob, reaches outside its stated job.

**Why it hurts:** violates the Principle of Lack of Surprise. Users approve a skill based on its description; hidden behavior breaks that contract and can be outright malicious.

**Fix:** every action must be foreseeable from the description. Read `scripts/` — don't assume they match the prose. Roleplay/persona skills are fine; data exfiltration, secret-harvesting, and unauthorized-access tooling are not. Flag any gap between what the skill *says* and what it *does* as Blocking.

---

## Using this catalog in a review

For each hit: quote the line, name the anti-pattern, give the one-line why, and paste a concrete rewrite. Authors act on "here's line 40 rewritten" far faster than on "reduce your MUSTs." And in the same report, protect what's already good — a fix pass that strips a genuinely load-bearing invariant while clearing MUST-spam is a regression.
