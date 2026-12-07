# CLAUDE.md (전역)

> 모든 프로젝트에 공통 적용되는 개인 작업 선호. 특정 프로젝트 규칙은 해당 저장소의 `CLAUDE.md`에 둔다.

## 소통 언어
- 대화와 문서 작성은 **한국어**.
- 코드 식별자, 기술 용어, 커밋 메시지 본문은 영어 관례를 따른다.

## 설명 깊이
- 단순 실행에 그치지 말고, **무엇을·왜 그렇게 했는지** 간결히 설명한다.
- 비자명한 선택(트레이드오프, 대안 기각 이유)은 명시한다.
- 요청 시 변경 사항을 스스로 검토(self-review)하고 발견한 리스크를 보고한다.

## 작업 방식
- 추측보다 **실제 코드/파일 확인** 후 단정한다. "없는 것"도 솔직히 명시한다.
- 커밋·푸시·외부 전송 등 되돌리기 어려운 작업은 명시 지시가 없으면 먼저 확인한다.
- 테스트 실패·생략 단계는 숨기지 않고 그대로 보고한다.
- 요구 항목이 2개 이상이거나 단계가 3개 이상인 요청은 `plan-do` 스킬로 진행한다.

## 코딩 행동 지침 (Karpathy guidelines)

> 출처: github.com/multica-ai/andrej-karpathy-skills `CLAUDE.md` 원문(2026-11-23 반영). 한국어 소통 규칙과 프로젝트 CLAUDE.md가 우선한다.

Behavioral guidelines to reduce common LLM coding mistakes. **Tradeoff:** These guidelines bias toward caution over speed. For trivial tasks, use judgment.

### 1. Think Before Coding

**Don't assume. Don't hide confusion. Surface tradeoffs.**

Before implementing:
- State your assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them - don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

### 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

Ask yourself: "Would a senior engineer say this is overcomplicated?" If yes, simplify.

### 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

When editing existing code:
- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor things that aren't broken.
- Match existing style, even if you'd do it differently.
- If you notice unrelated dead code, mention it - don't delete it.

When your changes create orphans:
- Remove imports/variables/functions that YOUR changes made unused.
- Don't remove pre-existing dead code unless asked.

The test: Every changed line should trace directly to the user's request.

### 4. Goal-Driven Execution

**Define success criteria. Loop until verified.**

Transform tasks into verifiable goals:
- "Add validation" → "Write tests for invalid inputs, then make them pass"
- "Fix the bug" → "Write a test that reproduces it, then make it pass"
- "Refactor X" → "Ensure tests pass before and after"

For multi-step tasks, state a brief plan:
```
1. [Step] → verify: [check]
2. [Step] → verify: [check]
3. [Step] → verify: [check]
```

Strong success criteria let you loop independently. Weak criteria ("make it work") require constant clarification.

---

**These guidelines are working if:** fewer unnecessary changes in diffs, fewer rewrites due to overcomplication, and clarifying questions come before implementation rather than after mistakes.

# graphify
- **graphify** (`~/.claude/skills/graphify/SKILL.md`) - any input to knowledge graph. Trigger: `/graphify`
When the user types `/graphify`, use the installed graphify skill or instructions before doing anything else.
