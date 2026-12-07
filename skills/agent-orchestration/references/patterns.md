# Orchestration Patterns — 결정·구현·안티패턴

> 근거: Anthropic "Building effective agents". 패턴 사다리 위(단순)에서 아래(유연·고비용)로 내려가며 필요한 최소 지점에서 멈춰라.

## 목차
1. [Workflow vs Agent 결정 트리](#1-workflow-vs-agent-결정-트리)
2. [Prompt chaining](#2-prompt-chaining)
3. [Routing](#3-routing)
4. [Parallelization (sectioning / voting)](#4-parallelization)
5. [Orchestrator-workers (supervisor)](#5-orchestrator-workers--supervisor)
6. [Evaluator-optimizer](#6-evaluator-optimizer)
7. [Autonomous agent](#7-autonomous-agent)
8. [Human-in-the-loop 게이트](#8-human-in-the-loop-게이트)
9. [병렬 fan-out 병합](#9-병렬-fan-out-병합)
10. [패턴별 안티패턴 요약](#10-안티패턴-요약)

---

## 1. Workflow vs Agent 결정 트리

```
작업을 고정된 단계로 미리 그릴 수 있나?
├─ 예 → 단계가 1개인가?
│        ├─ 예 → 단일 LLM 호출 (오케스트레이션 불필요)
│        └─ 아니오 → 입력에 따라 분기가 필요한가?
│                    ├─ 아니오, 순차 → Prompt chaining
│                    ├─ 예, 카테고리 분류 → Routing
│                    └─ 독립 하위작업 동시 → Parallelization
└─ 아니오 (단계·순서 예측 불가)
         → 하위작업을 LLM이 런타임에 분해해야 하나?
           ├─ 예, 그래도 종합은 중앙 → Orchestrator-workers
           ├─ 명확한 평가기준 + 반복개선 → Evaluator-optimizer
           └─ 완전 개방형, 환경 피드백 루프 → Autonomous agent (+ HITL, 반복상한)
```

**핵심 규칙:** 위로 올라갈수록 저비용·재현 가능·디버깅 용이. 아래로 갈수록 유연하지만 비결정적. **가장 위에서 시작**하고, 결과가 측정 가능하게 좋아질 때만 내려가라.

---

## 2. Prompt chaining

**메커니즘:** 각 LLM 호출이 이전 출력을 입력으로 받고, 사이에 **프로그램적 게이트(검증)**를 둔다. 게이트 실패 시 중단·재시도.

**언제:** 작업이 깔끔한 순차 단계로 분해될 때. 각 호출을 단순화해 정확도를 올리는 대신 지연을 감수.

**예:** 마케팅 카피 생성 → 게이트(길이·금칙어 검사) → 다른 언어로 번역 → 게이트(형식 검증).

```python
draft = llm(f"Write copy for: {brief}")
if not passes_length_check(draft):          # 프로그램적 게이트
    draft = llm(f"Shorten to <100 words: {draft}")
translated = llm(f"Translate to Korean, keep tone: {draft}")
```

**안티패턴:** 분기·순환이 필요한데 chaining으로 우겨넣기 → routing/graph로 올려라.

---

## 3. Routing

**메커니즘:** 분류기(LLM 또는 룰)가 입력을 카테고리로 나눠 **전문화된 다운스트림**으로 보낸다. 관심사 분리로 각 경로 프롬프트를 최적화.

**언제:** 입력 카테고리가 뚜렷하고 분류가 신뢰성 있을 때. **비용 최적화**에도 유용 — 쉬운 질의는 소형 모델(Haiku), 어려운 것만 대형 모델(Sonnet).

```python
category = llm(f"Classify into [refund, tech_support, general]: {query}")
handler = {"refund": handle_refund, "tech_support": handle_tech, "general": handle_general}[category]
answer = handler(query)   # 각 핸들러가 전용 프롬프트/모델/툴
```

**안티패턴:** 분류가 부정확하면 전부 오라우팅. 분류 신뢰도를 먼저 검증(평가셋)하고, 애매하면 안전한 기본 경로로.

---

## 4. Parallelization

두 변형:

- **Sectioning:** 독립 하위작업을 병렬로 쪼갠다. 예: 한 인스턴스는 유해성 필터, 다른 인스턴스는 본 응답 생성 → 동시 실행 후 합침.
- **Voting:** **같은** 작업을 N회 돌려 표결/합의. 예: 코드 취약점을 여러 리뷰어가 각자 검사 → 하나라도 걸리면 플래그.

**언제:** 하위작업이 서로 독립이거나, 다관점/다표결로 신뢰도를 올려야 할 때.

```python
import asyncio
async def review(code):
    checks = await asyncio.gather(
        llm_async(f"Check SQL injection: {code}"),
        llm_async(f"Check auth bypass: {code}"),
        llm_async(f"Check secrets leak: {code}"),
    )
    return any(is_vulnerable(c) for c in checks)   # voting 합의
```

**안티패턴:** 하위작업 간 의존이 있는데 병렬화 → 경쟁 조건. 의존 있으면 chaining. 병합 규칙 미정의 → [9절](#9-병렬-fan-out-병합).

---

## 5. Orchestrator-workers (= supervisor)

**메커니즘:** 중앙 orchestrator LLM이 작업을 **런타임에 동적으로** 분해하고 워커에 위임한 뒤 결과를 종합. Parallelization과의 차이: 하위작업이 **입력에 따라 달라져** 미리 코딩 불가.

**언제:** 다중 파일 코드 수정, 여러 출처 정보 수집처럼 분해가 입력마다 다를 때.

의사코드:
```
plan = orchestrator_llm("Break this feature request into file-level tasks", request)
results = [worker_llm(task) for task in plan.tasks]   # 각 워커는 전문 에이전트
final = orchestrator_llm("Synthesize into a coherent PR", results)
```

프레임워크 매핑: LangGraph `create_supervisor`(handoff 툴) 또는 `Command`+`Send`, CrewAI `Process.hierarchical`(manager_agent), Mastra Agent Network. 상세는 각 references 파일.

**안티패턴:** 하위작업이 사실 고정인데 orchestrator를 쓰면 불필요한 LLM 호출·비결정성. 그 경우 parallelization/chaining.

---

## 6. Evaluator-optimizer

**메커니즘:** 생성 LLM ↔ 평가 LLM 루프. 평가자가 구체적 피드백을 주고 생성자가 개선, 기준 충족까지 반복.

**언제:** **명확한 평가 기준**이 존재하고 반복이 실제로 품질을 올릴 때 (문학 번역 뉘앙스, 다회차 리서치). 인간이 피드백을 언어화할 수 있으면 좋은 신호.

```python
draft = llm(f"Translate preserving literary tone: {text}")
for _ in range(3):                                  # 반복 상한 필수
    verdict = llm(f"Rate 1-10 + specific fixes: {draft}")
    if verdict.score >= 9: break
    draft = llm(f"Revise using this feedback: {verdict.feedback}\n{draft}")
```

**안티패턴:** 평가 기준이 모호하면 루프가 발산·진동. 상한 없으면 비용 폭주. 기준을 먼저 확정하라.

---

## 7. Autonomous agent

**메커니즘:** LLM이 환경 피드백(툴 실행 결과)을 받아 다음 행동을 스스로 결정하는 루프. 필요 시 인간에게 정보·승인 요청.

**언제:** 위 워크플로우 어느 것도 안 맞는 개방형·비예측 문제 (GitHub 이슈 해결, computer-use).

**필수 안전장치:**
- **Stop condition**: 최대 반복 수 / 예산 상한 / 완료 판정.
- **HITL 체크포인트**: 되돌리기 어려운 액션 앞([8절](#8-human-in-the-loop-게이트)).
- **관측성**: 매 반복의 계획·툴콜·결과 로깅 (없으면 디버깅 불가).
- **툴 문서(ACI)**: 사람 UI만큼 공들여라 — 설명·예시·엣지케이스·경계.

**안티패턴:** stop condition 없는 루프 = 무한 비용. 검증 없이 자율 쓰기 허용 = 데이터 손상.

---

## 8. Human-in-the-loop 게이트

되돌리기 어려운 액션(파일 쓰기, 결제, 외부 전송) 앞에서 **실행을 일시정지 → 상태 저장 → 인간 승인 → 재개**. 체크포인팅이 전제.

| 프레임워크 | 정지 | 재개 |
|---|---|---|
| LangGraph | 노드 안에서 `interrupt(payload)` | `graph.invoke(Command(resume=value), config)` (같은 `thread_id`) |
| CrewAI Flow | `@router`가 `"needs_approval"` 반환 → 승인 리스너에서 대기 | 승인 입력으로 state 갱신 후 이어짐 (`@persist()`로 재개) |
| Mastra | 스텝/툴에서 `suspend(payload)` | `agent.resumeStream(data, {runId})` / `run.resume({...})` |

**패턴:** 승인 요청 시 **컨텍스트를 함께 제시**(무엇을·왜)하고, 거부 경로도 설계하라.

---

## 9. 병렬 fan-out 병합

팬아웃한 뒤 결과를 어떻게 합치는지가 정확성을 좌우한다.

- **LangGraph:** reducer로 병합. `Annotated[list, operator.add]`면 각 워커가 리스트에 append, 배리어에서 자동 합쳐짐. 동적 팬아웃은 `Send("worker", payload)`.
- **Mastra:** `.parallel([a, b])` 후 `inputData["a"]`, `inputData["b"]`로 접근, `.map()`으로 재구성 → `.then(next)`.
- **직접 구현:** `asyncio.gather` 후 명시적 aggregation 함수.

**규칙:** 병합은 **결정적 코드**로 하라(LLM에 맡기면 비용·비결정성). 표결/합의/우선순위 규칙을 명문화.

---

## 10. 안티패턴 요약

| 안티패턴 | 증상 | 교정 |
|---|---|---|
| Workflow면 될 걸 agent로 | 비용·지연 폭증, 비결정 | 패턴 사다리 위로 |
| Agent에 stop condition 없음 | 무한 루프, 예산 폭주 | 반복 상한·예산 게이트 |
| 되돌리기 액션에 HITL 없음 | 데이터 손상 | interrupt/suspend 게이트 |
| 병렬인데 의존성 존재 | 경쟁 조건 | chaining으로 |
| 병합 규칙 미정의 | 결과 유실·중복 | reducer/aggregation 명시 |
| 트레이싱 없음 | 블랙박스, 디버깅 불가 | 처음부터 트레이싱 (`llmops-evaluation-tracing`) |
| 툴 문서 부실 | 에이전트가 툴 오용 | ACI를 사람 UI만큼 설계 |
