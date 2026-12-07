---
name: agent-orchestration
description: Use when designing, building, or reviewing multi-agent or LLM orchestration systems — deciding workflow (deterministic) vs agent (autonomous), and picking/implementing architecture patterns (prompt chaining, routing, parallelization, orchestrator-workers/supervisor, evaluator-optimizer). Triggers on "multi-agent", "멀티에이전트", "오케스트레이션", "orchestration", "supervisor", "agent workflow", "LangGraph", "CrewAI", "Mastra", "agent handoff", "fan-out", "human-in-the-loop", "checkpointing", "state graph", or choosing a framework for agents. Reach for this whenever you are coordinating, routing, or handing off work between multiple LLM calls or agents — even if you don't call it "orchestration" — before wiring agents together by hand. Not for individual tool-schema design (see tool-calling-mcp-design), agent evaluation (agent-evaluation-harness), or tracing (llmops-evaluation-tracing).
---

# Agent Orchestration

너는 지금 여러 LLM 호출·툴·에이전트를 어떻게 엮을지 설계·구현·리뷰하는 중이다. 가장 흔한 실수는 **결정적 워크플로우로 충분한 문제에 자율 에이전트를 얹는 것** — 비용·지연·비결정성이 폭발하고 디버깅이 불가능해진다. 이 스킬의 첫 번째 임무는 코드가 아니라 **판단**이다.

**근거 원칙 (Anthropic, "Building effective agents").** 항상 가장 단순한 것에서 시작하라. 많은 패턴은 프레임워크 없이 몇 줄의 직접 API 호출로 구현된다. 복잡성은 결과가 **측정 가능하게** 좋아질 때만 추가한다. 성공은 가장 정교한 시스템이 아니라 **필요에 맞는 시스템**을 만드는 것이다.

---

## Phase 1 — Workflow냐 Agent냐 (먼저 결정하라)

이 구분이 나머지 모든 결정을 지배한다. 코드 짜기 전에 반드시 답하라.

| | **Workflow (결정적)** | **Agent (자율)** |
|---|---|---|
| 정의 | 사전 정의된 코드 경로가 LLM·툴을 오케스트레이션 | LLM이 스스로 프로세스·툴 사용을 동적으로 결정 |
| 언제 | 작업을 **고정된 단계로 분해 가능**, 경로 예측 가능 | 단계 수·순서를 **예측 불가**, 하드코딩 불가능한 열린 문제 |
| 예 | 문서 요약→번역→검증, 티켓 분류 후 라우팅 | GitHub 이슈 해결, computer-use, 개방형 리서치 |
| 트레이드오프 | 저지연·저비용·재현 가능·디버깅 용이 | 유연하지만 고비용·고지연·비결정적 |

**기본값: workflow.** 명확한 결정 규칙으로 표현할 수 있으면 agent를 쓰지 마라. Agent는 (1) 유연성이 실제로 필요하고 (2) 규모 있는 의사결정을 LLM에 위임해야만 풀리는 문제에서만 정당화된다. Agent를 쓰더라도 실패 비용이 큰 곳(파일 쓰기, 외부 전송)에는 **human-in-the-loop 체크포인트**와 **명확한 stop condition**(최대 반복 수 등)을 넣어라.

의사결정 자세히: `references/patterns.md`.

---

## Phase 2 — 아키텍처 패턴 선택

Anthropic 가이드의 5개 워크플로우 패턴 + 자율 에이전트. **위에서 아래로 내려갈수록 유연성↑ 비용·비결정성↑.** 가장 위에서 시작하라.

| 패턴 | 핵심 메커니즘 | 언제 쓰나 |
|---|---|---|
| **Prompt chaining** | 각 LLM 호출이 이전 출력을 처리, 사이에 프로그램적 게이트(검증) | 작업이 **고정 순차 단계**로 깔끔히 분해될 때. 지연↔정확도 트레이드 |
| **Routing** | 입력을 분류 → 전문화된 다운스트림 경로로 분기 | 입력 카테고리가 **뚜렷하고 분류가 신뢰성 있을 때**. 쉬운 건 소형 모델로 |
| **Parallelization** | *Sectioning*(독립 하위작업 병렬) / *Voting*(같은 작업 N회) | 하위작업이 독립이거나, 다관점/다표결로 신뢰도↑ 필요 시 |
| **Orchestrator-workers** | 중앙 LLM이 작업을 **동적으로** 분해·위임·종합 | 하위작업을 **사전에 예측 불가**, 입력마다 분해가 달라질 때 (예: 다중 파일 코드수정) |
| **Evaluator-optimizer** | 한 LLM 생성 ↔ 다른 LLM 평가·피드백 루프 | **명확한 평가 기준**이 있고 반복 개선이 실제로 이득일 때 (번역 뉘앙스, 리서치) |
| **Autonomous agent** | 환경 피드백 루프에서 LLM이 툴 사용, 필요 시 인간에 복귀 | 위 모든 게 안 맞는 개방형·비예측 문제 |

**Orchestrator-workers vs Parallelization 구분:** 하위작업이 **입력에 따라 달라지면** orchestrator(LLM이 결정), **미리 알면** parallelization(코드가 결정). 이 차이가 supervisor 패턴의 핵심이다.

각 패턴의 최소 구현·안티패턴: `references/patterns.md` (목차 포함).

---

## Phase 3 — 프레임워크 선택

**먼저: 프레임워크가 필요한가?** 단순 chaining·routing은 직접 API 호출로 충분하다. 프레임워크는 추상화 계층을 더해 프롬프트·응답을 가려 디버깅을 어렵게 한다. 쓰기로 했다면 **내부 코드를 이해하고** 써라.

프레임워크가 값을 하는 지점: 상태 관리, 체크포인팅/durable execution, human-in-the-loop 재개, 멀티에이전트 메시지 라우팅, 관측성 통합.

| 프레임워크 | 언어 | 멘탈 모델 | 언제 선택 |
|---|---|---|:---|
| **LangGraph** | Python / JS | **명시적 상태 그래프** (노드·엣지·reducer). 저수준·명령형 | 제어 흐름을 정밀하게 잡아야 할 때, 순환/조건 분기/체크포인팅/durable HITL이 핵심일 때. 가장 유연, 가장 verbose |
| **CrewAI** | Python | **역할 기반 크루** (role·goal·backstory 에이전트가 협업) + **Flow**(이벤트 기반 결정적 오케스트레이션) | 빠르게 역할 분담형 팀을 세울 때. `Crew`(자율 협업) + `Flow`(`@start`/`@listen`/`@router`로 결정적 제어)를 조합 |
| **Mastra** | TypeScript | **워크플로우 그래프**(`.then`/`.branch`/`.parallel`/`.dountil`) + Agent + Agent Network | TS/Node 스택, 웹앱에 임베드, 타입 안전 스키마(zod) 워크플로우가 필요할 때 |

**빠른 선택:**
- Python + 그래프/상태를 손수 통제 → **LangGraph**
- Python + "연구원·작가·편집자" 식 역할 팀을 빠르게 → **CrewAI**
- TypeScript/풀스택 → **Mastra**

프레임워크별 실제 코드·API: `references/langgraph.md`, `references/crewai.md`, `references/mastra.md`.

---

## Phase 4 — 프로덕션 필수 요소 (프레임워크 무관)

패턴을 골랐으면 아래를 **설계 시점에** 반드시 넣어라. 나중에 붙이면 재작성이다.

1. **상태/메모리.** 단기(실행 내 컨텍스트)와 장기(세션 간)를 구분하라. LangGraph=`State`+checkpointer, CrewAI=`Flow` state(Pydantic)+memory, Mastra=`Memory`+working memory. 상태 스키마를 먼저 정의하고 노드가 무엇을 읽고 쓰는지 명시하라.
2. **체크포인팅 / durable execution.** 장시간·다단계 실행은 각 스텝 후 상태를 저장해 중단→재개가 가능해야 한다. LangGraph `checkpointer`(+`thread_id`), CrewAI `@persist()`, Mastra 스토리지. 프로덕션 HITL의 전제조건.
3. **Human-in-the-loop.** 되돌리기 어려운 액션 앞에서 실행을 **일시정지**하고 인간 승인 후 재개. LangGraph `interrupt()`+`Command(resume=...)`, CrewAI Flow의 router 게이트, Mastra `suspend()`/`resumeStream()`. → `references/patterns.md`의 HITL 섹션.
4. **에러·재시도.** 노드/스텝 단위 retry policy와 폴백 경로를 설계하라. LangGraph `add_node(..., retry_policy=RetryPolicy())`. Agent 루프에는 반드시 **최대 반복 상한**을 둬라(무한 루프·비용 폭주 방지).
5. **병렬 fan-out.** 독립 하위작업은 병렬화하되 **결과 병합(reducer/aggregation)**을 명시하라. LangGraph `Send`+reducer(`Annotated[list, operator.add]`), Mastra `.parallel([...])`. 팬아웃 후 배리어에서 합쳐진다.
6. **관측·디버깅.** 처음부터 트레이싱을 붙여라. 프롬프트·툴콜·상태 전이를 로깅하지 않으면 멀티에이전트는 블랙박스가 된다.
   → 트레이싱/LLMOps: **`llmops-evaluation-tracing`** 스킬 참조.
   → 에이전트 품질 평가 하네스: **`agent-evaluation-harness`** 스킬 참조.

---

## 리뷰 체크리스트 (기존 오케스트레이션 코드를 볼 때)

- [ ] 이 문제가 정말 agent가 필요한가, 아니면 workflow로 충분한가? (과잉설계 1순위)
- [ ] 패턴 사다리에서 **더 단순한** 패턴으로 내려갈 수 있는가?
- [ ] Agent 루프에 stop condition(최대 반복)·비용 상한이 있는가?
- [ ] 되돌리기 어려운 액션에 HITL 게이트가 있는가?
- [ ] 상태 스키마가 명시적이고, 각 노드의 read/write가 분명한가?
- [ ] 병렬 fan-out의 결과 병합 규칙이 정의됐는가?
- [ ] 장시간 실행에 체크포인팅이 있는가? (중단→재개)
- [ ] 트레이싱·평가 훅이 붙어 있는가?
- [ ] 툴 문서(설명·예시·엣지케이스)가 사람 UI만큼 공들여졌는가? (Anthropic: ACI 설계)

---

## Reference 파일

- `references/patterns.md` — 6개 패턴 각각의 최소 구현·안티패턴·HITL·라우터 게이트 (목차 포함)
- `references/langgraph.md` — StateGraph, supervisor, checkpointer, interrupt, Send fan-out, RetryPolicy
- `references/crewai.md` — Agent/Task/Crew, sequential vs hierarchical, Flow(`@start`/`@listen`/`@router`), `@persist()`
- `references/mastra.md` — Agent, createWorkflow 제어 흐름, Agent Network, suspend/resume, Memory

## 그라운딩 소스
- Anthropic, "Building effective agents" (workflow vs agent, 5패턴, 프레임워크 지침, 핵심 원칙)
- context7 MCP 교차확인: LangGraph(`/langchain-ai/langgraph`, `/langchain-ai/langgraph-supervisor-py`), CrewAI(`/websites/crewai_en`), Mastra(`/mastra-ai/mastra`)
