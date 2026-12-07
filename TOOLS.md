# Claude Code 도구 목록

이 PC의 Claude Code에서 쓰는 도구 전체를 정리한 문서다. 대상은 스킬, 플러그인, 서브에이전트, 커맨드, 훅, MCP 서버, 그리고 이것들이 쓰는 CLI다. 기준은 2026-12-07이다.

표의 두 칸이 핵심이다.
- **설치 담당**: 새 PC에서 이 도구를 무엇이 설치하는지 적었다. `claude-config …`라고 적힌 것은 이 저장소의 `./install.sh`가 설치하므로 **따로 설치하지 않는다.**
- **원본 git**: 도구가 들어 있는 GitHub 저장소다. 같은 저장소가 여러 행에 나오면 한 번 설치로 함께 생기는 것이다.

같은 도구가 여러 경로로 들어오는 경우는 0절에 모았다. 설치하기 전에 0절부터 본다.

## 0. 중복 설치 주의

| 도구 | 겹치는 경로 | 어떻게 하나 |
|---|---|---|
| 스킬 전체 | 이 PC의 `~/.claude/skills`는 https://github.com/jhdevelop01/claude-skills 를 clone한 폴더다. 이 저장소(claude-config)가 같은 스킬을 링크로 넣는다 | 새 PC에서는 claude-skills를 clone하지 않는다. `./install.sh`만 실행한다 |
| 외부 스킬 37개(2.1.2) | 이 PC에서는 대부분 `npx skills add`(https://github.com/vercel-labs/skills)로 받았다(기록 `~/.agents/.skill-lock.json`, jakubkrehel 16개 등은 `~/.agents/skills`에서 링크). 이 저장소의 `external-skills.tsv`도 같은 스킬을 복사한다 | 새 PC에서는 `npx skills add`를 쓰지 않는다. `./install.sh`가 복사한다 |
| `find-skills` | `~/.agents/skills`의 사본과 이 저장소 `skills/find-skills` | 이 저장소 것만 쓴다 |
| `agent-reach` | 스킬(이 저장소 `skills/agent-reach`)과 CLI(`uv-tools.txt`). 원본 git은 둘 다 https://github.com/Panniantong/Agent-Reach | 둘 다 `./install.sh`가 설치한다. 따로 설치하지 않는다 |
| `graphify` | 스킬(이 저장소 `skills/graphify`)과 CLI `graphifyy`(`uv-tools.txt`). 원본 git은 https://github.com/Graphify-Labs/graphify | 둘 다 `./install.sh`가 설치한다 |
| `mineru` | 스킬(`external-skills.tsv`)과 CLI(`uv-tools.txt`). 원본 git은 둘 다 https://github.com/opendatalab/MinerU | 스킬은 사용법, CLI는 실행 파일이라 둘 다 필요하다. 둘 다 `./install.sh`가 설치한다 |
| `docx`, `pdf`, `pptx`, `xlsx` | 이 저장소 `skills/`와 계정 동기화 `anthropic-skills:docx` 등 | 둘 다 자동으로 생긴다. 따로 설치하지 않는다 |
| `blueprint`, `critic`, `hook`, `steelman` | 이 저장소 `skills/`와 계정 동기화(`anthropic-skills:*`, My Uploads 플러그인) | 둘 다 자동으로 생긴다 |
| `skill-creator` | 플러그인 `skill-creator@claude-plugins-official`과 계정 동기화 `anthropic-skills:skill-creator` | 플러그인은 `plugins.txt`가, 동기화는 로그인이 처리한다 |
| `web-design-guidelines` | 활성 스킬(`external-skills.tsv`)과 보관 폴더의 사본 | 보관 사본은 무시한다 |
| Playwright | MCP `playwright`(`npx -y @playwright/mcp@latest`), npm 전역 `@playwright/mcp`·`playwright`(`Brewfile`), gstack의 Chromium | MCP는 npx로 실행하므로 전역 설치가 없어도 동작한다. 브라우저를 따로 설치하지 않는다 |
| `markitdown-mcp` | `uv-tools.txt`와 `mcp/install-mcp.sh`가 둘 다 `uv tool install`을 실행한다 | 두 번째 실행은 아무것도 바꾸지 않는다. 따로 설치하지 않는다 |
| bun | `Brewfile`의 `oven-sh/bun/bun`, gstack `./setup --yes`(bun이 없을 때만 설치) | `Brewfile`이 먼저 실행되므로 한 번만 설치된다 |
| Claude Code 본체 | 이 PC는 native 설치(`~/.local/bin/claude`), README는 `npm install -g @anthropic-ai/claude-code` | 둘 중 하나만 설치한다 |
| Node | `Brewfile`의 `node`와 nvm | 하나만 쓴다. nvm을 쓰면 `Brewfile`의 `node` 줄을 지워도 된다 |
| uv | `Brewfile`의 `uv`와 독립 설치본(이 PC는 `~/.local/bin/uv`) | 하나만 쓴다 |
| `yt-dlp` | `uv-tools.txt`와 pip 전역(이 PC의 pyenv) | `uv-tools.txt` 것만 쓴다 |
| MCP `kimi-cu` | Claude Code user 범위 외에 다른 에이전트(Codex, Kimi Code)에도 등록돼 있다 | Claude Code에는 `mcp/install-mcp.sh`가 한 번 등록한다 |
| MCP `godot` | user 범위와 한 프로젝트의 `.mcp.json` | user 범위 하나로 충분하다 |

## 1. 새 PC 설치 순서

1. 준비 도구를 설치한다: Homebrew, git, jq, Node 20 이상, uv, Claude Code. 명령은 README "새 PC에서" 1단계에 있다.
2. Claude에 로그인한다. 계정 동기화 항목(2.2절 스킬, `data` 플러그인)이 따라온다.
3. 이 저장소를 받고 `./install.sh`를 실행한다. 설치 담당이 `claude-config …`, `gstack`, 플러그인인 항목이 전부 설치된다.
4. 설치 담당이 "직접"인 항목만 따로 설치한다(KimiCU.app, Claude Desktop 확장 등).

## 2. 스킬

`~/.claude/skills`의 항목 144개는 설치 담당에 따라 넷으로 나뉜다: 이 저장소 40, 외부 스킬 37, gstack 65, 스킬이 아닌 폴더 2. 플러그인에 들어 있는 스킬은 3절에 있다.

### 2.1 활성 스킬 (`~/.claude/skills`)

#### 2.1.1 이 저장소의 스킬 — `skills/` (40개)
새 PC에서는 `install.sh`가 `~/.claude/skills/<이름>`에 링크한다. 따로 설치하지 않는다.

| 이름 | 설명 | 설치 담당 | 원본 git |
|---|---|---|---|
| `agent-evaluation-harness` | 멀티스텝 LLM 에이전트 평가 하네스 | claude-config `skills/agent-evaluation-harness` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `agent-memory` | 에이전트 단기·장기 메모리 설계·리뷰 | claude-config `skills/agent-memory` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `agent-orchestration` | 워크플로 vs 에이전트, 멀티에이전트 오케스트레이션 패턴 | claude-config `skills/agent-orchestration` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `agent-reach` | 소셜·커뮤니티 플랫폼 읽기 전용 검색·조회(샤오홍슈, Reddit 등) | claude-config `skills/agent-reach` (링크) | https://github.com/jhdevelop01/claude-config · 원래 출처 https://github.com/Panniantong/Agent-Reach |
| `blueprint` | 막연한 아이디어를 실행 가능한 계획으로 변환 | claude-config `skills/blueprint` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `critic` | 칭찬 없이 실패 이유를 냉정하게 비판 | claude-config `skills/critic` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `dataset-curation-synthetic-data` | 학습·평가 데이터 정제·합성 | claude-config `skills/dataset-curation-synthetic-data` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `distributed-llm-training` | 다중 GPU/노드 분산 LLM 학습 | claude-config `skills/distributed-llm-training` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `docx` | Word(.docx) 생성·편집·읽기 | claude-config `skills/docx` (링크) | https://github.com/jhdevelop01/claude-config · Anthropic 문서 스킬 사본(라이선스 Proprietary), 원래 저장소 확인 안 됨 |
| `eli5` | 어려운 개념을 쉽게 풀어 설명 | claude-config `skills/eli5` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `find-skills` | 설치 가능한 스킬 검색·설치 안내 | claude-config `skills/find-skills` (링크) | https://github.com/jhdevelop01/claude-config · 원래 출처 https://github.com/vercel-labs/skills |
| `first-principles` | 통념을 걷어내고 제1원리로 재추론 | claude-config `skills/first-principles` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `graphify` | 폴더를 지식 그래프(HTML/JSON/리포트)로 변환 | claude-config `skills/graphify` (링크) | https://github.com/jhdevelop01/claude-config · 원래 출처 https://github.com/Graphify-Labs/graphify (graphifyy 패키지가 만드는 스킬) |
| `hook` | 주제를 시선 끄는 도입부(훅)로 변환 | claude-config `skills/hook` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `huggingface-model-data` | HuggingFace 모델·데이터 로드·실행 | claude-config `skills/huggingface-model-data` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `llm-cost-latency-optimization` | LLM 앱 비용·지연 최적화(캐싱·압축 등) | claude-config `skills/llm-cost-latency-optimization` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `llm-fine-tuning` | LoRA/QLoRA/SFT/DPO 파인튜닝 | claude-config `skills/llm-fine-tuning` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `llm-inference-serving` | vLLM·TGI·SGLang·Ollama 서빙 스택 선택·운영 | claude-config `skills/llm-inference-serving` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `llmops-evaluation-tracing` | 프로덕션 LLM 트레이싱·관측·온라인 평가 | claude-config `skills/llmops-evaluation-tracing` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `pdf` | PDF 읽기·병합·분할·폼·OCR | claude-config `skills/pdf` (링크) | https://github.com/jhdevelop01/claude-config · Anthropic 문서 스킬 사본(라이선스 Proprietary), 원래 저장소 확인 안 됨 |
| `plan-check` | plan-do 체크리스트 처리 여부 점검(읽기 전용) | claude-config `skills/plan-check` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `plan-do` | 요청을 원자 항목으로 분해·체크리스트로 빠짐없이 처리 | claude-config `skills/plan-do` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `plan-do-code` | plan-do + 코드용 계획(writing-plans 형식) | claude-config `skills/plan-do-code` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `plan-do-project` | plan-do + planner 에이전트 계획 | claude-config `skills/plan-do-project` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `pptx` | PowerPoint(.pptx) 생성·편집·읽기 | claude-config `skills/pptx` (링크) | https://github.com/jhdevelop01/claude-config · Anthropic 문서 스킬 사본(라이선스 Proprietary), 원래 저장소 확인 안 됨 |
| `premortem` | 계획 실패 가정 후 원인 역추적(프리모템) | claude-config `skills/premortem` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `prompt-engineering-review` | 프롬프트·시스템 프롬프트 설계·리뷰 | claude-config `skills/prompt-engineering-review` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `prompt-evaluation-regression` | 프롬프트·모델 변경 회귀 평가 | claude-config `skills/prompt-evaluation-regression` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `quantization-tokenization` | 토크나이저·챗 템플릿·양자화 기초 | claude-config `skills/quantization-tokenization` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `rag-engineering` | RAG 파이프라인 설계·디버깅·평가 | claude-config `skills/rag-engineering` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `research-ideation-experiment-design` | 연구 아이디어·실험 설계 | claude-config `skills/research-ideation-experiment-design` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `research-review` | 연구(논문·실험) 리뷰 | claude-config `skills/research-review` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `safety-security-review` | LLM 안전·보안 리뷰 | claude-config `skills/safety-security-review` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `skill-authoring-qa` | 기존/작성 중 에이전트 스킬 QA·표준화 | claude-config `skills/skill-authoring-qa` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `steelman` | 허술한 주장을 가장 강한 형태로 재구성 | claude-config `skills/steelman` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `structured-output` | 구조화 출력(JSON 스키마 등) 설계 | claude-config `skills/structured-output` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `tool-calling-mcp-design` | 도구 스키마·MCP 도구 설계 | claude-config `skills/tool-calling-mcp-design` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `video-tool-research` | 영상 속 개발 도구 주장 팩트체크·한국어 리포트 | claude-config `skills/video-tool-research` (링크) | https://github.com/jhdevelop01/claude-config · 직접 만듦 |
| `writing-guidelines` | 문서·글의 Writing Guidelines 준수 리뷰 | claude-config `skills/writing-guidelines` (링크) | https://github.com/jhdevelop01/claude-config · 작성자 vercel 표기, 원래 저장소 확인 안 됨 |
| `xlsx` | 스프레드시트(.xlsx/.csv) 생성·편집·분석 | claude-config `skills/xlsx` (링크) | https://github.com/jhdevelop01/claude-config · Anthropic 문서 스킬 사본(라이선스 Proprietary), 원래 저장소 확인 안 됨 |

#### 2.1.2 외부 스킬 — `external-skills.tsv` (37개)
`install.sh`가 원본 저장소에서 폴더만 복사한다. 같은 저장소를 따로 clone하거나 `npx skills add`로 다시 설치하지 않는다.

| 이름 | 설명 | 설치 담당 | 원본 git |
|---|---|---|---|
| `afk` | 자리 비운 사이 프로젝트 개선·아이디어 구현 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `better-accessibility` | 키보드·포커스·ARIA·스크린리더 접근성 점검·수정 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `better-colors` | 팔레트·시맨틱 토큰 등 색상 시스템 구축·검사 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `better-interface` | 접근성·레이아웃·카피 등 인터페이스 종합 리뷰 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `better-layout` | 그룹핑·정렬·반응형 레이아웃 정립 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `better-motion` | 애니메이션 대상·수치(시간·이징) 결정과 구현 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `better-typography` | 타입 스케일·간격·줄바꿈 등 텍스트 렌더링 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `better-ui` | 라운드·광학 정렬·그림자·아이콘 상태 다듬기 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `better-writing` | 라벨·오류·빈 상태 등 인터페이스 카피 작성·리뷰 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `break` | 컴포넌트를 모든 시나리오로 렌더해 스트레스 테스트 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `build-design` | Figma/디자인 이미지에서 토큰 맞춰 UI 구현 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `correct` | 에이전트의 반복 실수를 구조적으로 불가능하게 만듦 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/cursor/plugins |
| `design-taste-frontend` | 프론트엔드 디자인 취향·품질 가이드 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/Leonxlnx/taste-skill |
| `evaluating-llms-harness` | lm-eval-harness로 60+ 학술 벤치마크 평가 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/davila7/claude-code-templates |
| `explain-interface` | 웹사이트·효과·애니메이션 구현 방식 해설 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `geo-sleuth` | 사진 위치·시기 추정(도구 검증 추론) | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/Oldcircle/geo-sleuth |
| `hallmark` | AI 티 안 나는 디자인된 웹사이트·페이지 제작 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/Nutlope/hallmark |
| `interface-review` | 브랜치·PR이 만든 인터페이스 문제 리뷰 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `mcp-builder` | 고품질 MCP 서버 제작 가이드 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/anthropics/skills |
| `mineru` | MinerU로 문서 파싱·OCR·검색·인용 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/opendatalab/MinerU |
| `state-machine` | 컴포넌트의 모든 상태를 목 데이터로 렌더해 확인 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `threejs-animation` | three.js 키프레임·스켈레탈·모프 애니메이션 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-asset-pipeline` | gltf-transform으로 glTF 에셋 최적화 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-fundamentals` | three.js 씬·카메라·렌더러 기본 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-geometry` | three.js 지오메트리 생성·가공 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-interaction` | 레이캐스팅·컨트롤·드래그 등 상호작용 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-lighting` | 조명·그림자·HDR 환경광 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-loaders` | glTF·텍스처 등 에셋 로딩 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-materials` | 머티리얼 선택·설정(PBR 등) | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-performance` | three.js 성능 측정·최적화 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-postprocessing` | 포스트프로세싱 패스·WebGPU/TSL | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-react-three-fiber` | React Three Fiber/drei 씬 구성 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-shaders` | 커스텀 GLSL 셰이더 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `threejs-textures` | 텍스처 로딩·색공간·UV | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/CloudAI-X/threejs-skills |
| `upskill` | 프로젝트·과거 세션을 분석해 스킬·훅 제안 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `variant` | 컴포넌트 변형 여러 개 생성·비교 선택 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/jakubkrehel/skills |
| `web-design-guidelines` | UI 코드의 Web Interface Guidelines 준수 리뷰 | claude-config `external-skills.tsv` (폴더 복사) | https://github.com/vercel-labs/agent-skills |

#### 2.1.3 gstack 계열 (65개)
`install.sh`가 gstack을 clone하고 `./setup`을 실행하면 전부 생긴다. 하나씩 설치하지 않는다.

| 이름 | 설명 | 설치 담당 | 원본 git |
|---|---|---|---|
| `_gstack-command` | gstack 스킬 라우터(커맨드 진입점) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `connect-chrome` | GStack Browser(AI 제어 Chromium) 실행 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack` | gstack 계열 라우터: 요청에 맞는 gstack 스킬 선택 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-autoplan` | CEO·디자인·엔지니어링·DX 리뷰 자동 순차 실행 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-benchmark` | 웹 성능 회귀 탐지 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-benchmark-models` | Claude/GPT/Gemini 모델 간 스킬 벤치마크 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-browse` | 실제 브라우저로 페이지 열기·클릭·스크린샷 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-canary` | 배포 후 카나리 모니터링 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-careful` | 파괴적 명령 경고 안전장치 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-codex` | OpenAI Codex CLI 래퍼(리뷰·세컨드 오피니언) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-connect-chrome` | GStack Browser 실행(사이드바 확장 포함) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-context-restore` | /context-save로 저장한 작업 맥락 복원 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-context-save` | 작업 맥락 저장 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-cso` | 보안 감사(정적 분석 + 재현·수리 후보) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-design-consultation` | 제품 파악 후 전체 디자인 시스템 제안 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-design-html` | 확정 디자인을 프로덕션급 HTML/CSS로 생성 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-design-motion` | 승인된 디자인을 MP4/GIF 모션으로 변환 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-design-review` | 시각 불일치·간격·AI 슬롭 패턴 QA | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-design-shotgun` | AI 디자인 변형 다수 생성·비교 보드 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-deslop-shared-libs` | 공통화할 만한 코드 추출 후보 탐색 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-devex-review` | 라이브 개발자 경험(DX) 감사 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-diagram` | 영문 설명/mermaid를 다이어그램 3종으로 변환 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-document-generate` | 기능·모듈·프로젝트 문서 신규 생성 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-document-release` | 릴리스 후 문서 감사·갱신 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-eval-plan` | 유료 평가 사전등록·무비용 드라이런 후 실행 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-freeze` | 세션 중 편집을 특정 디렉터리로 제한 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-guard` | 파괴 명령 경고 + 디렉터리 제한(풀 안전 모드) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-health` | 코드 품질 대시보드 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-ios-clean` | iOS 앱에서 DebugBridge·DEBUG 배선 제거 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-ios-design-review` | 실기기 iOS 앱 시각 디자인 감사 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-ios-fix` | 자율 iOS 버그 수정 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-ios-qa` | SwiftUI 앱 실기기 QA | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-ios-sync` | iOS 디버그 브리지를 최신 템플릿으로 재생성 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-land-and-deploy` | PR 머지 후 배포(랜드&디플로이) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-landing-report` | 워크스페이스 ship 큐 읽기 전용 대시보드 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-learn` | 프로젝트 학습 내용 관리 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-make-pdf` | 마크다운을 출판 품질 PDF로 변환 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-modernize` | 오래된 PR을 현재 베이스에 맞춰 판정(MODERNIZE/REWORK/CLOSE) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-office-hours` | YC 오피스아워식 브레인스토밍·사업성 점검 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-open-gstack-browser` | GStack Browser 실행(사이드바 확장 포함) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-pair-agent` | 원격 AI 에이전트를 브라우저와 페어링 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-plan-ceo-review` | CEO/창업자 시점 계획 리뷰 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-plan-design-review` | 디자이너 시점 계획 리뷰 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-plan-devex-review` | 개발자 경험 관점 계획 리뷰 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-plan-eng-review` | 아키텍처·데이터 흐름 확정용 엔지니어링 계획 리뷰 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-plan-tune` | 질문 민감도·개발자 성향 자기 조정 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-qa` | 사이트·API·CLI 테스트 후 버그 수정 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-qa-only` | QA 리포트만(수정 없음) | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-retro` | 주간 엔지니어링 회고 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-review` | 머지 전 diff 리뷰 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-runaway-stopper` | 폭주 Capy 스레드·서브에이전트 탐지·중지 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-scrape` | 로그인된 브라우저 세션으로 웹 데이터 수집 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-setup-browser-cookies` | 실제 Chromium 쿠키를 헤드리스 세션에 가져오기 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-setup-deploy` | /land-and-deploy 배포 설정 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-setup-gbrain` | 코딩 에이전트용 gbrain 설치·초기화 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-ship` | 베이스 머지·테스트·버전/CHANGELOG·PR 생성 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-skillify` | /scrape 흐름을 영구 브라우저 스킬로 고정 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-spec` | 모호한 의도를 5단계로 실행 가능한 스펙화 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-sync-gbrain` | gbrain을 저장소 코드와 동기화 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-test-audit` | 저가치·중복 테스트 탐지 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-ubicloud` | Ubicloud 임시 VM에서 무거운 빌드·평가 실행 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-unfreeze` | /freeze 편집 제한 해제 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-upgrade` | gstack 최신 버전 업그레이드 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-verify` | /ship이 정한 검사·테스트를 통과까지 실행 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |
| `gstack-write-skill` | 새 에이전트 스킬 작성·개선 | gstack `./setup` (install.sh가 실행) | https://github.com/garrytan/gstack |

#### 2.1.4 스킬이 아닌 폴더 (2개)

| 이름 | 설명 | 설치 담당 | 원본 git |
|---|---|---|---|
| `mcp` | (스킬 아님) MCP 서버 4종 이식 스크립트·설정 폴더 | 없음. claude-config `mcp/`가 대신함 | 없음 |
| `synced` | (스킬 아님) Claude 데스크톱 anthropic-skills 동기화 버킷(아래 별도 표) | 계정 동기화(로그인하면 생김) | 없음 |

### 2.2 계정 동기화 스킬 `anthropic-skills:*` (`~/.claude/skills/synced`, 17개)

설치하지 않는다. 같은 계정으로 로그인하면 따라온다.

| 이름 | 설명 | 설치 담당 | 원본 git |
|---|---|---|---|
| `blueprint` | 막연한 아이디어를 실행 가능한 계획으로 변환 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `built-in-browser` | 내장 브라우저 사용 전 읽는 안내 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `chrome-browser` | Claude in Chrome 사용 전 읽는 안내 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `computer-use` | 데스크톱 앱 조작(computer use) 안내 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `critic` | 칭찬 없이 실패 이유를 냉정하게 비판 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `deep-research` | 다중 소스 조사·종합 리포트(서브에이전트 조율) | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `docs` | 편집·공유 가능한 문서(docs) 작성 안내 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `docx` | Word 문서 생성·편집 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `google-workspace` | Google Drive/Docs/Sheets/Slides 커넥터 사용 안내 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `hook` | 주제를 시선 끄는 도입부(훅)로 변환 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `import-memory` | 타 AI 어시스턴트 메모리 내보내기를 Claude로 가져오기 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `morning` | 아침 브리프 HTML 아티팩트 렌더·설정 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `pdf` | PDF 처리 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `pptx` | PowerPoint 생성·편집 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `skill-creator` | 스킬 생성·개선·성능 측정 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `steelman` | 허술한 주장을 가장 강한 형태로 재구성 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |
| `xlsx` | 스프레드시트 생성·편집 | 계정 동기화(같은 계정으로 로그인) | 없음(Anthropic 계정) |

### 2.3 `~/.agents/skills` (19개, 이 PC에서는 2.1 링크의 원본)

이 PC에서는 `npx skills`(vercel-labs/skills)가 여기에 받고 `~/.claude/skills`에서 링크했다. 새 PC에서는 이 폴더를 만들지 않고 2.1의 방식으로 바로 설치된다.

| 이름 | 설명 | 설치 담당 | 원본 git |
|---|---|---|---|
| `afk` | 자리 비운 사이 프로젝트 개선·아이디어 구현 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `agent-reach` | 소셜·커뮤니티 플랫폼 읽기 전용 검색·조회(샤오홍슈, Reddit 등) | claude-config `skills/agent-reach` | https://github.com/jhdevelop01/claude-config · 원래 출처 https://github.com/Panniantong/Agent-Reach |
| `better-accessibility` | 키보드·포커스·ARIA·스크린리더 접근성 점검·수정 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `better-colors` | 팔레트·시맨틱 토큰 등 색상 시스템 구축·검사 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `better-interface` | 접근성·레이아웃·카피 등 인터페이스 종합 리뷰 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `better-layout` | 그룹핑·정렬·반응형 레이아웃 정립 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `better-motion` | 애니메이션 대상·수치(시간·이징) 결정과 구현 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `better-typography` | 타입 스케일·간격·줄바꿈 등 텍스트 렌더링 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `better-ui` | 라운드·광학 정렬·그림자·아이콘 상태 다듬기 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `better-writing` | 라벨·오류·빈 상태 등 인터페이스 카피 작성·리뷰 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `break` | 컴포넌트를 모든 시나리오로 렌더해 스트레스 테스트 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `build-design` | Figma/디자인 이미지에서 토큰 맞춰 UI 구현 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `evaluating-llms-harness` | lm-eval-harness로 60+ 학술 벤치마크 평가 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/davila7/claude-code-templates |
| `explain-interface` | 웹사이트·효과·애니메이션 구현 방식 해설 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `find-skills` | 설치 가능한 스킬 검색·설치 안내 | claude-config `skills/find-skills` | https://github.com/jhdevelop01/claude-config · 원래 출처 https://github.com/vercel-labs/skills |
| `interface-review` | 브랜치·PR이 만든 인터페이스 문제 리뷰 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `state-machine` | 컴포넌트의 모든 상태를 목 데이터로 렌더해 확인 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `upskill` | 프로젝트·과거 세션을 분석해 스킬·훅 제안 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |
| `variant` | 컴포넌트 변형 여러 개 생성·비교 선택 | claude-config `external-skills.tsv`가 `~/.claude/skills`에 바로 복사 | https://github.com/jakubkrehel/skills |

### 2.4 보관 스킬 (`~/.claude/skills_archive`, 61개)

쓰지 않아 옮겨 둔 것이다. 새 PC에 설치하지 않는다.

| 이름 | 설명 | 설치 담당 | 원본 git |
|---|---|---|---|
| `academic-plotting` | ML 논문용 출판 품질 그림 생성 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `ai-elements` | ai-elements AI 채팅 UI 컴포넌트 | 설치 안 함(보관용, 이 저장소에 없음) | https://github.com/vercel/ai-elements |
| `ai-sdk` | Vercel AI SDK 질의·기능 구현 | 설치 안 함(보관용, 이 저장소에 없음) | https://github.com/vercel/ai |
| `analyze-mlflow-chat-session` | MLflow 챗 세션(멀티턴 트레이스) 분석 | 설치 안 함(보관용, 이 저장소에 없음) | MLflow (저장소 확인 안 됨) |
| `analyze-mlflow-trace` | MLflow 단일 트레이스 분석 | 설치 안 함(보관용, 이 저장소에 없음) | MLflow (저장소 확인 안 됨) |
| `api-contract-openapi` | REST API/OpenAPI 계약 설계·리뷰 | 설치 안 함(보관용, 이 저장소에 없음) | 백엔드 (저장소 확인 안 됨) |
| `audiocraft` | MusicGen/AudioGen 음악·사운드 생성 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `auth-security-review` | 인증·인가·앱 보안 리뷰 | 설치 안 함(보관용, 이 저장소에 없음) | 백엔드 (저장소 확인 안 됨) |
| `backend-test-ci` | 백엔드 테스트·CI | 설치 안 함(보관용, 이 저장소에 없음) | 백엔드 (저장소 확인 안 됨) |
| `blip-2` | BLIP-2 비전-언어 사전학습 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `building-components` | 접근성 좋은 합성형 UI 컴포넌트 제작 | 설치 안 함(보관용, 이 저장소에 없음) | https://github.com/vercel/components.build |
| `clip` | CLIP 제로샷 이미지 분류·매칭 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `compiler` | 논문·저장소·로그를 연구 산출물로 컴파일 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `cosmos-policy` | NVIDIA Cosmos Policy 평가(LIBERO/RoboCasa) | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `db-migration-sql-review` | DB 마이그레이션·SQL 리뷰 | 설치 안 함(보관용, 이 저장소에 없음) | 백엔드 (저장소 확인 안 됨) |
| `deploy-to-vercel` | Vercel 배포 | 설치 안 함(보관용, 이 저장소에 없음) | Vercel(frontmatter) (저장소 확인 안 됨) |
| `instrumenting-with-mlflow-tracing` | MLflow Tracing 계측 | 설치 안 함(보관용, 이 저장소에 없음) | MLflow (저장소 확인 안 됨) |
| `knowledge-distillation` | 교사→학생 지식 증류 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `lambda-labs` | Lambda Labs GPU 클라우드 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `litgpt` | LitGPT로 LLM 구현·학습 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `llava` | LLaVA 시각 지시 튜닝 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `long-context` | RoPE/YaRN/ALiBi 컨텍스트 확장 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `mamba` | Mamba 상태공간 모델 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `ml-paper-writing` | NeurIPS/ICML 등 ML 논문 작성 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `mlflow-onboarding` | MLflow 온보딩 | 설치 안 함(보관용, 이 저장소에 없음) | MLflow (저장소 확인 안 됨) |
| `modal` | Modal 서버리스 GPU | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `model-merging` | mergekit 모델 병합 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `model-pruning` | Wanda/SparseGPT 가지치기 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `moe-training` | MoE 모델 학습(DeepSpeed/HF) | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `nanogpt` | nanoGPT 교육용 GPT 구현 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `next-cache-components-adoption` | Next.js Cache Components 도입 | 설치 안 함(보관용, 이 저장소에 없음) | https://github.com/vercel/next.js |
| `nnsight` | nnsight 신경망 내부 해석 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `openpi` | Physical Intelligence OpenPI 파인튜닝·서빙 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `openvla-oft` | OpenVLA-OFT 로봇 정책 파인튜닝 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `presenting-conference-talks` | 논문에서 학회 발표 슬라이드 생성 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `pyvene` | pyvene 인과 개입 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `querying-mlflow-metrics` | MLflow 트레이스 지표 조회 | 설치 안 함(보관용, 이 저장소에 없음) | MLflow (저장소 확인 안 됨) |
| `react-native-skills` | React Native 가이드 | 설치 안 함(보관용, 이 저장소에 없음) | Vercel(frontmatter) (저장소 확인 안 됨) |
| `react-view-transitions` | React View Transition 애니메이션 | 설치 안 함(보관용, 이 저장소에 없음) | Vercel(frontmatter) (저장소 확인 안 됨) |
| `research-manager` | 연구 출처(provenance) 기록 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `retrieving-mlflow-traces` | MLflow 트레이스 조회 | 설치 안 함(보관용, 이 저장소에 없음) | MLflow (저장소 확인 안 됨) |
| `rigor-reviewer` | ARA Seal Level 2 인식론적 리뷰 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `rwkv` | RWKV RNN+Transformer 하이브리드 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `saelens` | SAELens 희소 오토인코더 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `searching-mlflow-docs` | MLflow 공식 문서 검색 | 설치 안 함(보관용, 이 저장소에 없음) | MLflow (저장소 확인 안 됨) |
| `segment-anything` | SAM 이미지 분할 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `skypilot` | SkyPilot 멀티클라우드 오케스트레이션 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `speculative-decoding` | 추측 디코딩·Medusa 추론 가속 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `stable-diffusion` | Stable Diffusion 이미지 생성 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `swanlab` | SwanLab 실험 추적 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `systems-paper-writing` | OSDI/SOSP 등 시스템 논문 작성 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `tensorboard` | TensorBoard 학습 시각화 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `torchtitan` | torchtitan PyTorch 분산 사전학습 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `transformer-lens` | TransformerLens 기계적 해석 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `vercel-cli-with-tokens` | 토큰 기반 Vercel CLI 운영 | 설치 안 함(보관용, 이 저장소에 없음) | Vercel(frontmatter) (저장소 확인 안 됨) |
| `vercel-composition-patterns` | React 합성 패턴 | 설치 안 함(보관용, 이 저장소에 없음) | https://github.com/vercel-labs/agent-skills |
| `vercel-optimize` | Vercel 비용·성능 최적화 | 설치 안 함(보관용, 이 저장소에 없음) | Vercel(frontmatter) (저장소 확인 안 됨) |
| `vercel-react-best-practices` | React/Next.js 성능 가이드라인 | 설치 안 함(보관용, 이 저장소에 없음) | https://github.com/vercel-labs/agent-skills |
| `web-design-guidelines` | Web Interface Guidelines UI 리뷰 | 설치 안 함(보관용, 이 저장소에 없음) | https://github.com/vercel-labs/agent-skills |
| `weights-and-biases` | Weights & Biases 실험 추적 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |
| `whisper` | Whisper 음성 인식 | 설치 안 함(보관용, 이 저장소에 없음) | Orchestra Research (저장소 확인 안 됨) |

## 3. 플러그인과 마켓플레이스

### 3.1 마켓플레이스 (7개)
| 이름 | 원본 git | 설치 담당 |
|---|---|---|
| `claude-plugins-official` | https://github.com/anthropics/claude-plugins-official | claude-config `install.sh`(`claude plugin marketplace add`) |
| `ponytail` | https://github.com/DietrichGebert/ponytail | claude-config `settings.template.json` + `install.sh` |
| `addy-agent-skills` | https://github.com/addyosmani/agent-skills | 〃 |
| `one-skill-to-rule-them-all` | https://github.com/rebelytics/one-skill-to-rule-them-all | 〃 |
| `ui-ux-pro-max-skill` | https://github.com/nextlevelbuilder/ui-ux-pro-max-skill | 〃 |
| `bama` | https://github.com/daveebbelaar/bama | 〃 |
| `heydamir` | https://github.com/heydamir/unslop | 〃 |

### 3.2 플러그인 (12개, 전부 user 범위·활성)
설치 담당은 전부 claude-config `plugins.txt`다. 플러그인 안의 스킬·에이전트·커맨드·훅은 플러그인과 함께 생기므로 하나씩 설치하지 않는다.

| 플러그인 | 마켓 | 들어 있는 것 | 원본 git |
|---|---|---|---|
| `superpowers` | `claude-plugins-official` | 스킬 15(브레인스토밍·TDD·디버깅 등 작업 절차), 훅 1(SessionStart) | https://github.com/obra/superpowers |
| `skill-creator` | `claude-plugins-official` | 스킬 1(스킬 작성·평가) | https://github.com/anthropics/claude-plugins-official (`plugins/skill-creator`) |
| `claude-code-setup` | `claude-plugins-official` | 스킬 1(Claude Code 자동화 추천) | https://github.com/anthropics/claude-plugins-official (`plugins/claude-code-setup`) |
| `frontend-design` | `claude-plugins-official` | 스킬 1(프론트엔드 디자인 가이드) | https://github.com/anthropics/claude-plugins-public (`plugins/frontend-design`) |
| `hookify` | `claude-plugins-official` | 스킬 1, 에이전트 1, 커맨드 4, 훅 4 | https://github.com/anthropics/claude-plugins-public (`plugins/hookify`) |
| `ralph-loop` | `claude-plugins-official` | 커맨드 3, 훅 1(Stop) | https://github.com/anthropics/claude-plugins-public (`plugins/ralph-loop`) |
| `ponytail` | `ponytail` | 스킬 12("최소 변경" 코딩 모드), 훅 3 | https://github.com/DietrichGebert/ponytail |
| `agent-skills` | `addy-agent-skills` | 스킬 26, 에이전트 5. TOML 커맨드 10개는 로드되는지 확인 안 됨 | https://github.com/addyosmani/agent-skills |
| `task-observer` | `one-skill-to-rule-them-all` | 스킬 1(스킬을 만들고 개선하는 메타 스킬) | https://github.com/rebelytics/one-skill-to-rule-them-all |
| `ui-ux-pro-max` | `ui-ux-pro-max-skill` | 스킬 13(UI/UX 디자인) | https://github.com/nextlevelbuilder/ui-ux-pro-max-skill |
| `bama` | `bama` | 스킬 21(Mac 앱 제작) | https://github.com/daveebbelaar/bama |
| `unslop` | `heydamir` | 스킬 1(AI티 나는 UI 다듬기) | https://github.com/heydamir/unslop |

### 3.3 계정 동기화 플러그인
설치하지 않는다. 같은 계정으로 로그인하면 따라온다. 원본 git은 없다(Anthropic 계정).
- `data`(Anthropic): `data:*` 스킬과 MCP 8개(5.3절)
- My Uploads: `hook`, `steelman`, `critic`, `blueprint`(같은 이름이 이 저장소 `skills/`에도 있다 → 0절)
- `cowork-plugin-management`

## 4. 서브에이전트, 커맨드, 훅, 설정

### 4.1 서브에이전트
| 이름 | 하는 일 | 설치 담당 | 원본 git |
|---|---|---|---|
| `ai-engineer` | LLM·RAG·멀티에이전트·평가 개발 | claude-config `agents/` (링크) | https://github.com/jhdevelop01/claude-config |
| `backend` | API·DB·인증·서버 테스트 | 〃 | 〃 |
| `frontend` | 웹 UI·상태·접근성 | 〃 | 〃 |
| `webgl` | three.js·R3F·셰이더 | 〃 | 〃 |
| `game-dev` | Godot 4·웹 게임 | 〃 | 〃 |
| `planner` | 목표·범위·작업 분해(코드 안 씀) | 〃 | 〃 |
| `doc-consistency-checker` | 분석 문서 간 ID·정합성 검사(읽기 전용) | 〃 | 〃 |
| `html-publisher` | md 분석 문서를 자기완결 HTML로 생성·검증 | 〃 | 〃 |
| `rfp-tracer` | RFP 원문 쪽·행 근거 대조(읽기 전용) | 〃 | 〃 |
| `video-tool-researcher` | 영상 속 개발 도구 주장 팩트체크 | 〃 | 〃 |
| `accessibility-auditor`, `code-reviewer`, `security-auditor`, `test-engineer`, `web-performance-auditor` | 리뷰·감사 에이전트 | 플러그인 `agent-skills` | https://github.com/addyosmani/agent-skills |
| `conversation-analyzer` | 대화에서 훅으로 막을 행동 찾기 | 플러그인 `hookify` | https://github.com/anthropics/claude-plugins-public |

프로젝트 폴더의 `.claude/agents`에 있는 에이전트는 각 프로젝트 저장소에 둔다. 이 문서에서 다루지 않는다.

### 4.2 커맨드
| 커맨드 | 하는 일 | 설치 담당 | 원본 git |
|---|---|---|---|
| `/team` | 독립 작업이 2개 이상일 때만 Agent Teams로 병렬 처리 | claude-config `commands/` (링크) | https://github.com/jhdevelop01/claude-config |
| `/hookify`, `/hookify:configure`, `/hookify:help`, `/hookify:list` | 훅 규칙 생성·설정·목록 | 플러그인 `hookify` | https://github.com/anthropics/claude-plugins-public |
| `/ralph-loop`, `/cancel-ralph`, `/help` | Ralph 반복 루프 실행·취소 | 플러그인 `ralph-loop` | https://github.com/anthropics/claude-plugins-public |

### 4.3 훅과 보조 스크립트
| 이름 | 하는 일 | 설치 담당 | 원본 git |
|---|---|---|---|
| `plan-guard-v2.sh` | Stop 훅. 이 세션이 쓴 plan-do 체크리스트가 점검을 통과하지 못하면 종료를 막는다. plan-do 계열 스킬 frontmatter에서 등록 | claude-config `hooks/` (링크) | https://github.com/jhdevelop01/claude-config |
| `plan-audit.sh` | plan-do 체크리스트 점검. plan-guard-v2와 `/plan-check`가 호출 | 〃 | 〃 |
| `timeline-stop-hook` | Stop 훅(gstack). `settings.template.json`에서 등록 | gstack `./setup` | https://github.com/garrytan/gstack |
| `destructive-guard-hook` | PreToolUse(Bash) 훅. 위험한 명령을 막는다(gstack). `settings.template.json`에서 등록 | gstack `./setup` | https://github.com/garrytan/gstack |
| 플러그인 훅 | superpowers 1, hookify 4, ralph-loop 1, ponytail 3 | 각 플러그인 | 3.2절 |
| `check_html.py` | md↔html 짝 검사(html-publisher용) | claude-config `agent-tools/` (링크) | https://github.com/jhdevelop01/claude-config |
| `rfp_grep.sh` | 원문 추출본을 쪽·행 번호와 함께 grep(rfp-tracer용) | 〃 | 〃 |

### 4.4 설정 파일
| 파일 | 내용 | 설치 담당 |
|---|---|---|
| `CLAUDE.md` | 전역 작업 지침 | claude-config (링크) |
| `agent-teams-protocol.md` | Agent Teams 진행 규칙 | claude-config (링크) |
| `settings.json` | model opus, tui fullscreen, statusLine(command), 훅 2건(4.3절 gstack), 권한 allow 4건, 플러그인 12개 활성, 마켓플레이스 6개 | claude-config `settings.template.json`에서 생성(복사) |

## 5. MCP 서버

### 5.1 Claude Code user 범위 (5개)
| 이름 | 실행 | 설치 담당 | 원본 git |
|---|---|---|---|
| `playwright` | `npx -y @playwright/mcp@latest` (Node 20 이상) | claude-config `mcp/install-mcp.sh`. 패키지는 실행할 때 npx가 받는다 | https://github.com/microsoft/playwright-mcp |
| `prompts-chat` | 원격 http `https://prompts.chat/api/mcp` | claude-config `mcp/install-mcp.sh`. 설치물 없음 | 원격 서비스, 저장소 확인 안 됨 |
| `godot` | `npx -y @coding-solo/godot-mcp@0.1.1`, env `GODOT_PATH` | claude-config `mcp/install-mcp.sh`(godot cask가 있을 때만) | https://github.com/Coding-Solo/godot-mcp |
| `markitdown` | `~/.local/bin/markitdown-mcp` | claude-config `uv-tools.txt` + `mcp/install-mcp.sh` | https://github.com/microsoft/markitdown |
| `kimi-cu` | `/Applications/KimiCU.app/Contents/MacOS/kimi-cu mcp -s user` | 앱은 직접 설치, 등록은 claude-config `mcp/install-mcp.sh`(앱이 있을 때만) | 저장소 확인 안 됨(Moonshot AI 앱) |

### 5.2 프로젝트 범위로 쓰는 MCP (3개)
특정 프로젝트에서 `claude mcp add -s local`로 등록해 쓴다. claude-config가 설치하지 않는다.

| 이름 | 실행 | 원본 git |
|---|---|---|
| `context7` | `npx -y @upstash/context7-mcp@latest` | https://github.com/upstash/context7 |
| `github` | `npx -y @modelcontextprotocol/server-github`, env `GITHUB_PERSONAL_ACCESS_TOKEN=***` | 패키지에 저장소 기록 없음 |
| `sequential-thinking` | `npx -y @modelcontextprotocol/server-sequential-thinking` | https://github.com/modelcontextprotocol/servers |

### 5.3 계정 동기화 `data` 플러그인의 MCP (8개)
설치하지 않는다. 로그인하면 따라오고, 쓰려면 `/mcp`에서 인증한다.

| 이름 | 상태 |
|---|---|
| `atlassian`, `hex`, `amplitude`, `amplitude-eu`, `bigquery` | 인증 필요 |
| `definite` | 연결 실패(ENDPOINT_NOT_FOUND) |
| `snowflake`, `databricks` | URL 미구성 |

### 5.4 Claude Desktop 확장 (4개)
Claude Desktop 앱의 확장 메뉴에서 직접 설치한다.

| 이름 | 원본 git |
|---|---|
| Filesystem | https://github.com/modelcontextprotocol/servers |
| Word (By Anthropic) | 저장소 확인 안 됨(Anthropic) |
| PowerPoint (By Anthropic) | 저장소 확인 안 됨(Anthropic) |
| pdf-toolkit | https://github.com/Open-Document-Alliance/PDF-Tools |

### 5.5 설치만 돼 있고 등록되지 않은 MCP (2개)
`Brewfile`의 npm 줄로 전역 설치되지만 어느 클라이언트에도 등록돼 있지 않다. 쓰려면 `claude mcp add`로 등록한다.

| 이름 | 원본 git |
|---|---|
| `mcp-shrimp-task-manager` | https://github.com/cjo4m06/mcp-shrimp-task-manager |
| `omniroute` | https://github.com/cheaper-inference/OmniRoute |

## 6. 스킬·MCP·훅이 쓰는 CLI

### 6.1 Claude Code 본체
| 이름 | 이 PC | 설치 담당 | 원본 git |
|---|---|---|---|
| Claude Code | 2.1.336, native 설치(`~/.local/bin/claude`) | 직접(README 준비 단계) | 패키지 메타데이터에 없음 |
| `anthropics/tap/ant` | Claude Platform용 CLI | claude-config `Brewfile`(cask) | 저장소 확인 안 됨(https://anthropic.com) |

### 6.2 Homebrew (`Brewfile` 위쪽)
| 이름 | 쓰는 곳 | 설치 담당 | 원본 git(또는 홈페이지) |
|---|---|---|---|
| `git` | install.sh(clone) | claude-config `Brewfile` | https://git-scm.com |
| `gh` | GitHub 작업 | 〃 | https://cli.github.com |
| `jq` | plan-do 훅, install.sh | 〃 | https://jqlang.github.io/jq/ |
| `uv` | 6.3 uv 도구, markitdown MCP | 〃 | https://docs.astral.sh/uv/ |
| `node` | npx로 실행하는 MCP | 〃 (nvm을 쓰면 생략 가능 → 0절) | https://nodejs.org |
| `tmux` | 터미널 세션 | 〃 | https://github.com/tmux/tmux |
| `ffmpeg` | video-tool-research 스킬 | 〃 | https://ffmpeg.org |
| `pandoc` | 문서 변환 | 〃 | https://pandoc.org |
| `poppler` | pdftotext, pdftoppm | 〃 | https://poppler.freedesktop.org |
| `imagemagick` | 이미지 변환(`magick`) | 〃 | https://imagemagick.org |
| `oven-sh/bun/bun` | gstack | 〃 (tap `oven-sh/bun`) | https://github.com/oven-sh/bun |
| `godot` | godot MCP | 〃 (cask) | https://godotengine.org |

### 6.3 uv 도구 (`uv-tools.txt`, 8개)
| 이름 | 하는 일 | 설치 담당 | 원본 git |
|---|---|---|---|
| `agent-reach` | 웹·YouTube·GitHub 검색 CLI. agent-reach 스킬이 쓴다 | claude-config `uv-tools.txt`(릴리스 zip) | https://github.com/Panniantong/Agent-Reach |
| `graphifyy` | 폴더를 지식 그래프로(`graphify`, `graphify-mcp`). graphify 스킬이 쓴다 | 〃 | https://github.com/Graphify-Labs/graphify |
| `mineru` | PDF→Markdown 파서. mineru 스킬이 쓴다. 4.x, Python 3.12 | 〃 | https://github.com/opendatalab/MinerU |
| `markitdown-mcp` | markitdown MCP 서버 | 〃 | https://github.com/microsoft/markitdown |
| `skillspector` | 에이전트 스킬 보안 스캐너. Python 3.13 | 〃 (git 설치) | https://github.com/NVIDIA/skillspector |
| `headroom-ai` | LLM 호출 전 로그·JSON 압축. `[all]`, Python 3.13 | 〃 | https://github.com/headroomlabs-ai/headroom |
| `kimi-cli` | Kimi Code CLI 에이전트. Python 3.13 | 〃 | 확인 안 됨 |
| `yt-dlp` | 동영상 다운로더. video-tool-research 스킬이 쓴다 | 〃 | https://github.com/yt-dlp/yt-dlp |

### 6.4 npm 전역 (`Brewfile`의 npm 줄 중 스킬·MCP용)
| 이름 | 쓰는 곳 | 설치 담당 | 원본 git |
|---|---|---|---|
| `@playwright/mcp` | Playwright MCP(등록은 npx로 하므로 없어도 동작 → 0절) | claude-config `Brewfile` | https://github.com/microsoft/playwright-mcp |
| `playwright` | 브라우저 자동화 | 〃 | https://github.com/microsoft/playwright |
| `docx` | docx 스킬(.docx 생성) | 〃 | https://github.com/dolanmiu/docx |
| `pptxgenjs` | pptx 스킬(.pptx 생성) | 〃 | https://github.com/gitbrent/PptxGenJS |
| `mcp-shrimp-task-manager`, `omniroute` | 5.5절 | 〃 | 5.5절 |

## 7. 설치 위치
| 무엇 | 위치 |
|---|---|
| 이 저장소 | clone한 폴더. `~/.claude`의 링크가 이 폴더를 가리키므로 옮기거나 지우지 않는다 |
| 스킬 | `~/.claude/skills/` (보관 `~/.claude/skills_archive/`) |
| 플러그인 | `~/.claude/plugins/marketplaces/`(마켓 저장소), `~/.claude/plugins/cache/<마켓>/<플러그인>/` |
| 에이전트·커맨드·훅·보조 스크립트 | `~/.claude/agents`, `commands`, `hooks`, `agent-tools` (이 저장소로 가는 링크) |
| 설정 | `~/.claude/settings.json`, 기존 파일 백업 `~/.claude/backups/claude-config-<시각>/` |
| gstack | `~/.claude/skills/gstack`, 상태 `~/.gstack`, 브라우저 `~/Library/Caches/ms-playwright` |
| MCP 등록 | `~/.claude.json` (npx 서버는 처음 실행할 때 `~/.npm/_npx`에 받는다) |
| uv 도구 | `~/.local/share/uv/tools`, 실행 파일 `~/.local/bin` |
| brew | `/opt/homebrew` (Intel Mac은 `/usr/local`) |
| npm 전역 | PATH에서 먼저 잡히는 npm의 전역 폴더(brew node면 `/opt/homebrew/lib/node_modules`, nvm이면 Node 버전마다 따로) |

`install.sh`는 `~/.local/bin`을 PATH에 넣지 않는다. uv 도구가 "command not found"면 `uv tool update-shell` 후 터미널을 새로 연다.

## 8. 이 문서에서 다루지 않는 것
- `install.sh`가 함께 설치하지만 Claude Code 도구가 아닌 개발 환경 패키지. 목록은 `Brewfile` 아래쪽과 `pipx-tools.txt`에 있다.
  - brew: `asdf`, `coreutils`, `fvm`, `helix`, `llmfit`, `neovim`, `pipx`, `pyenv`, `rbenv`, `rename`, `sox`, `typst`, `zellij`, `zsh`, `zsh-autosuggestions`, `zsh-syntax-highlighting` (tap `alexsjones/llmfit`, `anthropics/tap`, `btwld/fvm`, `manaflow-ai/cmux`)
  - cask: `alacritty`, `cmux`, `font-fira-code`, `fvim`, `ghostty`, `kitty`, `warp`, `wezterm`
  - npm: `eslint`, `lighthouse`, `pnpm`, `prettier`, `puppeteer-core`, `typescript`, `vite`
  - pipx: `it2`, `poetry`, `poetry-add-requirements-txt`
- 앱, 에디터·브라우저 확장, 언어 런타임, Docker
- 다른 에이전트(Codex, Cursor, Gemini, Kimi)의 스킬·MCP 설정
- 프로젝트 폴더 안의 설정(프로젝트 에이전트·MCP·settings): 각 프로젝트 저장소에 둔다
