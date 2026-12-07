---
name: plan-do-code
description: plan-do 절차를 따르되 2단계 계획을 superpowers:writing-plans 형식(파일·인터페이스·테스트·단계)으로 쓴다. 코드 프로젝트에서 명세(spec)나 요구사항 문서가 이미 있을 때 쓴다. 사용자가 "/plan-do-code"으로 직접 호출할 때만 실행된다.
disable-model-invocation: true
hooks:
  Stop:
    - hooks:
        - type: command
          command: "$HOME/.claude/hooks/plan-guard-v2.sh"
---

# plan-do-code

먼저 `~/.claude/skills/plan-do/SKILL.md`를 Read로 읽는다. 1·4·5단계는 그 파일대로 하고 2·3단계만 아래로 바꾼다. Stop 훅과 점검 규칙(근거·보류 사유·원문 대조표)도 같다.

## 시작 전 확인
- 명세 파일 경로를 확인한다. 요청에 없으면 AskUserQuestion으로 묻는다.
- git 저장소가 아니면 writing-plans의 커밋 단계를 빼고, 그 사실을 계획 머리에 적는다. 코드가 없는 작업(문서 작업 등)이면 `/plan-do`가 더 맞다고 알린다.

## 2·3. 계획과 체크리스트 — writing-plans로 한 파일에
- Skill 도구로 `superpowers:writing-plans`를 불러 그 지침대로 계획을 쓴다. 아래만 바꾼다(사용자 지정이 그 스킬의 기본값보다 우선한다).
  - 저장: `<plans>/YYYYMMDD-HHMM-<slug>.md`에 Write 도구로 쓴다. `<plans>`는 plan-do §3과 같다(`__imsi/`가 있으면 `__imsi/plans`, 없으면 `__ClaudeCodeCLI/plans`). 이 파일이 곧 체크리스트이므로 따로 만들지 않는다.
  - 파일 맨 위, writing-plans 머리 앞에 plan-do 머리를 둔다.
    ```markdown
    # <요청 한 줄 요약>
    원문: "<사용자 요청 전문>"

    ## 요구 항목
    - [ ] R1 <항목> — 원문: "<인용>" → Task 1, 2
    - [ ] R2 ...
    - [ ] 최종: 원문 대조표 작성
    ```
  - 모든 R이 적어도 한 Task와 이어져야 한다. 이어지지 않는 R이 있으면 Task를 더한다.
  - writing-plans의 "Execution Handoff"는 따르지 않는다. 실행 방식을 묻지 않고, 계획 검토만 AskUserQuestion으로 요청한 뒤 plan-do 4단계대로 직접 실행한다. executing-plans·subagent-driven-development 스킬은 부르지 않는다.
- Task의 각 Step(`- [ ] **Step N: ...**`)도 체크 항목이다. 끝나면 `[x]`로 바꾸고 줄 끝에 `— 근거: <테스트 출력 등>`을 붙인다.
- 할 일 도구 등록은 plan-do 3단계와 같다.
