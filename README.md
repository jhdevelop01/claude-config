# claude-config

Claude Code 개인 설정(직접 만든 스킬·훅·에이전트·커맨드·CLAUDE.md·settings)을 새 PC에 재현하는 저장소.

Claude Code 도구(스킬·플러그인·에이전트·커맨드·훅·MCP·CLI) 전체와 각 도구를 무엇이 설치하는지·원본 git·중복 설치 주의는 [TOOLS.md](TOOLS.md)에 있다.

## 새 PC에서
로그인 없이 받을 수 있다(공개 저장소). Claude 로그인만 한 번 필요하다.

**1. 준비 도구** — git, jq, curl, **Node 20 이상**(npx), uv, Claude Code. 선택: godot, KimiCU.app(macOS).
- macOS (Homebrew 전제)
  ```bash
  brew install git jq node uv
  npm install -g @anthropic-ai/claude-code
  ```
- Linux 서버 (Ubuntu/Debian) — apt 기본 Node 18 은 playwright MCP가 실패하므로 NodeSource로 22를 깐다.
  ```bash
  sudo apt update && sudo apt install -y git jq curl unzip
  curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash - && sudo apt install -y nodejs
  curl -LsSf https://astral.sh/uv/install.sh | sh   # 설치 후 터미널 새로 열기
  sudo npm install -g @anthropic-ai/claude-code
  ```
  스킬이 쓰는 CLI(선택): `sudo apt install -y ffmpeg pandoc poppler-utils imagemagick tmux`

**2. Claude 로그인** — `claude` 실행 → 로그인 → `/exit`

**3. 받기 + 설치**
```bash
git clone https://github.com/jhdevelop01/claude-config.git ~/claude-config
cd ~/claude-config && ./install.sh
```
- 위치는 어디든 된다: `install.sh`는 자기가 있는 폴더를 기준으로 동작한다. 다만 프로젝트 폴더 안은 피한다. 프로젝트를 옮기거나 이름을 바꾸면 링크가 모두 끊긴다.
- **받은 폴더를 옮기거나 지우지 않는다.** `~/.claude`의 스킬·훅·CLAUDE.md가 이 폴더를 가리키는 링크라서, 폴더가 없어지면 함께 사라진다.
- 한 PC에 한 곳만 받는다. 두 곳에서 번갈아 실행하면 마지막에 실행한 폴더로 링크가 바뀐다.

**4. 확인** — Claude Code를 다시 열고 `/plan-do` 등 스킬이 보이는지, `claude mcp list`로 MCP 연결을 본다.

**Linux에서 브라우저 기능**(playwright MCP·gstack 브라우저)을 쓰려면 한 번: `sudo npx playwright install-deps chromium`

참고
- macOS는 Homebrew가 있으면 `install.sh`가 `Brewfile`로 나머지 CLI도 설치한다.
  `Brewfile` 아래쪽 "개발 환경 전체"(터미널 앱 5개, 에디터, npm 전역 등)까지 모두 설치된다.
  필요 없는 줄은 `./install.sh` 실행 전에 지운다(Claude Code 도구는 위쪽 줄만 있으면 된다).
- 설치 로그의 `경고:` 줄만 확인하면 된다. 원인을 고치고 다시 실행해도 안전하다.
- gstack은 설치 시점의 최신판을 받는다(이 PC와 일부 스킬 이름이 다를 수 있음). 업데이트는 `/gstack-upgrade`.
- 이후 바뀐 내용 반영(받은 폴더 안에서):
  ```bash
  git pull && ./install.sh
  ```
  내 스킬·훅은 링크라서 `git pull`만으로 최신이 되고, `./install.sh`는 새로 추가된 스킬·도구를 설치한다.
  이미 설치된 외부 스킬·gstack·플러그인·uv 도구는 건너뛴다(업데이트: `/gstack-upgrade`, `claude plugin update <이름>`, `uv tool upgrade --all`).
- 다른 PC에서 스킬을 고쳤다면 그 PC의 받은 폴더에서 커밋·푸시해야 이쪽에서 `git pull`로 받는다.

## 구성
| 경로 | 설치 방식 |
|---|---|
| `CLAUDE.md`, `hooks/`, `agents/`, `commands/`, `agent-tools/` | `~/.claude/` 에 심볼릭 링크 |
| `skills/<이름>` (직접 만든·관리하는 스킬 40개, agent-reach·graphify 포함) | `~/.claude/skills/<이름>` 에 하나씩 링크 |
| `settings.template.json` | `__HOME__` 을 `$HOME` 으로 바꿔 `~/.claude/settings.json` 생성(복사) |
| `external-skills.tsv` (이름·저장소·경로) | 원본 저장소에서 폴더만 복사 |
| gstack | `garrytan/gstack` clone 후 `./setup` |
| `plugins.txt` | `claude plugin install` |
| `mcp/install-mcp.sh` | user 범위 MCP 5개 등록 |
| `Brewfile` | 위: 스킬·MCP·훅이 쓰는 CLI / 아래: 개발 환경 전체(brew·cask·npm 전역) (`brew bundle`) |
| `uv-tools.txt` | agent-reach, graphify, mineru 등 파이썬 CLI (`uv tool install`) |
| `pipx-tools.txt` | it2, poetry 등 pipx로 설치한 파이썬 CLI (`pipx install`) |
| `agent-teams-protocol.md` | `~/.claude/` 에 링크 |

- 기존 파일은 `~/.claude/backups/claude-config-<시각>/` 으로 옮기고 지우지 않는다. 재실행해도 안전하다.
- 링크라서 PC에서 스킬·훅을 고치면 이 저장소가 바로 바뀐다 → `git commit`만 하면 된다.
- `settings.json`은 Claude Code가 직접 고쳐 쓰므로 링크하지 않는다. 바꿨다면
  `sed "s#$HOME#__HOME__#g" ~/.claude/settings.json > settings.template.json` 로 반영.
- 링크만 다시 걸려면 `./install.sh --links`.
- 패키지를 새로 깔았다면 `brew bundle dump --file=- --no-vscode` 출력과 `Brewfile`을 비교해 빠진 줄을 옮긴다(uv 줄은 `uv-tools.txt`로).
  `brew bundle`은 기본으로 오래된 패키지도 업그레이드한다. 설치만 하려면 `brew bundle --no-upgrade --file Brewfile`.

## 포함하지 않는 것
- 계정 동기화 항목(claude.ai 커넥터, `anthropic-skills:*`, `data` 플러그인): 로그인하면 따라온다.
- 프로젝트 폴더 안의 설정(프로젝트 `.claude/settings.local.json`, 프로젝트 MCP·훅): 각 프로젝트 저장소에 둔다.
- Claude 앱·계정에 딸린 것(내장 도구, Desktop 확장, KimiCU.app 같은 앱).
- cask가 아닌 앱(Docker Desktop, VS Code, Cursor, JetBrains 등), VS Code·Cursor 확장, pip·conda·gem 패키지, pyenv·nvm 런타임 버전.

## 직접 만든 스킬: plan-do 계열
`plan-do`, `plan-check`, `plan-do-code`, `plan-do-project` 와 훅 `hooks/plan-guard-v2.sh`, `hooks/plan-audit.sh` 가 한 세트다.
- 훅은 스킬 frontmatter에서 `$HOME/.claude/hooks/plan-guard-v2.sh` 로 등록되므로 `install.sh` 가 `hooks/` 를 링크해야 동작한다.
- 필요: bash, awk, **jq**.
- `plan-do-project` 는 `agents/planner.md`, `plan-do-code` 는 superpowers 플러그인(`plugins.txt`)을 쓴다.
- 체크리스트 위치: 프로젝트 루트의 `__imsi/plans`.
