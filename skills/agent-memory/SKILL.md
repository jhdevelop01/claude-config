---
name: agent-memory
description: Use when designing, building, or reviewing how an LLM agent remembers across turns and sessions — short-term context-window management (rolling summary/compaction), long-term persistent memory (episodic/semantic/procedural), and vector memory (embedding-based store & recall of interaction history). Triggers on "agent memory", "에이전트 메모리", "long-term memory", "장기 기억", "short-term memory", "conversation memory", "대화 기억", "vector memory", "memory store", "persistent memory", "remember across sessions", "rolling summary", "context compaction", "forgetting / TTL", "episodic/semantic memory", "LangGraph store/checkpointer", "Mem0", "Letta", "MemGPT". Reach for this before hand-rolling a "just stuff everything in the prompt" memory. Memory = interaction history (what happened / user prefs); for document knowledge retrieval use rag-engineering. For wiring agents together / state graphs use agent-orchestration; for scoring memory quality use agent-evaluation-harness.
---

# Agent Memory

너는 지금 에이전트가 **턴과 세션을 넘어 무엇을·어떻게 기억할지** 설계·구현·리뷰하는 중이다. 가장 흔한 실패는 두 가지다: (1) **전부 프롬프트에 쌓기** — 컨텍스트 윈도우가 터지고 비용·지연이 폭발하며 "lost in the middle"로 정확도가 떨어진다. (2) **메모리와 RAG를 뒤섞기** — 문서 지식 검색기를 "메모리"라 부르며 상호작용 이력 관리를 방치한다. 이 스킬의 첫 임무는 코드가 아니라 **경계 긋기와 정책 결정**이다.

## 핵심 경계 — Memory vs RAG (먼저 확정하라)

둘 다 "임베딩으로 저장·검색"을 쓸 수 있어 혼동되지만 **다루는 데이터와 수명이 다르다.**

| | **Agent Memory** | **RAG** (→ `rag-engineering`) |
|---|---|---|
| 대상 | **상호작용 이력** — 사용자 선호, 과거 대화, 에이전트가 배운 사실·절차 | **외부 문서 지식** — 매뉴얼, 위키, 코드베이스 |
| 출처 | 에이전트가 **런타임에 생성** (대화에서 추출/요약) | 사전 수집된 **정적 코퍼스**를 배치 인덱싱 |
| 수명 | 계속 **갱신·병합·망각** (mutable, 개인화) | 대체로 불변, 문서 버전 관리 |
| 예 | "사용자는 보그체를 싫어함", "지난주 배포 실패 원인" | "환불 정책 3.2절", "API 레퍼런스" |
| 쓰기 주체 | 에이전트 자신 (write policy 필요) | ETL 파이프라인 |

**판별 질문:** 이 데이터가 *이 사용자/에이전트와의 상호작용에서 생겨났는가?* → 메모리. *누가 대화하든 동일한 참조 지식인가?* → RAG. 실무에선 둘을 함께 쓰되(메모리로 개인화 + RAG로 사실 근거) **저장소·정책을 분리**하라. 벡터 메모리의 상세와 이 경계의 함정: `references/vector-memory.md`.

---

## 메모리 종류 맵 (무엇을 기억하나)

두 축으로 잡는다. **수명**(단기 vs 장기)과 **내용 유형**(무엇을).

| 종류 | 무엇 | 어디에 산다 | 대표 구현 |
|---|---|---|---|
| **Short-term (working)** | 현재 실행/스레드의 대화·중간상태 | 컨텍스트 윈도우 + 체크포인트 | LangGraph `checkpointer`(thread), 메시지 버퍼 |
| **Long-term** | 세션을 넘어 지속 | 외부 저장소(DB/벡터) | LangGraph `store`, Mem0, Letta archival |
| ├ **Episodic** | 특정 사건·대화 일화 ("3월 배포 때 …") | 벡터/문서 | 대화 요약 저장, few-shot 예시 |
| ├ **Semantic** | 일반 사실·선호 ("사용자는 채식") | KV/벡터 | Mem0 추출 사실, Letta core memory |
| └ **Procedural** | 방법·규칙 ("배포는 항상 카나리 먼저") | 시스템 프롬프트/규칙셋 | 프롬프트에 승격, 학습된 지침 |

**단기≠장기를 코드에서 물리적으로 분리하라.** 단기는 "이 실행 안"에서만 유효(체크포인트로 재개), 장기는 스레드/세션을 가로질러 공유(user_id/agent_id 스코프). 섞으면 오래된 선호가 안 불러와지거나, 반대로 일회성 잡담이 영구 오염된다. 유형별 정의·저장 위치·승격 규칙: `references/memory-types.md`.

---

## 4대 정책 — 설계 시점에 못박아라 (나중에 붙이면 재작성)

메모리 시스템의 난이도는 저장소가 아니라 **정책**에 있다. 코드 짜기 전 아래 4개에 답하라.

1. **Write (무엇을 언제 저장):** 매 턴 전부 저장하면 노이즈로 검색이 망가진다. 옵션 — (a) **매 턴 원문**(단순, 노이즈↑), (b) **LLM 추출**(중요 사실만 뽑아 저장; Mem0 기본), (c) **주기적/종료 시 요약**. 되돌리기 어려운 개인정보는 저장 전 필터.
2. **Retrieve (무엇을 언제 회수):** 매 턴 top-k 벡터 검색 + 최신성 가중 + 스코프 필터(user/agent/run). 회수한 메모리는 **전용 섹션**으로 프롬프트에 주입하고 출처를 달아라(대화 원문과 구분).
3. **Update / consolidate (병합·모순 해소):** 새 사실이 기존과 충돌하면? Mem0는 add 시 LLM이 `ADD/UPDATE/DELETE/NOOP`을 결정. 중복은 dedup(해시/코사인), 모순은 최신 우선 또는 신뢰도 태깅.
4. **Forget (망각/TTL):** 무한 성장은 검색 품질·비용·프라이버시 리스크. **run_id 스코프 세션 메모리는 자동 만료**(Mem0), 장기 메모리는 TTL·최근성 decay·LRU 축출. GDPR 삭제 요청 = user_id 스코프 일괄 삭제 경로 필수.

정책별 구현 코드(추출 프롬프트, 회수 랭킹, consolidation, TTL): `references/memory-types.md`, `references/vector-memory.md`.

---

## Short-term: 컨텍스트 윈도우 관리

대화가 길어지면 컨텍스트 한도를 넘거나 비용이 선형 증가한다. 3가지 전략 — 위에서 아래로 정보 손실↑ 절약↑:

| 전략 | 메커니즘 | 트레이드오프 |
|---|---|---|
| **Trim / windowing** | 최근 N턴만 유지, 오래된 것 드롭 | 단순·손실적. 초반 맥락 소실 |
| **Rolling summary (compaction)** | 오래된 턴을 LLM 요약으로 접고 최근 원문 유지 | 사실 소실 위험, 요약 비용. **가장 실용적** |
| **오프로드 to 장기** | 오래된 턴을 벡터 메모리로 밀어내고 필요 시 회수 | 구현 복잡, MemGPT 방식 |

**Rolling summary 골격 (LangGraph pre-model hook — 매 LLM 호출 전 실행):**

```python
from langchain_core.messages import RemoveMessage, HumanMessage, SystemMessage

def summarize_if_long(state):
    msgs = state["messages"]
    if len(msgs) <= KEEP_RECENT:            # 짧으면 손대지 않음
        return {}
    old, recent = msgs[:-KEEP_RECENT], msgs[-KEEP_RECENT:]
    summary = llm.invoke([SystemMessage("Summarize the conversation so far, "
        "preserving decisions, facts, and open tasks."), *old]).content
    # 오래된 원문을 요약 1건으로 교체 (RemoveMessage로 tombstone)
    return {"messages": [RemoveMessage(id=m.id) for m in old]
                        + [SystemMessage(f"[Summary so far]\n{summary}")]}
# graph.compile(checkpointer=..., ) 후 add_node(pre-hook) 또는 create_react_agent(pre_model_hook=...)
```

**왜 pre-model hook인가:** 실제 저장 히스토리는 온전히 두고, **LLM에 넘기기 직전에만** 압축하면 감사·재개는 원문으로 하고 비용만 절감한다. 요약은 반드시 **결정·미해결 작업·핵심 사실**을 보존하도록 프롬프트하라 — 순수 요약은 액션 아이템을 흘린다. 세부(trim vs summarize 선택, MemGPT식 오프로드): `references/memory-types.md`.

---

## Long-term & Vector: 지속·회수

장기 메모리는 외부 저장소에 두고 **임베딩으로 의미 검색**하는 게 표준. 최소 패턴(프레임워크 무관):

```
쓰기: 대화 → [추출/요약] → embed → upsert(namespace=user_id, text, metadata, ts)
회수: 쿼리 → embed → search(namespace=user_id, top_k, filter) → 최근성 가중 재정렬 → 프롬프트 주입
```

핵심은 **namespace 스코핑**(user/agent/run 계층)과 **메타데이터 필터**다. 스코프가 없으면 사용자 A의 메모리가 B에게 샌다. 벡터 메모리 vs RAG 벡터스토어의 차이(mutable, consolidation, 최근성), dedup, decay 랭킹, 프라이버시: `references/vector-memory.md`.

---

## 프레임워크 빠른 선택

직접 구현(벡터스토어 + 위 정책) vs 프레임워크. 상호작용 이력을 진지하게 다루면 전용 프레임워크가 정책을 대신 준다.

| 프레임워크 | 멘탈 모델 | 언제 |
|---|---|:--|
| **LangGraph** | `checkpointer`=단기(thread), `store`=장기(namespace+semantic index). 저수준·명시적 | 이미 LangGraph로 오케스트레이션 중, 상태·메모리를 손수 통제하고 싶을 때 |
| **Mem0** | `add`(LLM이 사실 추출·consolidation) / `search` / `get_all`. user/agent/run 스코프. **write·update 정책 내장** | 프레임워크 독립적으로 "메모리 레이어"만 얹고 싶을 때. 가장 빠른 시작 |
| **Letta (MemGPT)** | **memory blocks**(in-context core memory) + **archival**(벡터) + **recall**(대화이력). LLM이 툴로 자기 메모리 편집. sleep-time agent가 유휴 시 정리 | 에이전트가 **스스로 메모리를 관리**하는 자율 stateful 에이전트를 만들 때 |

**빠른 판단:** 최소 노력 메모리 레이어 → **Mem0**. LangGraph 스택에 통합 → **LangGraph store**. 자기 메모리를 편집하는 자율 에이전트 → **Letta**. 실제 API·코드·비교표: `references/frameworks.md`.

---

## 리뷰 체크리스트 (기존 메모리 코드를 볼 때)

- [ ] 이게 정말 메모리(상호작용 이력)인가, 아니면 RAG(문서 지식)인가? 저장소가 분리됐나?
- [ ] 단기(thread/실행)와 장기(세션 간)가 물리적으로 분리됐나?
- [ ] Write 정책이 명시적인가? 매 턴 원문을 무지성 저장하고 있진 않나(노이즈)?
- [ ] 회수가 스코프 필터(user/agent/run)를 거치나? 남의 메모리가 새지 않나?
- [ ] 중복·모순 메모리의 consolidation 규칙이 있나?
- [ ] 망각/TTL이 있나? 무한 성장 + 프라이버시 삭제 경로?
- [ ] 회수된 메모리가 대화 원문과 **구분되어** 주입되고 출처가 붙나?
- [ ] 컨텍스트 압축(요약)이 결정·액션아이템을 보존하나?
- [ ] 메모리 품질을 평가하나? (→ `agent-evaluation-harness`)

---

## Reference 파일

- `references/memory-types.md` — short/long-term, episodic·semantic·procedural 정의·저장위치·승격, write/retrieve/consolidate/forget 정책 코드, 요약 vs trim vs MemGPT 오프로드 (목차 포함)
- `references/vector-memory.md` — 임베딩 메모리 저장·검색 최소구현, **memory vs RAG 경계 심화**, namespace 스코핑, dedup·consolidation, 최근성 decay 랭킹, 프라이버시/TTL
- `references/frameworks.md` — LangGraph(checkpointer/store/semantic search), Mem0(add/search/get_all·스코프·LLM 추출), Letta(memory blocks/archival/recall/sleep-time) 실제 코드 + 비교표

## Handoff (형제 스킬)
- **오케스트레이션·상태그래프·멀티에이전트 배선** → `agent-orchestration` (메모리는 그 위 Phase 4 "상태/메모리"의 심화)
- **문서 지식 검색·chunking·reranking** → `rag-engineering` (메모리가 아니라 코퍼스 검색)
- **메모리/에이전트 품질 평가·trajectory 채점** → `agent-evaluation-harness`
- **프로덕션 트레이싱·메모리 회수 관측** → `llmops-evaluation-tracing`

## 그라운딩 소스
- context7 MCP 교차확인: LangGraph(`/langchain-ai/langgraph` — checkpointer/BaseStore/InMemoryStore semantic index, RemoveMessage), Mem0(`/websites/mem0_ai` — add/search/get_all, user/agent/run 스코프), Letta/MemGPT(`/llmstxt/letta_llms-full_txt` — memory blocks, archival passages, sleep-time agents)
- MemGPT / Sleep-time compute (Letta) 논문 개념: core/archival/recall 계층, 유휴 시 메모리 정리
