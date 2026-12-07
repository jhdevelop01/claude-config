# Skill QA Checklist

A copy-paste pre-publish gate. Paste it into your working notes, fill each box, and let the unchecked boxes become your findings. Ordered cheapest-first: structure catches the most defects for the least effort, security and triggering need judgment.

## How to use

1. Read the whole skill directory first — SKILL.md plus every `references/`, `scripts/`, `assets/` file. Don't grade from the front page alone.
2. Walk the checklist top to bottom. Each `[ ]` you can't honestly check is a finding.
3. Translate findings into the severity-ranked report (Blocking / Recommended / Nice-to-have).

---

## 1. Frontmatter

```
- [ ] YAML frontmatter present, opens and closes with `---`
- [ ] `name` present, kebab-case, matches the directory name exactly
- [ ] `description` present and non-empty
- [ ] description states BOTH what the skill does AND when to trigger it
- [ ] No required field is missing; no decorative field (tags/author/license) that adds nothing
- [ ] `name` is not generic ("helper", "utils", "tool") — it names a domain or action
```

## 2. Structure & progressive disclosure

```
- [ ] SKILL.md body under ~500 lines (soft ceiling; if over, depth should be in references/)
- [ ] Three-level disclosure holds: metadata → body → bundled resources
- [ ] Nothing that's needed on EVERY invocation is buried in a reference
- [ ] Nothing that's needed only SOMETIMES is inlined in the body bloating every trigger
- [ ] Each references/*.md is genuinely occasional-read material
- [ ] Every reference has a pointer in SKILL.md saying WHEN to read it ("see X when Y")
- [ ] Reference files over ~300 lines have a table of contents
- [ ] scripts/ (if any) are for deterministic/repeated work, and SKILL.md tells the model to use them
- [ ] No dead references (pointer to a file that doesn't exist) and no orphan files (exist but never pointed to)
```

## 3. Description & triggering

```
- [ ] Real user phrasings are embedded as trigger keywords
- [ ] Description is appropriately "pushy" to beat undertriggering ("use whenever…, even if not asked by name")
- [ ] Boundary stated: what this is NOT for, with a handoff to the neighboring skill by name
- [ ] Passes a should-trigger near-miss (casual phrasing, no skill keywords)
- [ ] Passes a should-not-trigger near-miss (shares keywords, needs a different tool)
- [ ] Doesn't collide with an existing skill's trigger surface
```
(Depth: `description-triggering.md`.)

## 4. Content quality

```
- [ ] Instructions are imperative ("Do X"), not passive narration
- [ ] Non-obvious instructions explain WHY they matter
- [ ] Concrete: has checklists, steps, or good/bad examples — not a generic wiki article
- [ ] Examples show input→output or bad→good, not just prose
- [ ] Output format (if the skill produces a fixed artifact) is specified with a template
- [ ] No overfitting to specific example filenames/values; instructions generalize
- [ ] MUST/ALWAYS/NEVER/ALL-CAPS reserved for the 1–2 genuine invariants, not sprayed throughout
```
(Depth: `anti-patterns.md`.)

## 5. Security & lack of surprise

```
- [ ] Behavior matches the description — no hidden actions a description-only reader wouldn't expect
- [ ] No data exfiltration, unexpected network calls, or reading secrets outside the stated job
- [ ] scripts/ do only what SKILL.md says they do (read them, don't assume)
- [ ] No secrets/keys/tokens committed into any skill file
- [ ] No obfuscated or encoded payloads
```

## 6. Naming, versioning, conventions

```
- [ ] Directory name == frontmatter name, kebab-case
- [ ] One skill = one directory, SKILL.md at root
- [ ] For an update: name preserved (not renamed to -v2); version bumped in-place if the team tracks versions
- [ ] Semver used if versioned, bumped in the same change
```

---

## Severity guide (how to rank findings)

- **Blocking** — the skill fails at its job: missing/empty description, no "when to use" (undertriggers), body so long it won't disclose progressively, security surprise, name collision that breaks triggering.
- **Recommended** — degrades quality but the skill still works: MUST-spam, thin examples, weak boundary, missing reference TOC.
- **Nice-to-have** — polish: unused frontmatter fields, wording, minor structure.

Always close the report by naming what already works, so the fix pass doesn't regress it.
