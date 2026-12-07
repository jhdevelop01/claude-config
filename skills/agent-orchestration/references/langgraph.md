# LangGraph — 상태 그래프 오케스트레이션

> 근거: context7 `/langchain-ai/langgraph`, `/langchain-ai/langgraph-supervisor-py`. Python·JS 공용. 멘탈 모델 = **노드(함수) + 엣지(전이) + 공유 State(reducer로 병합)**. 저수준·명령형이라 가장 유연하고 가장 verbose.

## 목차
1. [핵심 그래프 골격](#1-핵심-그래프-골격)
2. [State와 reducer](#2-state와-reducer)
3. [조건 분기 (routing)](#3-조건-분기-routing)
4. [Prebuilt ReAct 에이전트](#4-prebuilt-react-에이전트)
5. [Supervisor 멀티에이전트](#5-supervisor-멀티에이전트)
6. [Command + Send (동적 위임/fan-out)](#6-command--send-동적-위임fan-out)
7. [체크포인팅 (durable execution)](#7-체크포인팅-durable-execution)
8. [Human-in-the-loop (interrupt)](#8-human-in-the-loop-interrupt)
9. [에러·재시도 (RetryPolicy)](#9-에러재시도-retrypolicy)
10. [언제 LangGraph를 쓰나](#10-언제-langgraph를-쓰나)

---

## 1. 핵심 그래프 골격

```python
from langgraph.graph import StateGraph, START, END
from typing import TypedDict

class GraphState(TypedDict):
    question: str
    answer: str

def retrieve(state: GraphState): return {"answer": search(state["question"])}
def generate(state: GraphState): return {"answer": llm(state["answer"])}

builder = StateGraph(GraphState)
builder.add_node("retrieve", retrieve)
builder.add_node("generate", generate)
builder.add_edge(START, "retrieve")
builder.add_edge("retrieve", "generate")
builder.add_edge("generate", END)
graph = builder.compile()
graph.invoke({"question": "..."})
```

노드는 상태의 **부분 업데이트(dict)**를 반환한다. 반환한 키만 병합된다.

## 2. State와 reducer

기본 병합은 덮어쓰기. **누적(append)**하려면 `Annotated`로 reducer를 지정 — 병렬 fan-out 결과 병합의 핵심.

```python
from typing import Annotated
import operator

class State(TypedDict):
    messages: Annotated[list, operator.add]   # 각 노드가 리스트에 append → 자동 합쳐짐
    tasks: Annotated[list[int], operator.add]
```

## 3. 조건 분기 (routing)

```python
def decide(state) -> str:
    return "generate" if state["docs"] else "transform_query"

builder.add_conditional_edges(
    "grade_documents", decide,
    {"generate": "generate", "transform_query": "transform_query"},
)
```

라우터 함수가 다음 노드 이름(문자열)을 반환. 순환(예: `transform_query` → `retrieve`)도 엣지로 자유롭게 구성 — evaluator-optimizer 루프를 그래프로 표현.

## 4. Prebuilt ReAct 에이전트

단일 자율 에이전트는 직접 그래프 대신 prebuilt로.

```python
from langchain_anthropic import ChatAnthropic
from langgraph.prebuilt import create_react_agent

def search(query: str):
    """Call to surf the web."""
    return "It's 60 degrees and foggy."

agent = create_react_agent(ChatAnthropic(model="claude-sonnet-5"), tools=[search])
agent.invoke({"messages": [{"role": "user", "content": "weather in sf?"}]})
```

## 5. Supervisor 멀티에이전트

`langgraph-supervisor` 패키지 = orchestrator-workers의 관용 구현. 중앙 supervisor가 **handoff 툴**로 전문 에이전트에 위임.

```python
from langgraph_supervisor import create_supervisor, create_handoff_tool, create_forward_message_tool
from langgraph.prebuilt import create_react_agent
from langchain_openai import ChatOpenAI

research_agent = create_react_agent(..., name="research_expert")
math_agent = create_react_agent(..., name="math_expert")

workflow = create_supervisor(
    agents=[research_agent, math_agent],
    model=ChatOpenAI(model="gpt-4o"),
    tools=[
        create_handoff_tool(agent_name="research_expert", name="assign_to_research", description="Assign to research expert"),
        create_handoff_tool(agent_name="math_expert", name="assign_to_math", description="Assign to math expert"),
        create_forward_message_tool("supervisor"),   # 에이전트 응답을 사용자에 직접 전달
    ],
    prompt="Use research_expert for facts, math_expert for calculations.",
).compile()
```

- **handoff 툴**: supervisor가 특정 에이전트에 작업을 넘김. `name`/`description`을 명확히 쓸수록 라우팅 정확도↑.
- **forward_message 툴**: 에이전트 응답이 완결이면 supervisor를 거치지 않고 사용자에 직접 전달(토큰 절약).
- **계층 팀**: supervisor를 다시 하위 에이전트로 감싸 팀-of-팀 구성 가능.

## 6. Command + Send (동적 위임/fan-out)

`create_supervisor` 없이 직접 supervisor/맵리듀스를 구현할 때. `Command`로 상태 갱신 + 다음 목적지 지정, `Send`로 동적 팬아웃.

```python
from langgraph.types import Send, Command

def map_node(state: State) -> Command:
    return Command(
        goto=[Send("worker", {"index": i}) for i in range(3)],   # 3개 워커로 동적 팬아웃
        update={"phase": "mapping"},
    )

def worker(state: dict) -> State:
    return {"tasks": [state["index"]]}   # reducer(operator.add)로 자동 병합
```

`Send`는 런타임에 개수가 정해지는 병렬 위임에 쓴다(입력마다 워커 수가 다를 때).

## 7. 체크포인팅 (durable execution)

checkpointer를 붙이면 각 스텝 후 상태가 저장돼 중단→재개, 타임트래블, HITL이 가능.

```python
from langgraph.checkpoint.memory import InMemorySaver   # 프로덕션은 Postgres/SQLite saver
graph = builder.compile(checkpointer=InMemorySaver())

config = {"configurable": {"thread_id": "user-123"}}     # thread_id로 대화/실행 식별
graph.invoke({"question": "..."}, config)
graph.invoke({"question": "follow-up"}, config)          # 같은 thread → 상태 이어짐
```

특정 체크포인트로 되감기: `config = {"configurable": {"thread_id": "1", "checkpoint_id": "..."}}`.

## 8. Human-in-the-loop (interrupt)

```python
from langgraph.types import interrupt, Command

def approval_node(state: State):
    decision = interrupt({"action": "delete_file", "path": state["path"]})  # 여기서 정지, payload 반환
    if decision != "approve":
        return {"status": "cancelled"}
    return {"status": "deleted"}

# 실행 → interrupt에서 멈춤 → 사람이 확인 후 재개:
graph.invoke(Command(resume="approve"), config)   # 같은 thread_id
```

checkpointer 필수. 되돌리기 어려운 액션 앞에 배치.

## 9. 에러·재시도 (RetryPolicy)

```python
from langgraph.types import RetryPolicy

builder.add_node("flaky_api", call_api, retry_policy=RetryPolicy(max_attempts=3))
```

`add_node`는 `retry_policy`, `cache_policy`, `error_handler`, `timeout`, `defer`를 지원. 외부 호출 노드에 재시도·타임아웃을 걸고, 폴백은 조건 엣지로.

## 10. 언제 LangGraph를 쓰나

- 제어 흐름(순환·조건·팬아웃)을 **정밀하게** 통제해야 할 때.
- 체크포인팅·durable HITL·타임트래블이 요구사항일 때.
- 상태 스키마를 손수 설계하고 reducer로 병합 로직을 명시하고 싶을 때.
- 트레이드오프: verbose. 단순 chaining/routing이면 오버킬 — 직접 API 호출이 낫다.
