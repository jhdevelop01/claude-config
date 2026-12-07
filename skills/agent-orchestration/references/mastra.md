# Mastra — TypeScript 워크플로우 + 에이전트 오케스트레이션

> 근거: context7 `/mastra-ai/mastra`. TypeScript. 세 축: **Workflow**(타입 안전 그래프 `.then/.branch/.parallel/.dountil`) + **Agent**(툴·메모리) + **Agent Network**(멀티에이전트 라우팅). TS/Node 스택·웹앱 임베드에 강함.

## 목차
1. [Step과 스키마](#1-step과-스키마)
2. [워크플로우 제어 흐름](#2-워크플로우-제어-흐름)
3. [분기 (branch = routing)](#3-분기-branch--routing)
4. [병렬 (parallel = fan-out)](#4-병렬-parallel--fan-out)
5. [루프 (dountil = evaluator-optimizer)](#5-루프-dountil--evaluator-optimizer)
6. [Agent와 Agent Network](#6-agent와-agent-network)
7. [Human-in-the-loop (suspend/resume)](#7-human-in-the-loop-suspendresume)
8. [메모리](#8-메모리)
9. [언제 Mastra를 쓰나](#9-언제-mastra를-쓰나)

---

## 1. Step과 스키마

Step은 워크플로우의 노드. **inputSchema/outputSchema(zod 등)**로 타입·검증을 강제 — Mastra의 핵심 강점.

```typescript
import { createStep } from '@mastra/core/workflows'
import { z } from 'zod'

const step1 = createStep({
  id: 'step-1',
  inputSchema: z.object({ message: z.string() }),
  outputSchema: z.object({ formatted: z.string() }),
  execute: async ({ inputData }) => ({ formatted: inputData.message.toUpperCase() }),
})
```

valibot·arktype 등 Standard Schema도 지원.

## 2. 워크플로우 제어 흐름

`.then()`으로 순차 연결(= prompt chaining). 각 step의 `id`가 다음 step `inputData`의 키가 된다.

```typescript
import { createWorkflow } from '@mastra/core/workflows'

export const wf = createWorkflow({
  inputSchema: z.object({ message: z.string() }),
  outputSchema: z.object({ result: z.string() }),
})
  .then(step1)
  .then(step2)
  .commit()   // .commit() 필수 — 워크플로우 확정
```

## 3. 분기 (branch = routing)

`.branch([[condition, step], ...])` — 조건이 참인 브랜치만 실행. routing 패턴.

```typescript
export const wf = createWorkflow({ /* ... */ })
  .then(initialStep)
  .branch([
    [async ({ inputData }) => inputData.value > 10, highValueStep],
    [async ({ inputData }) => inputData.value <= 10, lowValueStep],
  ])
  .then(finalStep)   // finalStep.inputSchema는 두 브랜치 출력을 optional로 수용
  .commit()
```

실행된 브랜치의 step id만 `inputData`에 키로 존재 → finalStep에서 `inputData['high-value-step']?.result || inputData['low-value-step']?.result`.

## 4. 병렬 (parallel = fan-out)

`.parallel([a, b])` — 동시 실행 후 **배리어**(모두 완료해야 다음으로). 결과는 step id로 접근, `.map()`으로 병합.

```typescript
export const wf = createWorkflow({ /* ... */ })
  .parallel([step1, step2])
  .map(async ({ inputData }) => ({
    combined: `${inputData['step-1'].value} - ${inputData['step-2'].value}`,   // fan-out 병합
  }))
  .then(nextStep)
  .commit()
```

## 5. 루프 (dountil = evaluator-optimizer)

`.dountil(step, condition)` — 조건이 참이 될 때까지 반복. 반복 상한을 조건에 명시하라.

```typescript
export const wf = createWorkflow({ /* ... */ })
  .then(initStep)
  .dountil(refineStep, async ({ inputData: { number } }) => number > 10)
  .commit()
```

`.dowhile()`(참인 동안 반복), `.foreach()`(컬렉션 순회)도 있다.

## 6. Agent와 Agent Network

단일 Agent는 instructions·model·tools·memory로 정의. **Agent Network**는 라우팅 에이전트가 여러 전문 에이전트/워크플로우에 위임(= supervisor/orchestrator-workers).

```typescript
// 라우팅 에이전트가 작업을 분해해 하위 에이전트/워크플로우로 위임
const stream = await routingAgent.network('Delete the old records', {
  memory: { thread: 'user-123', resource: 'my-app' },
})
for await (const chunk of stream) {
  if (chunk.type === 'workflow-execution-suspended') console.log(chunk.payload.suspendPayload)
}
```

Agent를 워크플로우 step으로도 넣을 수 있어 결정적 그래프 안에 자율 에이전트를 섞는다.

## 7. Human-in-the-loop (suspend/resume)

step/툴에서 `suspend(payload)`로 정지, `resumeStream`/`resume`으로 재개. durable — 서버 재시작 후에도 `listSuspendedRuns`로 복구.

```typescript
// 재개: 사용자 승인 데이터를 넣어 이어감
const response = await agent.resumeStream(
  { approved: true, selectedOption: 'plan-b' },
  { runId: 'run-123', toolCallId: 'tool-call-456' },  // toolCallId 선택
)
await response.processDataStream({ onChunk: (c) => console.log(c) })

// 네트워크 재개
const resumed = await routingAgent.resumeNetwork({ confirmed: true }, { runId: stream.runId, memory: {...} })

// 재시작 후 복구
const { runs } = await agent.listSuspendedRuns({ threadId: 'thread-123', resourceId: 'user-456' })
```

`requireApproval`로 툴콜 승인 게이트(`agent.approveToolCall({ runId, toolCallId })`), `suspend()`로 임의 데이터 요청 게이트 — 둘을 구분해 처리.

## 8. 메모리

`memory: { thread, resource }`로 스레드(대화)·리소스(사용자/앱) 단위 컨텍스트. working memory로 세션 간 지속. 상태·체크포인팅은 스토리지 어댑터가 담당.

## 9. 언제 Mastra를 쓰나

- 스택이 **TypeScript/Node**이거나 웹앱에 오케스트레이션을 임베드할 때.
- **타입 안전 스키마(zod) 워크플로우**로 step 간 계약을 강제하고 싶을 때.
- 결정적 워크플로우 그래프 + 자율 에이전트를 한 프레임워크에서 섞고 싶을 때.
- 트레이드오프: 생태계는 Python 대비 신생. Python 데이터/ML 도구 연동이 핵심이면 LangGraph/CrewAI.
