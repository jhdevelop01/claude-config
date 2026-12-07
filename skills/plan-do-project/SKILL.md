---
name: plan-do-project
description: plan-do 절차를 따르되 2단계 계획을 planner 에이전트에게 맡긴다. 요청이 모호해 성공 기준부터 정해야 하거나, 여러 날 걸리는 큰 작업이거나, 여러 에이전트에게 나눌 작업에 쓴다. 사용자가 "/plan-do-project"로 직접 호출할 때만 실행된다.
disable-model-invocation: true
hooks:
  Stop:
    - hooks:
        - type: command
          command: "$HOME/.claude/hooks/plan-guard-v2.sh"
---

# plan-do-project

먼저 `~/.claude/skills/plan-do/SKILL.md`를 Read로 읽는다. 1·3·4·5단계는 그 파일대로 하고 2단계만 아래로 바꾼다. Stop 훅과 점검 규칙(근거·보류 사유·원문 대조표)도 같다.

## 2. 계획 — planner 에이전트에게 맡긴다
- Agent 도구로 `planner`를 부른다. planner는 이 대화를 보지 못하므로 프롬프트에 다음을 빠짐없이 넣는다.
  - 사용자 요청 전문(원문 그대로)
  - 1단계의 R1…Rn과 가정
  - 이미 정한 결정과 제약(프로젝트 CLAUDE.md 규칙, 저장 위치, 읽기 전용 경로)
  - "계획 파일은 쓰지 말고 목표·성공 기준(SC)·범위 밖·작업 목록·멈춤 조건·열린 질문을 답변으로 돌려 달라. 작업마다 어느 R을 위한 것인지 적어 달라."
- 돌려받은 결과를 3단계 체크리스트로 옮긴다.
  - 작업은 해당 R 아래 하위 단계로, 성공 기준은 그 단계의 `검증:`으로 넣는다.
  - 작업이 하나도 없는 R이 있으면 planner가 빠뜨린 것이다. 직접 단계를 채운다.
  - 목표·범위 밖·멈춤 조건은 원문 아래에 `## 계획 요약 (planner)`로 붙인다.
- planner가 돌려준 열린 질문이나 사용자 결정 목록이 있으면 실행 전에 AskUserQuestion으로 묻는다.
- 작업 목록의 담당 역할(backend, frontend 등)은 실제로 그 에이전트에게 맡길 때만 쓴다. 맡긴 작업은 그 결과를 직접 확인한 뒤에 체크한다.
