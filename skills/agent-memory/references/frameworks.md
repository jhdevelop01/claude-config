# Frameworks — LangGraph / Mem0 / Letta(MemGPT)

> 근거: context7 교차확인 — LangGraph(`/langchain-ai/langgraph`), Mem0(`/websites/mem0_ai`), Letta(`/llmstxt/letta_llms-full_txt`). API·모델 ID는 자주 바뀐다 — 코드 작성 전 각 라이브러리 최신 문서/ context7로 재확인하라(특히 model 문자열, 클라이언트 생성자).

## 목차
1. [비교표 — 무엇을 언제](#1-비교표--무엇을-언제)
2. [LangGraph — checkpointer(단기) + store(장기)](#2-langgraph--checkpointer단기--store장기)
3. [Mem0 — 메모리 레이어 (add/search/get_all)](#3-mem0--메모리-레이어-addsearchget_all)
4. [Letta / MemGPT — core·archival·recall + sleep-time](#4-letta--memgpt--corearchivalrecall--sleep-time)
5. [고르기](#5-고르기)

---

## 1. 비교표 — 무엇을 언제

| | **LangGraph** | **Mem0** | **Letta (MemGPT)** |
|---|---|---|---|
| 정체 | 오케스트레이션 프레임워크 + 메모리 프리미티브 | **독립 메모리 레이어** (어디에나 얹음) | **stateful 에이전트 런타임** |
| 단기 | `checkpointer` + thread_id | run_id 스코프(자동 만료) | recall memory(대화이력) |
| 장기 | `store` + namespace(+semantic index) | user/agent 스코프 벡터 | archival memory(벡터 passages) |
| in-context 메모리 | State/프롬프트 직접 관리 | (호출측이 주입) | **memory blocks**(core) — LLM이 툴로 편집 |
| write 정책 | **직접 구현** | **LLM 추출·consolidation 내장** | 에이전트가 툴로 자율 관리 |
| consolidation | 직접 | 내장(ADD/UPDATE/DELETE/NOOP) | sleep-time agent가 정리 |
| 언어 | Py/JS | Py/TS + 매니지드 플랫폼 | Py/TS + 서버(ADE) |
| 최적 | 이미 LangGraph 스택 | 최소 노력 메모리 추가 | 자율 self-editing 에이전트 |

## 2. LangGraph — checkpointer(단기) + store(장기)

두 프리미티브를 **함께** compile: `checkpointer`=thread별 단기(재개), `store`=cross-thread 장기.

```python
from langgraph.checkpoint.memory import InMemorySaver     # 프로덕션: PostgresSaver
from langgraph.store.memory import InMemoryStore          # 프로덕션: Postgres store
from langchain.embeddings import init_embeddings

store = InMemoryStore(index={                              # 장기 + 의미검색
    "dims": 1536, "embed": init_embeddings("openai:text-embedding-3-small"),
    "fields": ["text"]})
graph = builder.compile(checkpointer=InMemorySaver(), store=store)

cfg = {"configurable": {"thread_id": "sess-1", "user_id": "alice"}}
graph.invoke({"messages": [...]}, cfg)      # 같은 thread_id → 단기 이어짐
```

노드에서 장기 store 읽고/쓰기:
```python
from langgraph.store.base import BaseStore
def agent_node(state, config, *, store: BaseStore):
    uid = config["configurable"]["user_id"]
    mems = store.search(("memories", uid), query=state["messages"][-1].content, limit=5)
    # ... LLM 호출에 mems 주입 ...
    store.put(("memories", uid), key=new_id, value={"text": extracted_fact})
```
단기 압축(rolling summary)은 `pre_model_hook` + `RemoveMessage`로(→ `memory-types.md` §3). LangGraph는 정책을 **주지 않는다** — write/consolidate/forget를 네가 짠다. 대신 완전한 통제.

## 3. Mem0 — 메모리 레이어 (add/search/get_all)

프레임워크 독립. `add`가 **대화에서 사실을 LLM으로 추출**하고 기존과 consolidation까지 한다 — 정책이 내장된 게 핵심 가치.

```python
from mem0 import Memory
memory = Memory()          # 오픈소스 self-host. 또는 MemoryClient(api_key=...) 매니지드

# WRITE — messages를 넣으면 내부에서 원자 사실 추출·병합
memory.add(
    [{"role": "user", "content": "I prefer vegetarian food"}],
    user_id="alice", agent_id="diet-bot", run_id="consult-001",  # 계층 스코프
)

# RECALL — 스코프 필터 검색
hits = memory.search("food preferences", user_id="alice", agent_id="diet-bot")
for h in hits["results"]:
    print(h["memory"])     # 추출된 사실 문자열

# 스코프별 조회 / 이력 — OSS Memory()는 스코프를 kwargs로 (v2/platform은 filters={...}, version="v2")
memory.get_all(user_id="alice", agent_id="diet-bot")
memory.history(memory_id="...")   # 한 메모리의 변경 이력
```

**스코프 규율:** `user_id`=영속 개인화, `agent_id`=에이전트별 분리, `run_id`=**단기 세션(자동 만료)**. 이 셋을 조합해 누수 없이 파티션한다. RAG가 아니라 상호작용 이력 레이어임에 주의 — 문서 지식은 여전히 `rag-engineering`.

## 4. Letta / MemGPT — core·archival·recall + sleep-time

에이전트가 **자기 메모리를 툴로 편집**하는 stateful 런타임. 3계층 메모리:

- **core (memory blocks)** — in-context, 라벨+글자수 한도. `human`/`persona` 등. 항상 프롬프트에 보임. LLM이 편집.
- **archival** — 외부 벡터(passages). 명시적으로 저장한 장기 사실/지식. 툴로 insert/search.
- **recall** — 과거 대화이력 자동 검색.

```python
from letta_client import Letta
client = Letta(api_key=os.environ["LETTA_API_KEY"])   # 또는 self-host base_url

agent = client.agents.create(
    model="openai/gpt-4o-mini",
    embedding="openai/text-embedding-3-small",
    memory_blocks=[                                   # ← core memory
        {"label": "human",   "value": "The human's name is Chad."},
        {"label": "persona", "value": "My name is Sam."},
    ],
    tools=["web_search", "run_code"],
    enable_sleeptime=True,        # ← 유휴 시 메모리 정리 에이전트 자동 생성
)

# archival memory (장기 벡터 passages) — 코드에서 직접
client.agents.passages.create(agent_id=agent.id,      # create가 표준(배열 반환 → [0] 접근)
    content="Nexus-6 replicants have a four-year lifespan",
    tags=["technical", "replicant"])
res = client.agents.passages.search(agent_id=agent.id,
    query="how long do replicants live", tags=["technical"], page=0)
```

대화 중에는 **에이전트가 스스로** `core_memory_append`, `archival_memory_insert/search`, `conversation_search` 툴을 호출해 관리(MemGPT의 "가상 컨텍스트 관리" 은유 — 컨텍스트를 페이지 인/아웃).

**sleep-time agent**: `enable_sleeptime=True`면 primary + sleep-time 두 에이전트 생성. primary는 core를 **직접 편집 못 하고** send/search만. sleep-time이 유휴 시 대화·소스를 반성해 **learned context**를 공유 memory block에 써넣는다(memory-types §8 승격의 자동화). 여러 에이전트가 memory block 공유 가능.

## 5. 고르기

- **이미 LangGraph로 오케스트레이션 중, 메모리를 손수 통제** → LangGraph checkpointer+store. 정책은 직접 구현하되 완전 통제.
- **아무 스택에나 최소 노력으로 메모리 레이어** → Mem0. add/search만으로 추출·consolidation·스코프가 굴러감.
- **에이전트가 자기 메모리를 편집하는 자율 stateful 에이전트** → Letta. core/archival/recall + sleep-time.
- 셋 다 **상호작용 이력**용이다. 문서 지식 검색은 `rag-engineering`, 에이전트 배선은 `agent-orchestration`, 메모리 품질 평가는 `agent-evaluation-harness`.
