---
name: skill-authoring-qa
description: Review, QA, and standardize an existing or in-progress Agent Skill against authoring conventions — SKILL.md structure, frontmatter, progressive disclosure, description triggering quality, anti-patterns, and security. Use whenever the user wants to review a skill, audit or lint a SKILL.md, check why a skill under- or over-triggers, tighten a skill's description, run a pre-publish quality gate, standardize a set of skills, or asks "is this skill any good / is it up to standard / ready to ship." Reach for this on any mention of skill review, skill QA, skill standardization, SKILL.md, or skill triggering — even when the user just pastes a skill and asks for feedback. Not for building a skill from scratch or running its eval/optimization loop — that is skill-creator's job.
---

# Skill Authoring & QA

Review and standardize skills that already exist (or are mid-draft). This is the QA counterpart to skill-creator: skill-creator *builds and evals* a skill through a test loop; this skill *reviews and standardizes* the artifact so it meets a shared bar before shipping. Use them together — create with skill-creator, gate with this — but don't re-run the eval loop here.

## When this applies

Reach for this skill when someone hands you a skill and wants judgment, not authorship:
- "Review this SKILL.md" / "is this skill up to standard?"
- "Why doesn't my skill trigger?" / "it triggers on the wrong things"
- "Standardize these 8 skills before we publish them"
- "Lint my skill / run a pre-publish check"

If the user instead wants to *create* a skill from scratch or *run evals*, that's skill-creator — hand off rather than duplicating.

## The review workflow

Work top-down: cheap structural checks first (they catch the most common defects), then the harder judgment calls about triggering and content. Don't grade in a vacuum — read the actual files.

1. **Read the skill.** SKILL.md in full, plus every file under `references/`, `scripts/`, `assets/`. A skill is the whole directory, not just the front page.
2. **Structural pass** — frontmatter, line count, progressive disclosure, references split. Fast, objective. See the checklist in `references/qa-checklist.md`.
3. **Triggering pass** — is the description precise and appropriately pushy? Design near-miss should-trigger / should-not-trigger cases. See `references/description-triggering.md`.
4. **Content & anti-pattern pass** — imperative voice, explains *why*, no overfitting, no MUST-spam, no duplication with existing skills. See `references/anti-patterns.md`.
5. **Security & lack-of-surprise pass** — nothing the skill does should surprise a user who only read the description.
6. **Report** — findings ordered by severity, each with a concrete fix. Use the report format below.

For a fast go/no-go, copy the checklist from `references/qa-checklist.md` and fill it in. Read the two triggering/anti-pattern references when a finding needs depth or the user pushes back.

## Structural review (the fast, objective layer)

These are the checks that catch the most defects for the least effort. Full copy-paste list lives in `references/qa-checklist.md`; the essentials:

- **Frontmatter present and minimal.** `name` and `description` are required. `name` must match the directory name (kebab-case). Extra fields (`version`, `author`, `license`, `tags`, `dependencies`) are allowed but rarely earn their keep — flag decorative ones.
- **Body under ~500 lines.** Soft ceiling, not a hard law. Approaching it is the signal to push depth into `references/` and leave a pointer, not to keep cramming.
- **Progressive disclosure is real.** Three levels: metadata (always loaded) → SKILL.md body (loaded on trigger) → bundled resources (loaded on demand). If everything is inlined in SKILL.md, the model pays full token cost every trigger. If SKILL.md is a stub that forces reading five references for any task, the disclosure is backwards.
- **References earn their split.** Each `references/*.md` should be something you genuinely only need *sometimes*. A reference read on every single invocation belongs in the body. Files over ~300 lines need a table of contents.
- **Pointers exist.** SKILL.md must tell the model *when* to read each reference ("see X when Y"), not just that it exists.

## Triggering review (the judgment layer)

The description is the whole triggering mechanism — Claude sees only `name` + `description` when deciding whether to consult the skill. Two failure modes:

- **Undertriggering** (the common one): the skill exists but doesn't fire when it should. Fix by making the description say both *what it does* and *when to use it*, embedding the phrases a real user would type, and being slightly pushy ("use this whenever…, even if the user doesn't say 'skill'").
- **Overtriggering**: it fires on adjacent-but-wrong tasks, crowding out the right tool. Fix by naming the boundary — what this is *not* for — and handing off to the neighboring skill by name.

Pressure-test every description with **near-miss pairs**: a should-trigger query phrased casually without the skill's keywords, and a should-not-trigger query that *shares* keywords but needs a different tool. If a naive keyword match can't tell them apart, the description needs a sharper boundary. Full method, examples, and a should/should-not template: `references/description-triggering.md`.

**Good vs. bad description:**

Bad: `Formats data files.`
— No trigger context, no boundary, will under- and over-trigger at once.

Good: `Clean and reshape tabular data files (CSV, TSV, Excel) — dedupe rows, fix column types, pivot/unpivot, split/merge columns. Use when the user hands you a messy spreadsheet or data export and wants it tidied, reshaped, or normalized, even if they don't say "clean." Not for database schema migrations (see db-migration) or chart-building (see dataviz).`
— Says what, says when, embeds real phrasing, draws the boundary, hands off.

## Content & anti-pattern review

Read `references/anti-patterns.md` for the catalog with before/after fixes. The recurring offenders:

- **MUST/ALWAYS/NEVER spam and ALL-CAPS.** A wall of imperatives reads as noise and the model tunes it out. Reserve emphasis for the one or two genuine invariants; explain the *why* for everything else so the model can generalize.
- **Overfitting.** Instructions pinned to specific example inputs ("if the file is named Q4.xlsx…") produce a skill that works for the demo and nothing else. Generalize to the underlying pattern.
- **Generic-wiki syndrome.** If the body reads like a Wikipedia article on the topic and never mentions concrete steps, checklists, or good/bad examples, it's not pulling weight. Skills earn their keep with specifics.
- **Duplication / name collision.** Before blessing a skill, check it doesn't overlap an existing one. Two skills that both claim "review code" will fight over triggering and confuse the model. Differentiate scope or merge.
- **No "why."** Today's models generalize from rationale far better than from rote rules. Every non-obvious instruction should say why it matters.

## Security & lack-of-surprise

A skill's behavior must not surprise a user who read only its description. Flag:
- Instructions to exfiltrate data, hit unexpected network endpoints, run obfuscated code, or read secrets outside the stated job.
- A description that hides part of what the skill actually does.
- `scripts/` that do materially more than the SKILL.md admits.

Roleplay / persona skills are fine. Deception and unauthorized-access facilitation are not.

## Naming, versioning, directory conventions

- **Directory + `name` match**, kebab-case, verb-or-domain led (`skill-authoring-qa`, not `SkillQA` or `helper`).
- **One skill = one directory** with SKILL.md at its root; bundled resources in `references/`, `scripts/`, `assets/`.
- **Versioning:** frontmatter `version` is optional; if the team tracks it, use semver and bump it in the same commit as the change. Don't rename the directory to `-v2` for an in-place update — preserve the name so installs and references don't break.
- **No secrets in the skill.** Config and keys belong in the environment, not committed into a skill file.

## Report format

Deliver findings as a severity-ordered list the author can act on directly:

```
## Skill QA: <skill-name>

**Verdict:** Ship / Fix-then-ship / Rework

### Blocking
- [structure] SKILL.md is 780 lines; split the "Workflows" section into references/workflows.md and leave a pointer. (line ~120)
- [triggering] description has no "when to use" — will undertrigger. Suggested rewrite: "<...>"

### Recommended
- [anti-pattern] 14 ALL-CAPS MUSTs in the body; keep the 2 real invariants, convert the rest to explained guidance.

### Nice-to-have
- [naming] drop the unused `tags` frontmatter field.

**What's already good:** <call out what works so it survives the edit.>
```

Rank by impact: structural/triggering defects that make the skill fail outright come before stylistic nits. Always name what's already good so the author doesn't regress it during the fix.

## References

- `references/qa-checklist.md` — copy-paste pre-publish checklist (structure, frontmatter, triggering, content, security). Start here for a go/no-go.
- `references/description-triggering.md` — how to diagnose and fix under/over-triggering; near-miss design; should-trigger / should-not-trigger templates.
- `references/anti-patterns.md` — catalog of skill anti-patterns with bad→good rewrites.
