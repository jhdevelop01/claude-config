# Memory Types & Policies — 종류·저장위치·정책 코드

> 근거: MemGPT/Letta 계층(core/archival/recall), Mem0 write policy, LangGraph checkpointer(단기)/store(장기), RemoveMessage 압축. 프레임워크 API는 `frameworks.md`, 벡터 저장·검색은 `vector-memory.md`.

## 목차
1. [수명 축 — short-term vs long-term](#1-수명-축--short-term-vs-long-term)
2. [내용 축 — episodic / semantic / procedural](#2-내용-축--episodic--semantic--procedural)
3. [Short-term 압축: trim / summary / offload](#3-short-term-압축-trim--summary--offload)
4. [Write policy — 무엇을 언제 저장](#4-write-policy--무엇을-언제-저장)
5. [Retrieve policy — 무엇을 언제 회수](#5-retrieve-policy--무엇을-언제-회수)
6. [Consolidate — 병합·모순 해소](#6-consolidate--병합모순-해소)
7. [Forget — TTL·decay·축출](#7-forget--ttldecay축출)
8. [승격 — procedural로 올리기](#8-승격--procedural로-올리기)

---

## 1. 수명 축 — short-term vs long-term

| | Short-term (working) | Long-term |
|---|---|---|
| 범위 | 한 실행/스레드 (thread_id) | 세션·스레드 초월 (user_id/agent_id) |
| 저장 | 컨텍스트 윈도우 + checkpointer | 외부 DB/벡터 store |
| 소멸 | 실행 종료·요약 시 | 명시적 삭제/TTL까지 지속 |
| LangGraph | `checkpointer=`(+thread_id) | `store=`(+namespace) |

**둘을 물리적으로 분리하라.** 단기는 "지금 이 대화"의 완결성(재개·감사), 장기는 "이 사용자에 대해 아는 것"의 개인화. 한 저장소에 섞으면 (a) 일회성 잡담이 영구 오염되거나 (b) 오래된 선호가 회수 안 됨.

## 2. 내용 축 — episodic / semantic / procedural

인지과학 유추. 무엇을 기억하느냐로 나뉜다.

| 유형 | 정의 | 예 | 저장 형태 | 회수 방식 |
|---|---|---|---|---|
| **Episodic** | 특정 사건·경험(일화) | "3/12 배포가 OOM으로 실패" / 성공한 대화 예시 | 요약된 이벤트 + 타임스탬프, 벡터 | 유사 상황에 semantic search, few-shot 예시로 |
| **Semantic** | 시간 무관 일반 사실·선호 | "사용자는 채식", "회사 표준은 Postgres" | KV 또는 벡터 (사실 단위) | 스코프 필터 + 유사도 |
| **Procedural** | 방법·규칙·워크플로우 | "배포는 항상 카나리 먼저", 스타일 규칙 | **시스템 프롬프트/규칙셋** (대개 in-context) | 항상 로드 or 조건부 승격 |

**실무 매핑:**
- Semantic = Mem0가 `add` 시 추출하는 "facts", Letta의 `human`/`persona` **core memory block**.
- Episodic = 대화 요약을 벡터에 저장(Letta archival, Mem0 run 메모리), few-shot 예시 뱅크.
- Procedural = 반복 관찰에서 학습해 프롬프트로 **승격**(§8). 매 회수보다 상시 로드가 흔함.

## 3. Short-term 압축: trim / summary / offload

컨텍스트 한도·비용을 다루는 3전략. 정보손실↑ 절약↑ 순.

**(a) Trim/windowing — 최근 N만:**
```python
from langchain_core.messages import trim_messages
trimmed = trim_messages(state["messages"], max_tokens=4000,
    strategy="last", token_counter=llm, include_system=True)
```
시스템 메시지는 보존, 오래된 것부터 드롭. 단순하지만 초반 결정 소실.

**(b) Rolling summary — 오래된 턴을 요약으로 접기:** SKILL.md 골격 참조. 핵심은 `RemoveMessage`로 원문 tombstone 후 요약 1건 삽입. `add_messages` reducer가 tombstone을 처리해 실제 히스토리에서 제거:
```python
from langchain_core.messages import RemoveMessage
from langgraph.graph.message import REMOVE_ALL_MESSAGES   # ← langgraph에 정의(langchain_core 아님)
# 전체 비우고 재작성:
return {"messages": [RemoveMessage(id=REMOVE_ALL_MESSAGES),
                     SystemMessage(summary), *recent]}
```
요약 프롬프트는 **결정·미해결 작업·핵심 사실·엔티티**를 명시적으로 보존하도록 지시. "간단 요약"은 액션아이템을 흘린다. 이전 요약을 다시 입력에 넣어 **누적 갱신**(running summary)하라.

**(c) Offload to 장기 (MemGPT식):** 오래된 턴을 벡터 메모리(recall/archival)로 밀어내고, 에이전트가 `conversation_search` / `archival_memory_search` 툴로 필요 시 되불러온다. LLM이 자기 컨텍스트를 "페이지 아웃"하는 가상메모리 은유. 구현 복잡 → 자율 에이전트에서만. Letta가 이걸 기본 제공(`frameworks.md`).

**선택 규칙:** 짧은 태스크봇 → trim. 긴 대화형 어시스턴트 → rolling summary(기본). 무한 수명 자율 에이전트 → offload.

## 4. Write policy — 무엇을 언제 저장

매 턴 원문 전부 저장은 **안티패턴** — 검색 노이즈·비용·프라이버시. 3옵션:

| 정책 | 방법 | 트레이드오프 |
|---|---|---|
| Raw append | 매 턴 원문 저장 | 단순. 노이즈로 회수 품질↓ |
| **LLM 추출** | 턴마다 "기억할 사실" LLM이 추출해 저장 (Mem0 기본) | 정확·압축. LLM 호출 비용 |
| Batch 요약 | 세션 종료/주기적으로 요약 저장 | 저비용. 실시간 개인화 지연 |

**LLM 추출 프롬프트 골격:**
```python
EXTRACT = """From the exchange below, extract only durable facts worth remembering
long-term (preferences, decisions, stable attributes). Skip small talk and
ephemeral context. Return a JSON list of atomic statements, or [] if nothing.
User: {user}\nAssistant: {assistant}"""
facts = json.loads(llm.invoke(EXTRACT.format(...)).content)
for f in facts:
    memory_store.add(f, user_id=uid)   # 각 사실을 원자 단위로
```
**원자 단위로 저장하라** — "채식이고 서울 거주"를 한 덩어리로 넣으면 부분 회수·부분 갱신이 안 된다. 저장 전 PII 필터/마스킹을 write 경로에 둬라(회수 시점엔 늦다).

## 5. Retrieve policy — 무엇을 언제 회수

매 턴 맹목적 top-k는 무관 메모리로 컨텍스트를 오염시킨다.

```python
def recall(query, uid, k=5):
    hits = memory_store.search(query, user_id=uid, top_k=k*3)  # 넓게
    # 최근성 가중 재정렬 (semantic만으로는 오래된 선호가 이김)
    scored = [(h.score * 0.7 + recency(h.ts) * 0.3, h) for h in hits]
    top = [h for _, h in sorted(scored, reverse=True)[:k]]
    return top
```
- **스코프 필터 필수**: `user_id`(+`agent_id`/`run_id`)로 남의 메모리 차단. §vector-memory.
- **주입 분리**: 회수 메모리는 대화 원문이 아니라 별도 섹션에. 출처/타임스탬프 표기:
  ```
  <retrieved_memory>
  - [2025-06-01] 사용자는 보그체를 싫어함
  - [2025-03-12] 배포는 카나리 우선 규칙
  </retrieved_memory>
  ```
  이렇게 해야 모델이 "기억"과 "지금 대화"를 혼동하지 않고, 평가 시 근거 추적이 된다.

## 6. Consolidate — 병합·모순 해소

장기 메모리는 자라며 중복·모순이 쌓인다. add 시점에 해소:

- **Dedup**: 새 항목 embed → 기존과 코사인 > 0.95면 스킵/병합.
- **모순 해소**: "채식" vs "고기 좋아함" 충돌 → LLM에게 `{ADD, UPDATE, DELETE, NOOP}` 판정 위임(Mem0가 내장). 최신 우선 or 신뢰도 태깅.
- **압축**: 관련 일화 여러 건을 주기적으로 1개 semantic 사실로 요약(episodic→semantic 승화).

```python
def add_with_consolidation(new, uid):
    similar = memory_store.search(new, user_id=uid, top_k=3)
    decision = llm.invoke(CONSOLIDATE_PROMPT.format(new=new, existing=similar))
    # decision: ADD / UPDATE(id) / DELETE(id) / NOOP  → 그에 맞게 store 조작
```

## 7. Forget — TTL·decay·축출

무한 성장 = 검색 품질↓, 비용↑, 프라이버시 리스크. 4가지:

- **Run 스코프 자동 만료**: 세션/태스크 메모리는 `run_id`로 묶고 종료 시 폐기(Mem0의 run_id는 단기 컨텍스트, 자동 만료).
- **TTL**: 장기 항목에 만료 시각. LangGraph `BaseStore`는 `supports_ttl`/`ttl_config` 지원(구현별).
- **Recency decay / LRU**: 마지막 접근 시각 기반 점수 하락, 임계 이하 축출. 또는 용량 상한 시 LRU.
- **명시적 삭제(프라이버시)**: GDPR "잊혀질 권리" = `user_id` 스코프 일괄 삭제 경로를 **처음부터** 설계. 사후 추가는 데이터가 흩어져 어렵다.

## 8. 승격 — procedural로 올리기

반복 관찰에서 학습한 규칙은 매번 회수하기보다 **시스템 프롬프트로 승격**하는 게 안정적이다. 예: "지난 5회 모두 카나리 배포 선호" → 프롬프트 규칙 "Always canary-deploy first". Letta의 sleep-time agent가 유휴 시 이런 학습된 컨텍스트를 memory block에 써넣는 방식(`frameworks.md`). 승격 후보는 (a) 빈도 높고 (b) 안정적이고 (c) 액션에 직접 영향인 것으로 한정 — 아니면 프롬프트가 규칙으로 비대해진다.
