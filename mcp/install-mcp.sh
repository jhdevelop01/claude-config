#!/usr/bin/env bash
# user 범위 MCP 서버를 현재 PC 구성(2026-12-07)대로 등록한다. 재실행 안전(지우고 다시 추가).
set -euo pipefail
command -v claude >/dev/null || { echo "claude 미설치" >&2; exit 1; }

add() { local n=$1; shift; claude mcp remove "$n" -s user >/dev/null 2>&1 || true; echo "→ $n"; claude mcp add "$n" -s user "$@"; }

node_major=$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)
[ "$node_major" -ge 20 ] || echo "경고: playwright MCP는 Node 20 이상 필요(현재 ${node_major:-없음}) — 연결 실패함" >&2
add playwright -- npx -y @playwright/mcp@latest
add prompts-chat --transport http https://prompts.chat/api/mcp

if command -v godot >/dev/null; then
  add godot -e GODOT_PATH="$(command -v godot)" -- npx -y @coding-solo/godot-mcp@0.1.1
else echo "건너뜀: godot (brew install --cask godot 후 재실행)"; fi

if command -v uv >/dev/null; then
  uv tool install markitdown-mcp >/dev/null 2>&1 || true
  add markitdown -- "$HOME/.local/bin/markitdown-mcp"
else echo "건너뜀: markitdown (uv 필요)"; fi

if [ -x /Applications/KimiCU.app/Contents/MacOS/kimi-cu ]; then
  add kimi-cu -- /Applications/KimiCU.app/Contents/MacOS/kimi-cu mcp -s user
else echo "건너뜀: kimi-cu (KimiCU.app 미설치)"; fi

claude mcp list
