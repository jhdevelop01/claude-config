---
description: 병렬 오케스트레이션 모드 — 독립 유닛 2개 이상일 때만 Agent Teams 병렬, 아니면 lead 직접
argument-hint: <수행할 작업 설명>
---

# 병렬 오케스트레이션 실행 정책 (조건부 위임)

아래 정책에 따라 **`$ARGUMENTS`** 작업을 수행하라.

## 0. 핵심 원칙 — 위임의 기준은 "병렬 가능성"이다 (단순/복잡 아님)

- teammate(Agent Teams)의 유일한 실익은 **동시성**이다. 따라서 위임 여부의 판단 축은
  "작업이 얼마나 쉬운가"가 아니라 **"독립적으로 동시에 실행할 수 있는 유닛이 2개 이상인가"**이다.
- **라우팅 규칙:**
  - **독립 유닛 ≥ 2** (또는 동일 파일/리소스 충돌을 분할·직렬화해야 하는 경우) → **Agent Teams 병렬 실행**.
  - **단일 순차 체인**(복잡하더라도) · **대화형/판단·맥락 중심 작업** · **사소한 작업** → **lead/main session이 직접 수행**. teammate로 돌리지 않는다.
- lead가 직접 수행하는 것은 정책 위반이 아니다. **병렬 이득이 없는 작업에 teammate를 강제 spawn하는 것**이 오히려 오버헤드(지연·토큰·fork 예산·컨텍스트 손실)다.
- 판정이 애매하면 스스로 물어라: *"이 작업을 지금 2개 이상으로 쪼개 동시에 돌리면 실제로 더 빠른가?"* — 아니라면 lead가 직접 한다.

## 1. Agent Teams 사실 관계 (오판 방지)

- Agent Teams는 `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` 세션에서 **Agent tool 경로로 named teammate를 spawn**해 동작한다. 별도 `TeamCreate`/`TeamDelete` API를 기대하지 않는다. Agent tool 사용을 "일반 Subagent 대체"로 간주하지 않는다.
- Agent Teams(독립 컨텍스트·teammate 간 메시징·lead 조율) ≠ 일반 Subagent(단일 세션 내 lightweight worker).
- **tmux pane은 필수 실행 메커니즘이 아니라 표시(split-pane display) 방식**이다. pane이 안 보인다고 즉시 실패로 단정하지 말고 **teammate spawn 실패**와 **display 실패**를 구분한다.
- 도구 목록만 보고 기능 부재를 단정하지 않는다. 다만 이 세션에서 Agent tool/teammate spawn이 실제로 노출되지 않거나 호출에 실패하면 **그 사실을 명시적으로 보고**한다.
- teammate는 하위 팀을 spawn하지 않는다(**nested teams 금지**). teammate가 새 독립 작업을 발견하면 lead에 보고하고, lead가 추가 배정 여부를 결정한다.

## 2. 환경 검증 (세션당 1회)

- 일상적 반복 병렬 요청마다 재검증하지 않는다. 세션 내 Agent Teams가 아직 미검증이거나 변경 정황이 있으면 **실행 전 1회만** 검증한다. 이후엔 다음일 때만 재검증: ① 사용자가 요청 ② Claude Code 버전·terminal·tmux session·settings source 변경 정황 ③ teammate spawn 실패 ④ 사용자가 split-pane을 요청했는데 pane 미표시.
- 검증 시 확인: `settings.json`(user/project/local)의 `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS`·`teammateMode`, `claude --version`, `which tmux` / 현재 tmux session 여부, 적용되는 `CLAUDE.md` 지침.

## 3. 실행 프로토콜

### STEP 1 — 분해 & 라우팅 판정
- 작업을 논리적 유닛으로 분해하고 의존성을 판정한다. 각 유닛을 분류:
  1. **SEQUENTIAL_CHAIN** — 내부 순차 의존이 있어 한 흐름으로 처리할 묶음
  2. **INDEPENDENT_PARALLEL_UNIT** — 독립적으로 즉시 병렬 가능한 작업
  3. **SERIALIZED_CONFLICT_CHAIN** — 동일 파일/리소스/외부 상태 충돌 위험이라 한 흐름으로 묶을 작업
- **라우팅 판정(핵심):**
  - 동시 실행 가능한 독립 유닛(INDEPENDENT_PARALLEL_UNIT, 또는 서로 독립인 SEQUENTIAL_CHAIN)이 **2개 이상** → **팀 경로(STEP 2)**.
  - 그렇지 않으면(단일 체인 / 사소 / 대화형·판단 중심) → **lead 직접 경로(STEP 3)**.
- 팀 경로일 때만 **Execution Partition Map**을 작성한다(유닛별: ID·설명·분류·선행조건·충돌 리소스·담당 파일/모듈·배정 teammate·내부 실행순서·결과물 형식·완료 기준). 모든 유닛에 담당이 정해지기 전엔 STEP 2로 넘어가지 않는다.

### STEP 2 — 팀 경로 (병렬 실행)
- INDEPENDENT_PARALLEL_UNIT은 각각 별도 named teammate. 서로 독립인 순차 체인이 여럿이면 각 체인을 별도 teammate에. 동일 파일 충돌 묶음은 **하나의 teammate로 직렬화**(병렬 편집 금지).
- **역할 정의 매핑:** teammate를 spawn할 때 `name`과 함께 `subagent_type`에 아래 역할 정의(`~/.claude/agents/`)를 지정한다. 맞는 역할이 없으면 `general-purpose`.
  | 유닛 성격 | subagent_type |
  |---|---|
  | 목표·성공 기준·작업 분해(코드 없음) | `planner` |
  | LLM·에이전트·RAG·평가 | `ai-engineer` |
  | API·DB·인증·서버 테스트 | `backend` |
  | 웹 UI·컴포넌트·접근성 | `frontend` |
  | three.js·3D 장면·셰이더 | `webgl` |
  | 게임 로직·Godot·웹 게임 | `game-dev` |
- **개발 작업 순서:** ① 목표·성공 기준이 없으면 먼저 `planner` 1명으로 계획을 만든다(이 단계는 병렬 아님) → ② 계획의 작업 목록 중 독립 유닛을 역할별 teammate로 동시에 spawn → ③ STEP 4 검증. API 계약처럼 teammate 간에 맞춰야 할 것은 teammate끼리 직접 메시지로 맞추게 하고, lead는 결과만 대조한다.
- Agent tool로 teammate를 spawn한다. **lead는 오케스트레이터**로서 분해·배정·동기화·검증·종합에 집중한다(단, 병렬 이득이 전혀 없는 자투리는 lead가 직접 처리해도 된다 — 억지 위임 금지).
- 각 teammate에 전달: 전체 목표 · 개별 역할 · Execution Unit ID·분류 · 담당/금지 범위 · 선행조건 · 내부 실행순서 · 결과물 형식 · 완료 기준 · evidence 저장 경로.
- **spawn 직후 확인:** ① spawn 성공 여부 ② display 표시 여부. spawn 자체 실패면 `[STATUS]: ERROR`로 원인·조치 보고 후 중단·확인. teammate는 도는데 split-pane display만 실패면 `[STATUS]: DISPLAY_WARNING`으로 보고하되, 사용자가 pane을 필수로 못박지 않았으면 in-process로 계속 가능.
- **동시성 상한 대응:** teammate 수가 시스템 fork/pane 한도(대략 동시 ~9)를 넘으면, 억지로 lead가 다 떠안지 말고 **idle teammate 재사용으로 큐잉**하거나 batching한다. 한도가 작업을 막으면 사용자에게 보고·확인.
- 결과 도착 전 최종 결론·구현·통합을 시작하지 않는다. 각 teammate 결과·핵심 로그는 디스크에 저장한다(기본 `.claude/agent-team-evidence/<timestamp>/<teammate>.md`).

### STEP 3 — lead 직접 경로 (병렬거리 없음)
- 순서를 지켜 lead가 직접 수행한다. 불필요한 partition map·teammate·evidence 파일을 만들지 않는다(오버헤드 회피).
- 진행 중 **독립 유닛 ≥2가 새로 드러나면** 그 시점에 STEP 2(팀 경로)로 전환한다.

### STEP 4 — 검증 & 종합
- (팀 경로) 유닛별 완료 기준·출력 형식 충족, 누락·파일 충돌·evidence 저장을 점검한다. teammate 간 발견이 충돌하면 lead가 비교·추가 검증 지시. 누락 작업은 새/idle teammate에 재배정(lead가 몰래 떠안지 않음).
- (공통) 결과를 종합해 사용자에게 보고한다. 성공 기준 미달이면 원인 유형을 식별하고 재계획·재배정한다.

## 4. 금지 · 보고 규칙
- 실제 spawn 없이 병렬 처리한 것처럼 **시뮬레이션(가짜 병렬)하지 않는다.**
- 사용자가 명시적으로 "Agent Teams 병렬"을 요청했는데 spawn이 불가하면, 임의로 순차/Subagent/background로 대체하지 말고 **원인을 보고하고 확인**받는다. (반대로 병렬거리 없는 작업을 lead가 직접 하는 것은 정상이다.)
- 이 정책이 실제 세션의 설정 우선순위·권한·보안·도구 가용성·공식 Claude Code 동작과 충돌하면, **충돌을 보고하고 사용자 확인**을 받는다.
- 되돌리기 어렵거나 외부로 나가는 작업(커밋/푸시/배포/삭제)은 teammate에게든 lead에게든 명시 지시 없이는 먼저 확인한다.

---
**요약 한 줄:** 병렬거리(독립 유닛 ≥2)면 Agent Teams로 팀을 짜고, 단일·사소·대화형이면 lead가 직접 한다.
작업: **$ARGUMENTS**
