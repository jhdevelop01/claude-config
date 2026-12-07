#!/usr/bin/env bash
# 이 저장소의 Claude Code 설정을 ~/.claude 에 심볼릭 링크로 설치한다.
# 기존 파일은 ~/.claude/backups/claude-config-<시각>/ 으로 옮기고, 지우지 않는다. 재실행 안전.
#   ./install.sh            링크 + 외부 스킬 + gstack + 플러그인 + MCP
#   ./install.sh --links    링크만
set -euo pipefail
REPO="$(cd "$(dirname "$0")" && pwd)"; C="$HOME/.claude"; TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "$C/skills"
command -v jq >/dev/null || echo "경고: jq 없음 — plan-do 훅이 동작하지 않는다 (brew install jq)" >&2

link() { # link <src> <dst>
  local src=$1 dst=$2
  [ "$(readlink "$dst" 2>/dev/null)" = "$src" ] && return
  # 백업은 ~/.claude/backups 아래로: skills/ 안에 남기면 .bak 폴더도 스킬로 읽힌다
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    local b="$C/backups/claude-config-$TS/${dst#$C/}"; mkdir -p "$(dirname "$b")"; mv "$dst" "$b"
  fi
  ln -s "$src" "$dst"; echo "링크: $dst"
}

link "$REPO/CLAUDE.md"   "$C/CLAUDE.md"
for d in hooks agents commands agent-tools; do link "$REPO/$d" "$C/$d"; done
for s in "$REPO"/skills/*/; do s=${s%/}; link "$s" "$C/skills/$(basename "$s")"; done
chmod +x "$REPO"/hooks/*.sh

# settings.json: 경로를 이 PC의 $HOME 으로 바꿔 생성(링크 아님 — Claude Code가 직접 고쳐 쓰는 파일)
if [ ! -f "$C/settings.json" ] || ! cmp -s <(sed "s#__HOME__#$HOME#g" "$REPO/settings.template.json") "$C/settings.json"; then
  [ -f "$C/settings.json" ] && cp "$C/settings.json" "$C/settings.json.bak.$TS"
  sed "s#__HOME__#$HOME#g" "$REPO/settings.template.json" > "$C/settings.json"; echo "생성: settings.json"
fi

[ "${1:-}" = "--links" ] && exit 0

# 외부 스킬: 원본 저장소에서 해당 폴더만 복사(이미 있으면 건너뜀)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
while IFS=$'\t' read -r name url path; do
  [ -e "$C/skills/$name" ] && continue
  key=$(echo "$url" | md5 -q 2>/dev/null || echo "$url" | md5sum | cut -c1-32)
  [ -d "$tmp/$key" ] || git clone -q --depth 1 "$url" "$tmp/$key"
  if [ -d "$tmp/$key/$path" ]; then cp -R "$tmp/$key/$path" "$C/skills/$name"; echo "외부 스킬: $name"
  else echo "경고: $name 경로 없음 ($url/$path)" >&2; fi
done < "$REPO/external-skills.tsv"

# gstack (자체 setup이 gstack-* 스킬과 훅을 만든다)
if [ ! -d "$C/skills/gstack" ]; then
  git clone -q https://github.com/garrytan/gstack.git "$C/skills/gstack"
  (cd "$C/skills/gstack" && ./setup) || echo "경고: gstack setup 실패 — 수동 실행 필요" >&2
fi

# 플러그인 (마켓플레이스는 settings.json 의 extraKnownMarketplaces 로 등록됨)
if command -v claude >/dev/null; then
  claude plugin marketplace add anthropics/claude-plugins-official >/dev/null 2>&1 || true
  while read -r p; do [ -n "$p" ] && { claude plugin install "$p" >/dev/null 2>&1 && echo "플러그인: $p" || echo "경고: 플러그인 실패 $p" >&2; }; done < "$REPO/plugins.txt"
  bash "$REPO/mcp/install-mcp.sh"
else echo "claude 미설치: 플러그인·MCP 건너뜀"; fi
echo "완료"
