#!/usr/bin/env bash
# Isolated real-environment verification. The user's real ~/.claude is never written by install steps.
#
#   sandbox.sh install <SBX> "<shell install command>"
#       Runs the command with HOME=<SBX>/home and CLAUDE_CONFIG_DIR=<SBX>/home/.claude, cwd <SBX>/proj,
#       a sandbox venv (<SBX>/home/.venv) first on PATH and PIP_REQUIRE_VIRTUALENV=1 (self-check: test_sandbox_pip.sh).
#       Translate slash commands first: "/plugin marketplace add X" → "claude plugin marketplace add X",
#       "/plugin install P@M" → "claude plugin install P@M".
#       Records exit code, seconds, files created, size → <SBX>/install.log, appends to <SBX>/results.jsonl.
#
#   sandbox.sh run <SBX> <label> <with|without> <prompt-file> [model=haiku] [budget_usd=0.30]
#       Headless `claude -p` in <SBX>/proj. For "with": every sandbox plugin via --plugin-dir (session-only)
#       and every sandbox skill copied into <SBX>/proj/.claude/skills. Two modes:
#         real-home  (default) user's REAL login + REAL config → exposes conflicts with what the user has.
#                    REFUSED when a sandbox plugin ships hooks or MCP servers: those execute code in the real
#                    HOME (a claude-mem hook once created ~/.claude-mem this way).
#         isolated   HOME/CLAUDE_CONFIG_DIR = <SBX>/home, shims on PATH. Used automatically when the plugin
#                    is executable AND CLAUDE_CODE_OAUTH_TOKEN or ANTHROPIC_API_KEY is set (user creates the
#                    token with `claude setup-token`); force with SBX_ISOLATE=1. Without a token → SKIPPED.
#       Extra tools: export SBX_ALLOWED_TOOLS="Bash(git *) Bash(gh *)" etc. Appends cost/turns/time/result.
#
#   sandbox.sh guard-start <dir> | guard-check <dir>
#       Fingerprint the real environment: key ~/.claude files, skill/agent names, ~/.claude/plugins/data,
#       entries under ~/.claude/projects ~/.npm/_logs ~/.cache ~/.config ~/.local/share ~/Library/Application Support,
#       ~/.claude.json mcpServers keys
#       names, and the names of every top-level entry in ~. Any new/changed entry → GUARD FAIL (exit 1).
set -uo pipefail
cmd="$1"; shift
GUARD_FILES=(~/.claude/settings.json ~/.claude/plugins/installed_plugins.json ~/.claude/plugins/known_marketplaces.json ~/.claude/CLAUDE.md ~/.zshrc ~/.zprofile ~/.bashrc ~/.profile)
fp() {
  for f in "${GUARD_FILES[@]}"; do [ -f "$f" ] && echo "file $f $(shasum "$f" | cut -c1-12)"; done
  ls ~/.claude/skills ~/.claude/agents 2>/dev/null | sed 's/^/skill-or-agent /'
  ls -A ~/.claude/plugins/data 2>/dev/null | sed 's/^/plugin-data /'
  ls -A ~ | sed 's/^/home /'
  # second level where runs left traces before (projects/<dir>, npm debug logs) or tools usually write
  for d in ~/.claude/projects ~/.npm/_logs ~/.cache ~/.config ~/.local/share "$HOME/Library/Application Support"; do
    ls -A "$d" 2>/dev/null | sed "s|^|sub ${d#$HOME/} |"; done
  python3 -I -c "import json,os;print('mcp', sorted(json.load(open(os.path.expanduser('~/.claude.json'))).get('mcpServers',{})))" 2>/dev/null
  # real Python packages: a sandboxed `pip install` once landed in pyenv site-packages unseen
  for d in $(python3 -I -c "import site;print(*site.getsitepackages(),site.getusersitepackages())" 2>/dev/null); do
    ls -A "$d" 2>/dev/null | sed "s|^|pysite $d |"; done
  ls ~/Library/LaunchAgents 2>/dev/null | sed 's/^/launchagent /'
  { crontab -l 2>/dev/null || true; } | shasum | sed 's/^/crontab /'
  return 0
}
executable_plugins() { # plugins that run code on their own: hooks or MCP servers
  find "$1/home/.claude/plugins/cache" -path '*/.claude-plugin/plugin.json' 2>/dev/null | while read -r pj; do
    d="$(dirname "$(dirname "$pj")")"
    if [ -f "$d/hooks/hooks.json" ] || [ -f "$d/.mcp.json" ] || grep -qE '"(hooks|mcpServers)"' "$pj"; then echo "$d"; fi
  done
}

case "$cmd" in
guard-start)
  D="${1:?guard dir required}"; mkdir -p "$D" && { fp > "$D/.guard"; [ -s "$D/.guard" ]; } || { echo "GUARD-START FAILED"; exit 1; }
  echo "guard saved ($(wc -l < "$D/.guard" | tr -d ' ') entries)";;
guard-check)
  D="${1:?guard dir required}"; [ -s "$D/.guard" ] || { echo "GUARD FAIL: no baseline at $D/.guard (guard-start never ran)"; exit 1; }
  if diff <(fp) "$D/.guard" >/dev/null; then echo "GUARD OK: real environment unchanged"
  else echo "GUARD FAIL: real environment changed ('<' = now, '>' = baseline). Do NOT delete anything; report these paths to the user:"
       diff <(fp) "$D/.guard" | grep '^[<>]'; exit 1; fi;;

install)
  SBX="$1"; INSTALL="$2"; mkdir -p "$SBX/home" "$SBX/proj" "$SBX/shim"
  SBX="$(cd "$SBX" && pwd)"   # absolute: a relative HOME breaks after the cd below (installs landed in proj/<SBX>/home)
  (cd "$SBX/proj" && git init -q 2>/dev/null)
  # shims: privileged / persistent / system-wide commands fail inside the sandbox and are logged
  for c in sudo doas launchctl crontab brew apt-get dnf osascript; do
    printf '#!/bin/sh\necho "SANDBOX-BLOCKED: %s $*" >> "%s/blocked.log"\necho "sandbox: %s blocked" >&2\nexit 1\n' "$c" "$SBX" "$c" > "$SBX/shim/$c"
    chmod +x "$SBX/shim/$c"; done
  # Python: sandbox venv first on PATH (pip/python3 resolve there); pip refuses any non-venv interpreter
  [ -x "$SBX/home/.venv/bin/python" ] || python3 -m venv "$SBX/home/.venv" || { echo "INSTALL ABORTED: sandbox venv creation failed"; exit 1; }
  before=$(mktemp); find "$SBX/home" -type f | sort > "$before"
  t0=$(date +%s)
  mkdir -p "$SBX/tmp"
  ( export HOME="$SBX/home" CLAUDE_CONFIG_DIR="$SBX/home/.claude" npm_config_cache="$SBX/home/.npm" TMPDIR="$SBX/tmp" \
           npm_config_prefix="$SBX/home/.npm-global" VIRTUAL_ENV="$SBX/home/.venv" PIP_REQUIRE_VIRTUALENV=1 \
           PYTHONUSERBASE="$SBX/home/.local" PATH="$SBX/shim:$SBX/home/.venv/bin:$SBX/home/.npm-global/bin:$SBX/home/.local/bin:$PATH"
    cd "$SBX/proj" && bash -c "$INSTALL" ) > "$SBX/install.log" 2>&1 < /dev/null
  rc=$?; dt=$(( $(date +%s) - t0 ))
  newf=$(find "$SBX/home" -type f | sort | comm -13 "$before" - | grep -v '/\.npm/' | wc -l | tr -d ' ')
  size=$(du -sh "$SBX/home" 2>/dev/null | cut -f1)
  tail -15 "$SBX/install.log"
  echo "INSTALL rc=$rc seconds=$dt new_files=$newf home_size=$size"
  [ -s "$SBX/blocked.log" ] && { echo "BLOCKED CALLS (install wanted these; they did NOT run):"; sort -u "$SBX/blocked.log" | sed 's/^/  /'; }
  echo "TOUCHED (where a real install would write):"
  find "$SBX/home" -type f -newer "$before" -not -path '*/.npm/*' -not -path '*/.npm-global/lib/*' -not -path '*/.git/*' \
    -not -path '*/node_modules/*' -not -path '*/.cache/*' -not -path '*/.bun/install/*' | sed "s|$SBX/home|~|" |
    awk -F/ '{n=(NF>4?4:NF); s=$1; for(i=2;i<=n;i++) s=s"/"$i; print s}' | sort | uniq -c | sort -rn | head -12
  python3 -I -c "import json,sys;print(json.dumps({'step':'install','cmd':sys.argv[1],'rc':int(sys.argv[2]),'seconds':int(sys.argv[3]),'new_files':int(sys.argv[4]),'size':sys.argv[5]},ensure_ascii=False))" \
    "$INSTALL" "$rc" "$dt" "$newf" "$size" >> "$SBX/results.jsonl"
  rm -f "$before";;

run)
  SBX="$1"; LABEL="$2"; MODE="$3"; PROMPT="$4"; MODEL="${5:-haiku}"; BUDGET="${6:-0.30}"
  SBX="$(cd "$SBX" && pwd)"; PROMPT="$(cd "$(dirname "$PROMPT")" && pwd)/$(basename "$PROMPT")"
  args=(-p "$(cat "$PROMPT")" --model "$MODEL" --max-budget-usd "$BUDGET" --no-session-persistence
        --output-format json --permission-mode acceptEdits)
  # one quoted arg: claude splits it itself and keeps "Bash(git *)" whole; unquoted bash splitting broke it
  [ -n "${SBX_ALLOWED_TOOLS:-}" ] && args+=(--allowedTools "$SBX_ALLOWED_TOOLS")
  rm -rf "$SBX/proj/.claude/skills"
  ISO="${SBX_ISOLATE:-0}"
  if [ "$MODE" = with ]; then
    EXE=$(executable_plugins "$SBX")
    if [ -n "$EXE" ] && [ "$ISO" != 1 ]; then
      if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}${ANTHROPIC_API_KEY:-}" ]; then ISO=1
      else
        names=$(echo "$EXE" | while read -r d; do python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('name','?'))" "$d/.claude-plugin/plugin.json"; done | sort -u | tr '\n' ' ')
        msg="SKIPPED: plugin runs hooks/MCP servers (${names% }) —real-home run refused; isolated run needs CLAUDE_CODE_OAUTH_TOKEN (user: claude setup-token)"
        echo "$msg"
        python3 -I -c "import json,sys;print(json.dumps({'step':'run','label':sys.argv[1],'mode':'with','skipped':sys.argv[2]}))" "$LABEL" "$msg" >> "$SBX/results.jsonl"
        exit 3
      fi
    fi
    while IFS= read -r pj; do args+=(--plugin-dir "$(dirname "$(dirname "$pj")")"); done \
      < <(find "$SBX/home/.claude/plugins/cache" -path '*/.claude-plugin/plugin.json' 2>/dev/null)
    for d in "$SBX/home/.claude/skills" "$SBX/home/.agents/skills"; do
      [ -d "$d" ] && mkdir -p "$SBX/proj/.claude/skills" && cp -RL "$d"/. "$SBX/proj/.claude/skills/"; done
  fi
  t0=$(date +%s)
  if [ "$ISO" = 1 ]; then
    out=$(cd "$SBX/proj" && HOME="$SBX/home" CLAUDE_CONFIG_DIR="$SBX/home/.claude" PIP_REQUIRE_VIRTUALENV=1 \
          PYTHONUSERBASE="$SBX/home/.local" PATH="$SBX/shim:$SBX/home/.venv/bin:$PATH" \
          claude "${args[@]}" 2>&1 < /dev/null)
  else
    pd_before=$(ls -A ~/.claude/plugins/data 2>/dev/null)
    # claude names this dir from the NFC path, each non-alnum CHARACTER → '-'; macOS paths can be NFD and sed (LC_CTYPE=C) works per byte, so 한글 paths never matched
    pj=~/.claude/projects/$(python3 -I -c "import re,sys,unicodedata as u;print(re.sub(r'[^A-Za-z0-9]','-',u.normalize('NFC',sys.argv[1])))" "$(cd "$SBX/proj" && pwd -P)")
    pj_existed=$([ -d "$pj" ] && echo 1 || echo 0)
    # --strict-mcp-config: do not start the user's own MCP servers (npx playwright etc. wrote npm logs and skewed A/B)
    out=$(cd "$SBX/proj" && claude "${args[@]}" --strict-mcp-config 2>&1 < /dev/null)
    # --plugin-dir creates empty ~/.claude/plugins/data/<name>-inline; remove only new EMPTY ones (rmdir fails otherwise)
    for n in $(comm -13 <(echo "$pd_before") <(ls -A ~/.claude/plugins/data 2>/dev/null)); do
      rmdir ~/.claude/plugins/data/"$n" 2>/dev/null || echo "WARN: new non-empty ~/.claude/plugins/data/$n left in place"; done
    # claude also creates $pj/memory; remove it only if it is new and empty
    if [ "$pj_existed" = 0 ] && [ -d "$pj" ]; then
      rmdir "$pj/memory" "$pj" 2>/dev/null || echo "WARN: new non-empty $pj left in place"; fi
  fi
  dt=$(( $(date +%s) - t0 ))
  rm -rf "$SBX/proj/.claude/skills"   # copied skill bundles can be GBs (e.g. browser binaries)
  python3 -I - "$LABEL" "$MODE" "$MODEL" "$dt" "$out" "$ISO" <<'PY' | tee -a "$SBX/results.jsonl"
import json, sys
label, mode, model, dt, out, iso = sys.argv[1:7]
try:
    d = json.loads(out[out.index('{'):])
except ValueError:
    d = {"is_error": True, "result": out[-800:]}
u = d.get("usage") or {}
print(json.dumps({"step": "run", "label": label, "mode": mode, "env": "isolated" if iso == "1" else "real-home",
    "model": model, "seconds": int(dt),
    "is_error": d.get("is_error"), "num_turns": d.get("num_turns"), "cost_usd": d.get("total_cost_usd"),
    "input_tokens": u.get("input_tokens"), "output_tokens": u.get("output_tokens"),
    "cache_read": u.get("cache_read_input_tokens"), "result": (d.get("result") or "")[:1500]}, ensure_ascii=False))
PY
  ;;
*) sed -n '2,20p' "$0"; exit 2;;
esac
