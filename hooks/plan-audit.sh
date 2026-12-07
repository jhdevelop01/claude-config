#!/bin/bash
# plan-audit: check that a plan-do checklist was processed completely and with evidence.
# Usage: plan-audit.sh <checklist.md>   exit 0 = pass, 1 = issues, 2 = no file.
# Used by plan-guard-v2.sh (Stop hook), plan-do step 5 and /plan-check.
# Rules: no "- [ ]"; every "- [x]" has "근거: <text>"; every "- [~]" has "보류: <text>";
# a "원문:" request exists; every R<n> line quotes the request ('원문: "..."' found in it) or says (암묵);
# a "최종" item exists; a "## 원문 대조" table has a row for every R<n>. Lines inside ``` fences are skipped.
# shortcut: quotes must use ASCII double quotes and match the request byte-for-byte; upgrade if typographic quotes show up.
f="$1"
[ -f "$f" ] || { echo "파일 없음: $f"; exit 2; }
awk -v file="$f" '
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function after(s, key,   i) { i = index(s, key); return i ? trim(substr(s, i + length(key))) : "" }
function issue(where, msg) { issues[++n] = where "\t" msg }
/^[ \t]*```/ { fence = !fence; next }
fence { next }
# the request: "원문: ..." line plus following "> ..." lines
in_req && /^>/ { line = $0; sub(/^> ?/, "", line); req = req " " line; next }
{ in_req = 0 }
/^원문:/ { have_req = 1; in_req = 1; req = after($0, "원문:"); next }
/^##+ .*원문 대조/ { in_table = 1; have_table = 1; next }
/^#/ { in_table = 0 }
in_table && /^\|/ {
  split($0, cell, "|"); c = trim(cell[2])
  if (match(c, /^R[0-9]+/)) rows[substr(c, 1, RLENGTH)] = 1
  next
}
/^[ \t]*- \[[ xX~]\]/ {
  total++
  box = $0; sub(/^[ \t]*- \[/, "", box); state = substr(box, 1, 1); text = trim(substr(box, 3))
  where = "L" NR
  if (state == " ") { open++; issue(where, "미완료: " text) }
  else if (state == "~") { deferred++; if (after(text, "보류:") == "") issue(where, "보류 사유 없음: " text) }
  else { done++; if (after(text, "근거:") == "") issue(where, "근거 없음: " text) }
  if (text ~ /^최종/) have_final = 1
  if (match(text, /^R[0-9]+/)) {
    id = substr(text, 1, RLENGTH); ids[++nr] = id
    q = after(text, "원문:")
    if (q == "") { if (index(text, "(암묵)") == 0) issue(where, id " 원문 인용 또는 (암묵) 표시 없음") }
    else if (substr(q, 1, 1) != "\"" || (e = index(substr(q, 2), "\"")) < 2) issue(where, id " 원문 인용 형식 오류(\"...\")")
    else if (index(req, substr(q, 2, e - 1)) == 0) issue(where, id " 인용이 원문에 없음: " substr(q, 2, e - 1))
  }
}
END {
  if (!have_req) issue("--", "원문: 줄 없음")
  if (!have_final) issue("--", "최종 항목 없음")
  if (!have_table) issue("--", "## 원문 대조 표 없음")
  else for (i = 1; i <= nr; i++) if (!(ids[i] in rows)) issue("--", "원문 대조 표에 " ids[i] " 행 없음")
  printf "점검: %s\nR %d개 · 체크 항목 %d개 (완료 %d · 보류 %d · 미완료 %d)\n", file, nr, total, done, deferred, open
  if (n == 0) { print "문제 없음"; exit 0 }
  printf "문제 %d건\n", n
  for (i = 1; i <= n; i++) { split(issues[i], p, "\t"); printf "  %s  %s\n", p[1], p[2] }
  exit 1
}' "$f"
