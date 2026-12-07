#!/bin/bash
# Stop hook (registered in the plan-do, plan-do-project, plan-do-code skill frontmatter):
# block stopping while a checklist THIS session wrote fails plan-audit.sh (open items, missing 근거, no 원문 대조 table...).
# Input fields used: transcript_path, session_id, stop_hook_active (hooks.md §Stop).
input=$(cat)
transcript=$(jq -r '.transcript_path // ""' <<<"$input")
sid=$(jq -r '.session_id // "nosession"' <<<"$input")
active=$(jq -r '.stop_hook_active // false' <<<"$input")
root="${CLAUDE_PROJECT_DIR:-$PWD}"
# Projects that adopted the __imsi/ temp-folder rule keep checklists in __imsi/plans; others keep the old path.
if [ -d "$root/__imsi" ]; then dir="$root/__imsi/plans"; else dir="$root/__ClaudeCodeCLI/plans"; fi
[ -d "$dir" ] && [ -f "$transcript" ] || exit 0

# Session isolation: only plan files this session wrote with Write/Edit. A file name that merely appears
# in hook messages or tool output (ls, grep, another session's block reason) does not count.
# shortcut: plans created only via Bash (heredoc, sed) are not seen; the plan-do skills create them with Write.
plans=$(grep -F '"tool_use"' "$transcript" | jq -rR 'fromjson? | select(.type=="assistant") | .message.content[]? | objects
  | select(.type=="tool_use" and (.name=="Write" or .name=="Edit" or .name=="MultiEdit")) | .input.file_path // empty' | sort -u)
report=""
while IFS= read -r plan; do
  case "$plan" in "$dir"/*.md) ;; *) continue ;; esac
  [ "$(dirname "$plan")" = "$dir" ] && [ -f "$plan" ] || continue
  out=$("$HOME/.claude/hooks/plan-audit.sh" "$plan") || report+="$out"$'\n\n'
done <<<"$plans"

state="${TMPDIR:-/tmp}/plan-guard-$sid.last"
[ -n "$report" ] || { rm -f "$state"; exit 0; }

# Loop guard: already continued once by this hook and nothing changed since -> let it stop.
sig=$(printf '%s' "$report" | cksum)
if [ "$active" = "true" ] && [ "$(cat "$state" 2>/dev/null)" = "$sig" ]; then
  rm -f "$state"; exit 0
fi
printf '%s' "$sig" > "$state"
jq -n --arg r "plan-do 체크리스트 점검을 통과하지 못했습니다.
${report}미완료 항목은 끝낸 뒤 '[x] ... 근거: <실제로 확인한 것>'으로 바꾸세요. 진행할 수 없으면 '[~] ... 보류: <사유>'로 바꾸고 사용자에게 보고하세요. 마지막에는 체크리스트에 '## 원문 대조' 표(R마다 한 행)를 쓰세요." '{decision:"block", reason:$r}'
