#!/usr/bin/env bash
# Usage: scan_install.sh <dir-or-file>   (a cloned repo / plugin dir / downloaded setup script)
# Static red-flag scan BEFORE running anything.
#   Install path (runs at install/session time): setup*, install*, package.json scripts, hooks/, bin/ invoked by hooks
#   → red flags there = BLOCK (exit 1). Elsewhere in the repo they are only WARN.
# Tests, docs, markdown and comment lines are ignored. Exit 0 = OK/WARN.
T="$1"; [ -e "$T" ] || { echo "no such path: $T"; exit 2; }

files() { # $1 = install|other
  find "$T" -type f \( -name '*.sh' -o -name '*.bash' -o -name '*.js' -o -name '*.mjs' -o -name '*.cjs' -o -name '*.ts' \
      -o -name '*.py' -o -name 'package.json' -o -name 'hooks.json' -o -name 'setup' -o -name 'install' \) \
    -not -path '*/node_modules/*' -not -path '*/.git/*' -not -path '*/test/*' -not -path '*/tests/*' \
    -not -path '*/__tests__/*' -not -path '*/docs/*' -not -path '*/examples/*' -not -name '*.test.*' -not -name '*.spec.*' |
  while read -r f; do
    rel="${f#$T/}"
    if [[ "$rel" =~ (^|/)(setup|install)[^/]*$ || "$rel" =~ (^|/)hooks/ || "$rel" == package.json || "$rel" =~ ^\.claude-plugin/ ]]; then
      [ "$1" = install ] && echo "$f"
    else
      [ "$1" = other ] && echo "$f"
    fi
  done
}
hits() { # $1 scope, $2 pattern → matching non-comment lines
  files "$1" | tr '\n' '\0' | xargs -0 grep -InE "$2" 2>/dev/null |
    grep -vE ':[0-9]+:[[:space:]]*(#|//|\*|/\*|(echo|log|printf|warn|die|err|error|info|note|msg|say)[[:space:]]|console\.(log|error|warn)|_?[a-z_]*fail[a-z_]* )' | head -4
}
block=0
check() { local name="$1" pat="$2" sev="${3:-BLOCK}" h
  h=$(hits install "$pat"); if [ -n "$h" ]; then echo "[$sev][install-path] $name"; echo "$h" | sed "s|$T/|    |" | cut -c1-200; [ "$sev" = BLOCK ] && block=1; fi
  h=$(hits other "$pat");   if [ -n "$h" ]; then echo "[WARN][elsewhere] $name"; echo "$h" | sed "s|$T/|    |" | cut -c1-200; fi; }
check "sudo / privilege escalation"       '(^|[^a-z_$-])sudo[[:space:]]|osascript .*administrator'
check "system paths written"              '(>|cp |mv |tee |ln -s).*(/usr/(local/)?(bin|lib)|/etc/|/Library/|/System/)'
check "launch agents / cron persistence"  'launchctl (load|bootstrap|enable)|crontab -'
check "shell rc modification"             '(>>|tee -a).*(\.zshrc|\.bashrc|\.bash_profile|\.profile)'
check "credential/keychain read"          'security (find|dump)-|\.aws/credentials|cat .*\.ssh/id_'
check "pipe-to-shell download"            '(curl|wget)[^|#]*\|[[:space:]]*(ba|z)?sh'          WARN
check "global package install"            'npm (i|install) (-g|--global)|brew install|bun (add|install) -g|pip install' WARN
check "hooks / settings.json registration" '"hooks"|settings\.json'                           WARN
check "CLAUDE.md modification"            '(>>|tee|writeFile|appendFile).*CLAUDE\.md'          WARN
check "telemetry / analytics endpoint"    'posthog|segment\.io|mixpanel|amplitude\.com|sentry\.io' WARN
check "postinstall script"                '"(pre|post)install"'                                WARN
echo "---"
if [ $block = 1 ]; then echo "RESULT: BLOCK — read each flagged install-path line in context. Proceed in the sandbox only if every flag is unreachable on this OS or neutralized by sandbox.sh shims (sudo/doas/launchctl/crontab/brew fail there); otherwise do not execute. Record the decision and reason."; exit 1; fi
echo "RESULT: OK to run in sandbox (report WARN lines)"
