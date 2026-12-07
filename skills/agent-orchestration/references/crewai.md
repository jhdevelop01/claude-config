# CrewAI — 역할 기반 크루 + Flow 오케스트레이션

> 근거: context7 `/websites/crewai_en`. Python. 두 축: **Crew**(role·goal·backstory 에이전트가 자율 협업) + **Flow**(이벤트 기반 결정적 오케스트레이션). 실무는 둘을 조합한다 — Flow가 결정적 뼈대, Crew가 각 단계의 자율 작업.

## 목차
1. [Agent / Task / Crew 기본](#1-agent--task--crew-기본)
2. [Sequential vs Hierarchical process](#2-sequential-vs-hierarchical-process)
3. [Flow — 결정적 오케스트레이션](#3-flow--결정적-오케스트레이션)
4. [Flow router (라우팅/HITL 게이트)](#4-flow-router-라우팅hitl-게이트)
5. [상태 관리 (Pydantic)](#5-상태-관리-pydantic)
6. [체크포인팅 (@persist)](#6-체크포인팅-persist)
7. [Flow 안에서 Crew 실행](#7-flow-안에서-crew-실행)
8. [언제 CrewAI를 쓰나](#8-언제-crewai를-쓰나)

---

## 1. Agent / Task / Crew 기본

에이전트는 **role·goal·backstory**로 정의한다(페르소나 프롬프팅). Task는 작업 단위, Crew는 이들을 묶어 실행.

```python
from crewai import Agent, Task, Crew, Process

researcher = Agent(
    role="Senior Research Analyst",
    goal="Produce comprehensive research on the given topic",
    backstory="A veteran analyst known for thorough, well-sourced reports.",
    llm="gpt-4o",
)
research_task = Task(
    description="Research '{topic}' — trends, data, expert opinions.",
    expected_output="A detailed research brief with sources.",
    agent=researcher,
)
crew = Crew(agents=[researcher], tasks=[research_task], process=Process.sequential, verbose=True)
result = crew.kickoff(inputs={"topic": "Edge AI"})
```

## 2. Sequential vs Hierarchical process

| Process | 동작 | 매핑 |
|---|---|---|
| `Process.sequential` | Task를 정의된 순서대로 실행, 출력이 다음으로 전달 | prompt chaining |
| `Process.hierarchical` | **manager**가 작업을 위임·조율·검증 | orchestrator-workers / supervisor |

```python
manager = Agent(role="Project Manager", goal="Manage the crew and ensure quality",
                backstory="Experienced PM.", allow_delegation=True)

crew = Crew(
    agents=[researcher, writer], tasks=[...],
    process=Process.hierarchical,
    manager_agent=manager,      # 또는 manager_llm="gpt-4o"
    planning=True,              # 실행 전 계획 수립
)
```

hierarchical은 `manager_agent` 또는 `manager_llm` **둘 중 하나 필수**. manager가 `allow_delegation=True`로 워커에 위임.

## 3. Flow — 결정적 오케스트레이션

Crew만으로는 자율성이 커서 제어가 어렵다. **Flow**는 `@start`/`@listen`으로 실행 그래프를 명시 — 결정적 뼈대.

```python
from crewai.flow.flow import Flow, listen, start
from pydantic import BaseModel

class ArticleState(BaseModel):
    topic: str = ""
    research: str = ""
    final: str = ""

class ArticleFlow(Flow[ArticleState]):
    @start()
    def do_research(self):
        self.state.research = run_research_crew(self.state.topic)   # Crew 위임
        return self.state.research

    @listen(do_research)                     # do_research 완료 후 실행
    def do_writing(self, research):
        self.state.final = run_writing_crew(research)
        return self.state.final

flow = ArticleFlow()
flow.state.topic = "The Future of Edge AI"
flow.kickoff()
```

`@listen(method)`는 해당 메서드 완료를 구독. `or_(a, b)`/`and_(a, b)`로 다중 조건 조합 가능.

## 4. Flow router (라우팅/HITL 게이트)

`@router`는 조건에 따라 문자열 라벨을 반환, `@listen("label")`이 그 라벨을 구독 → routing·재시도·승인 게이트를 결정적으로 표현.

```python
from crewai.flow.flow import Flow, listen, router, start
from pydantic import BaseModel

class PaymentState(BaseModel):
    amount: float = 0.0
    is_approved: bool = False
    retry_count: int = 0

class PaymentFlow(Flow[PaymentState]):
    @start()
    def process(self):
        self.state.amount = 100.0
        self.state.is_approved = self.state.amount < 1000

    @router(process)
    def check(self, _):
        if self.state.is_approved: return "approved"
        elif self.state.retry_count < 3: return "retry"
        else: return "rejected"

    @listen("approved")
    def handle_approval(self):  return f"${self.state.amount} approved!"

    @listen("retry")
    def handle_retry(self):
        self.state.retry_count += 1
        return "Retry initiated"

    @listen("rejected")
    def handle_rejection(self): return "Rejected."
```

**HITL:** `@router`에서 `"needs_approval"`을 반환하고 승인 리스너에서 인간 입력을 기다리게 하면 승인 게이트가 된다(`@persist()`로 재개).

## 5. 상태 관리 (Pydantic)

`Flow[StateModel]`로 타입 안전 상태. `self.state`로 read/write, 자동 `id` 필드 제공.

```python
class AppState(BaseModel):
    user_name: str = ""
    items: list[str] = []
    processed: bool = False

class MyFlow(Flow[AppState]):
    @start()
    def init(self):
        self.state.user_name = "Taylor"   # 타입 체크됨
        print(f"Flow ID: {self.state.id}")  # 재개 키
```

## 6. 체크포인팅 (@persist)

`@persist()`를 클래스에 붙이면 **매 메서드 실행 후 상태 자동 저장**. flow id로 재개.

```python
from crewai.flow.persistence import persist

@persist()
class PersistentFlow(Flow[CounterState]):
    @start()
    def increment(self): self.state.value += 1

flow1 = PersistentFlow(); flow1.kickoff()
flow2 = PersistentFlow(); flow2.kickoff(inputs={"id": flow1.state.id})  # 저장된 상태 로드
```

durable execution·HITL 재개의 전제.

## 7. Flow 안에서 Crew 실행

관용 패턴: Flow가 결정적 오케스트레이션, 각 스텝이 전문 Crew를 `kickoff`. LangGraph에서 마이그레이션할 때의 표준 형태.

```python
class ArticleFlow(Flow[ArticleState]):
    @start()
    def run_research_crew(self):
        crew = Crew(agents=[researcher], tasks=[research_task])
        self.state.research = crew.kickoff().raw
        return self.state.research

    @listen(run_research_crew)
    def run_writing_crew(self, _):
        crew = Crew(agents=[writer, editor], tasks=[write_task, edit_task])
        self.state.final_article = crew.kickoff().raw
```

## 8. 언제 CrewAI를 쓰나

- "연구원·작가·편집자"처럼 **역할 분담형 팀**을 빠르게 세울 때.
- role/goal/backstory 페르소나가 문제에 자연스러울 때.
- **Flow(결정적) + Crew(자율)** 조합으로 통제와 유연성의 균형을 원할 때.
- 트레이드오프: 자율 협업은 편하지만 세밀한 제어흐름은 LangGraph보다 약함 → 제어가 핵심이면 Flow router로 조이거나 LangGraph 고려.
