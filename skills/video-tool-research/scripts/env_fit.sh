#!/usr/bin/env bash
# Usage: env_fit.sh  → snapshot of the user's REAL environment (read-only) to judge prerequisites and overlaps
v() { printf '%-10s ' "$1"; shift; "$@" 2>/dev/null | head -1 || echo "missing"; }
echo "## runtimes"
v claude  claude --version
v node    node -v
v npm     npm -v
v python3 python3 --version
v git     git --version
v gh      gh --version
v bun     bun --version
v uv      uv --version
v docker  sh -c 'docker info >/dev/null 2>&1 && echo running || (command -v docker >/dev/null && echo "installed, daemon off" || echo missing)'
echo "os        $(sw_vers -productVersion 2>/dev/null || uname -sr) $(uname -m)"
echo "## installed plugins"
python3 -I -c "import json,os;d=json.load(open(os.path.expanduser('~/.claude/plugins/installed_plugins.json')));print('\n'.join(d.get('plugins',d)))" 2>/dev/null || echo "(none)"
echo "## user skills (~/.claude/skills)"
ls ~/.claude/skills 2>/dev/null | tr '\n' ' '; echo
echo "## user agents (~/.claude/agents)"
ls ~/.claude/agents 2>/dev/null | sed 's/\.md$//' | tr '\n' ' '; echo
echo "## project skills/agents (cwd)"
ls .claude/skills .claude/agents 2>/dev/null | tr '\n' ' '; echo
echo "## user MCP servers"
claude mcp list 2>/dev/null | head -30
