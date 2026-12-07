# Description & Triggering QA

The `description` field is the entire triggering mechanism. When Claude decides whether to consult a skill, it sees only the skill's `name` + `description` in its `available_skills` list — not the body, not the references. A perfect body behind a vague description is a skill that never fires. This reference is how to diagnose and fix that.

## Table of contents

1. How triggering actually works
2. The two failure modes
3. The description formula
4. Near-miss pressure testing
5. should-trigger / should-not-trigger template
6. Worked examples (bad → good)
7. Quick diagnosis flowchart

---

## 1. How triggering actually works

- Claude reads every skill's `name` + `description` and decides, per task, whether to open one.
- Claude only bothers consulting a skill for tasks it *can't* trivially handle itself. A one-step "read this PDF" may not trigger any skill even with a perfect description, because the base tools already cover it. **Multi-step, specialized, or ambiguous tasks are where triggering matters.**
- Consequence for QA: judge a description against *substantive* queries a user would actually type, not toy one-liners. If your test query is so simple the model wouldn't need help, it tells you nothing about description quality.

## 2. The two failure modes

**Undertriggering (the common one).** The skill would help but doesn't fire. Causes: description describes *what* but never *when*; uses internal jargon instead of the words users type; too timid ("can help with formatting"). Current models lean toward undertriggering, so descriptions should be deliberately a little pushy.

**Overtriggering.** The skill fires on adjacent tasks it shouldn't own, elbowing aside the correct tool. Causes: description claims broad territory ("handles all data tasks"), no stated boundary, keyword overlap with a neighbor skill. Fix by naming what it's *not* for and handing off by name.

A description can suffer both at once: too vague to catch its real cases, too broad to stay out of others'.

## 3. The description formula

A strong description carries four things, in roughly this order:

1. **What it does** — concrete verbs and the object domain. ("Clean and reshape tabular data files (CSV, TSV, Excel)…")
2. **When to use it** — the situations and the *phrases a user would actually type*. ("Use when the user hands you a messy spreadsheet and wants it tidied, reshaped, or normalized…")
3. **A pushy nudge** — cover the case where the user doesn't name the skill or filetype. ("…even if they don't say 'clean' or 'reshape'.")
4. **The boundary + handoff** — what it's *not* for, pointing at the neighbor by name. ("Not for DB schema migrations (see db-migration) or charts (see dataviz).")

Embed keywords naturally in service of these — don't append a keyword salad. The phrases matter because they're what the user's query will echo.

## 4. Near-miss pressure testing

The cheap, decisive test. For any description, hand-write two adversarial queries:

- **should-trigger near-miss:** the skill's real use case, phrased *casually and without the skill's keywords*. If the description only matches when the user parrots its exact words, it'll undertrigger in the wild.
- **should-not-trigger near-miss:** a query that *shares keywords or concepts* but genuinely needs a different tool. If a naive keyword match would fire the skill here, the boundary is too weak.

The point of near-misses is they're *hard*. A should-not-trigger of "write a fibonacci function" for a PDF skill tests nothing — it's obviously irrelevant. The useful negative shares surface with the skill and still shouldn't fire.

## 5. should-trigger / should-not-trigger template

Build ~16–20 queries (roughly half each) to audit a description. Make them realistic: file paths, real casual phrasing, typos, backstory, company names — the texture of things people actually type.

```json
[
  {"query": "ok the analytics team dumped a csv in my downloads (messy_export_v3.csv), tons of dupe rows and the date column is half text half numbers — can you sort it out", "should_trigger": true,  "why": "core use case, no skill keywords"},
  {"query": "reshape this wide table to long so i can chart it in the next step", "should_trigger": true,  "why": "pivot/unpivot phrased casually"},
  {"query": "i need to add an index to the orders table before this migration runs, it's locking prod", "should_trigger": false, "why": "shares 'table' but it's a DB migration → db-migration"},
  {"query": "turn this cleaned csv into a bar chart with a legend", "should_trigger": false, "why": "data-adjacent but it's viz → dataviz"}
]
```

Include: different phrasings of the same intent (formal + casual), cases where the user never names the skill, an uncommon-but-valid case, and a case where this skill competes with a neighbor and should win. For negatives, lean entirely on near-misses.

If the description mis-sorts any of these when you read it as Claude would, that's a concrete finding with a concrete fix.

> To *run* this eval loop automatically (train/test split, iterate the description), that's skill-creator's `run_loop.py` description-optimizer — hand off. This reference is for hand-auditing and hand-fixing during review.

## 6. Worked examples

**Example 1 — undertriggering fixed**

Bad: `A skill for API documentation.`
- No "when," no user phrasing, no push. Fires only if the user literally says "API documentation skill."

Good: `Design, review, and document REST/HTTP APIs — endpoint schemas, request/response shapes, error codes, pagination, versioning, and OpenAPI specs. Use whenever the user is sketching a new endpoint, arguing about response shape, syncing frontend and backend contracts, or writing an OpenAPI/Swagger file — even if they just paste a route handler and ask "does this look right." Not for GraphQL schema design.`

**Example 2 — overtriggering fixed**

Bad: `Handles all your testing needs.`
- "All" invites it to fire on every test-adjacent query and fight every other test skill.

Good: `Write and review BACKEND tests and CI — unit/integration/e2e coverage, mocks, fixtures, seed data, CI gates — framework-aware (pytest/FastAPI, NestJS, Spring, Django). Use when adding or auditing server-side tests or a CI pipeline. Not for frontend/component tests (see the frontend testing skill) or load/perf testing.`

## 7. Quick diagnosis flowchart

```
Skill isn't firing when it should
  → description missing "when to use"?            → add situations + user phrasing
  → uses jargon not the words users type?         → embed real phrasings
  → too timid?                                    → make it pushy ("use whenever…, even if…")

Skill fires on the wrong tasks
  → claims broad territory ("all X")?             → narrow to the real scope
  → no boundary?                                  → add "Not for … (see <neighbor>)"
  → keyword overlap with a neighbor?              → differentiate scope, name the handoff

Passes casual read but you're unsure
  → write the two near-miss queries, read as Claude would, see which way it sorts
```
