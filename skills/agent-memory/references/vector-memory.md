# Vector Memory — 임베딩 기반 상호작용 이력 저장·검색

> 근거: LangGraph `InMemoryStore` semantic index(`/langchain-ai/langgraph`), Mem0 스코프 검색, 벡터스토어 공통 원리. RAG 벡터스토어와의 경계가 이 파일의 핵심.

## 목차
1. [벡터 메모리 vs RAG 벡터스토어 — 같은 도구, 다른 규율](#1-벡터-메모리-vs-rag-벡터스토어--같은-도구-다른-규율)
2. [최소 구현 — write / recall](#2-최소-구현--write--recall)
3. [Namespace 스코핑 (누수 방지)](#3-namespace-스코핑-누수-방지)
4. [LangGraph store semantic search](#4-langgraph-store-semantic-search)
5. [Dedup & consolidation](#5-dedup--consolidation)
6. [최근성 decay 랭킹](#6-최근성-decay-랭킹)
7. [프라이버시·TTL](#7-프라이버시ttl)

---

## 1. 벡터 메모리 vs RAG 벡터스토어 — 같은 도구, 다른 규율

둘 다 임베딩+ANN 검색을 쓴다. **인프라는 같아도 규율이 다르다.** RAG 습관을 그대로 메모리에 쓰면 틀린다.

| 관점 | Vector Memory | RAG Vector Store (→ `rag-engineering`) |
|---|---|---|
| 아이템 | **원자적 사실/일화** ("사용자는 채식") | 문서 chunk (~500토큰) |
| Mutability | **mutable** — 갱신·병합·삭제 상시 | 대체로 immutable, 재인덱싱은 배치 |
| 쓰기 시점 | 런타임, 대화마다 | ETL, 사전 |
| 스코프 | **user/agent/run으로 필수 분할** | 전역 or 테넌트 필터 |
| 랭킹 | 유사도 **+ 최근성** (오래된 선호는 밀림) | 유사도 + rerank (최근성 무관) |
| 중복 | consolidation으로 능동 제거 | overlap chunk는 정상 |
| chunking | **안 함** — 사실은 이미 원자적 | 핵심 단계 |

**실무 함의:** 메모리엔 (a) reranker보다 **최근성 가중**이 중요, (b) chunking 대신 **원자 추출**(memory-types §4), (c) **consolidation 루프**가 필수, (d) 스코프 필터를 빼먹으면 프라이버시 사고. RAG 스킬의 chunk-size·hybrid·rerank 조언을 메모리에 무비판 복사하지 마라.

**함께 쓰기(권장):** 개인화는 메모리, 사실 근거는 RAG. 프롬프트에서 두 섹션을 분리 주입:
```
<retrieved_memory>   ← 이 사용자에 대해 아는 것 (mutable)
<retrieved_docs>     ← 참조 지식 (RAG, immutable)
```

## 2. 최소 구현 — write / recall

프레임워크 없이 벡터스토어 직접(pgvector/Qdrant/Chroma 아무거나). 원리:

```python
# WRITE: 대화 → 원자 사실 추출 → embed → upsert
def remember(text, user_id, kind="semantic"):
    vec = embed(text)                      # 문서·쿼리 동일 임베딩 모델
    store.upsert(
        id=hash(user_id + text),           # dedup 안정키
        vector=vec,
        payload={"text": text, "user_id": user_id,
                 "kind": kind, "ts": now_iso()},   # ts는 호출측에서 주입
    )

# RECALL: 쿼리 → embed → 스코프 필터 검색 → 최근성 재정렬 → 주입
def recall(query, user_id, k=5):
    hits = store.search(embed(query), top_k=k*3,
                        filter={"user_id": user_id})   # ← 스코프 필수
    return rerank_by_recency(hits, k)      # §6
```

**임베딩 모델은 문서·쿼리 동일 계열**을 써라(RAG와 같은 규칙). 메모리는 짧은 문장이므로 짧은 텍스트에 강한 retrieval 임베딩이 유리.

## 3. Namespace 스코핑 (누수 방지)

**메모리 보안의 1순위.** 스코프 없는 검색 = 사용자 A 메모리가 B에게 노출. 계층 스코프:

- **user_id** — 개인화의 기본 경계(영속)
- **agent_id** — 같은 사용자라도 에이전트별 분리("다이어트 봇" vs "코딩 봇")
- **run_id / session** — 한 태스크/세션 한정(단기, 자동 만료 대상)

Mem0 스코프 예(프레임워크가 이걸 관용화):
```python
memory.add(msgs, user_id="alice", agent_id="diet-bot", run_id="consult-001")
memory.get_all(user_id="alice", agent_id="diet-bot")  # OSS Memory()는 스코프를 kwargs로 (교차 필터)
```
직접 구현 시 payload에 세 키를 넣고 검색 filter에 **항상** user_id를 강제하라(기본값 없이, 누락 시 에러 나게).

## 4. LangGraph store semantic search

LangGraph는 장기 메모리를 `BaseStore`로 제공. `index` 설정 시 의미 검색 활성:

```python
from langgraph.store.memory import InMemoryStore   # 프로덕션: Postgres store
from langchain.embeddings import init_embeddings

store = InMemoryStore(index={
    "dims": 1536,
    "embed": init_embeddings("openai:text-embedding-3-small"),
    "fields": ["text"],          # 이 필드만 임베딩
})

# 계층 namespace = 튜플. user_id로 스코프.
store.put(("memories", "alice"), key="pref-1", value={"text": "채식 선호"})
store.put(("memories", "alice"), key="pref-2", value={"text": "서울 거주"})

results = store.search(("memories", "alice"), query="식단 추천", limit=5)  # 의미검색
```

**노드 안에서 store 접근** — `compile(store=store)`로 주입하면 노드 시그니처로 받는다:
```python
from langgraph.store.base import BaseStore
def node(state, *, store: BaseStore):
    uid = state["user_id"]
    hits = store.search(("memories", uid), query=state["input"], limit=5)
    store.put(("memories", uid), key=..., value={"text": new_fact})  # 쓰기도 노드에서
```
`checkpointer`(단기 thread)와 `store`(장기 cross-thread)는 **별개 인자** — 함께 compile해 단기·장기를 동시에 굴린다. TTL: `BaseStore.supports_ttl`/`ttl_config`(구현별, 기본 off).

## 5. Dedup & consolidation

벡터 메모리는 방치하면 유사 항목이 쌓여 검색이 흐려진다. write 경로에서:

```python
def remember_dedup(text, user_id):
    vec = embed(text)
    near = store.search(vec, top_k=3, filter={"user_id": user_id})
    if near and near[0].score > 0.95:          # 거의 동일 → 스킵/병합
        return
    if near and near[0].score > 0.80:          # 관련 有 → LLM이 병합·모순판정
        act = llm_decide(text, near)           # ADD/UPDATE(id)/DELETE(id)/NOOP
        apply(act); return
    store.upsert(id=hash(user_id+text), vector=vec, payload={...})
```
임계값(0.95/0.80)은 임베딩 모델별로 튜닝. Mem0는 이 로직을 내장(`add`가 자동 consolidation). 주기적으로 관련 일화 여러 건을 1개 사실로 압축(episodic→semantic).

## 6. 최근성 decay 랭킹

순수 코사인은 오래된 선호가 최신을 이긴다. 최근성 가중을 섞어라:

```python
import math
def rerank_by_recency(hits, k, half_life_days=30):
    def score(h):
        age_days = (parse(NOW) - parse(h.payload["ts"])).days
        recency = 0.5 ** (age_days / half_life_days)   # 지수 감쇠
        return 0.7 * h.score + 0.3 * recency
    return sorted(hits, key=score, reverse=True)[:k]
```
가중치·반감기는 도메인별. "안정 선호"(semantic)는 감쇠 약하게, "최근 상태"(episodic)는 강하게. 접근 시 `ts` 갱신하면 자주 쓰는 메모리가 살아남는(LRU 유사) 효과.

## 7. 프라이버시·TTL

- **저장 전 마스킹**: PII는 write 경로에서 필터(회수 시점은 늦다). 민감 필드는 아예 저장 금지 목록.
- **user 스코프 일괄 삭제**: GDPR 삭제 = `filter={"user_id": X}` 전량 delete. 처음부터 이 경로를 만들어라.
- **run 스코프 자동 만료**: 세션 메모리는 run_id로 묶어 종료 시 폐기.
- **TTL / 용량 상한**: 장기 항목 만료 시각 + 용량 초과 시 recency 하위 축출(§6 점수 재사용).
- **감사**: 어떤 메모리가 어떤 응답에 회수됐는지 로깅(→ `llmops-evaluation-tracing`). 회수 근거 추적은 메모리 오작동 디버깅의 핵심.
