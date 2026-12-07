# claude-config

Claude Code 개인 설정(직접 만든 스킬·훅·에이전트·커맨드·CLAUDE.md·settings)을 새 PC에 재현하는 저장소.

## 새 PC에서
```bash
gh auth login
git clone https://github.com/jhdevelop01/claude-config.git ~/Projects/claude-config
~/Projects/claude-config/install.sh
```
전제: git, jq, curl, **Node 20 이상**(npx), uv, Claude Code. 선택: godot, KimiCU.app(macOS).
- 저장소가 비공개라 clone 전에 `gh auth login` 이 필요하다.
- macOS: Homebrew가 있으면 `Brewfile` 로 나머지 CLI를 설치한다.
- Linux 서버: brew 대신 직접 설치한다. 예) Ubuntu
  `sudo apt-get install -y git jq curl ffmpeg pandoc poppler-utils imagemagick tmux` ,
  Node 20+ 는 NodeSource·nvm 으로(apt 기본 Node 18 은 playwright MCP가 실패),
  uv 는 `curl -LsSf https://astral.sh/uv/install.sh | sh` .
  playwright MCP·gstack 브라우저를 쓰려면 Chromium 시스템 라이브러리가 필요하다: `sudo npx playwright install-deps chromium`.
- gstack은 설치 시점의 최신판을 받는다(이 PC와 일부 스킬 이름이 다를 수 있음). 업데이트는 `/gstack-upgrade`.
- 설치 로그의 `경고:` 줄만 확인하면 된다. 다시 실행해도 안전하다.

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
| `Brewfile` | 스킬·MCP·훅이 쓰는 CLI (`brew bundle`) |
| `uv-tools.txt` | agent-reach, graphify, mineru 등 파이썬 CLI (`uv tool install`) |
| `agent-teams-protocol.md` | `~/.claude/` 에 링크 |

- 기존 파일은 `~/.claude/backups/claude-config-<시각>/` 으로 옮기고 지우지 않는다. 재실행해도 안전하다.
- 링크라서 PC에서 스킬·훅을 고치면 이 저장소가 바로 바뀐다 → `git commit`만 하면 된다.
- `settings.json`은 Claude Code가 직접 고쳐 쓰므로 링크하지 않는다. 바꿨다면
  `sed "s#$HOME#__HOME__#g" ~/.claude/settings.json > settings.template.json` 로 반영.
- 링크만 다시 걸려면 `./install.sh --links`.

## 포함하지 않는 것
- 계정 동기화 항목(claude.ai 커넥터, `anthropic-skills:*`, `data` 플러그인): 로그인하면 따라온다.
- 프로젝트 폴더 안의 설정(프로젝트 `.claude/settings.local.json`, 프로젝트 MCP·훅): 각 프로젝트 저장소에 둔다.
- Claude 앱·계정에 딸린 것(내장 도구, Desktop 확장, KimiCU.app 같은 앱).

## 직접 만든 스킬: plan-do 계열
`plan-do`, `plan-check`, `plan-do-code`, `plan-do-project` 와 훅 `hooks/plan-guard-v2.sh`, `hooks/plan-audit.sh` 가 한 세트다.
- 훅은 스킬 frontmatter에서 `$HOME/.claude/hooks/plan-guard-v2.sh` 로 등록되므로 `install.sh` 가 `hooks/` 를 링크해야 동작한다.
- 필요: bash, awk, **jq**.
- `plan-do-project` 는 `agents/planner.md`, `plan-do-code` 는 superpowers 플러그인(`plugins.txt`)을 쓴다.
- 체크리스트 위치: 프로젝트 루트의 `__imsi/plans` 또는 `__ClaudeCodeCLI/plans`.
