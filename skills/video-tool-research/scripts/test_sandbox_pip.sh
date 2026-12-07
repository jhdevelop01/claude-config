#!/usr/bin/env bash
# Self-check: `sandbox.sh install` must keep pip installs out of the real Python. Offline (local wheel).
#   bash test_sandbox_pip.sh <work-dir>     (work-dir is created; delete it afterwards)
set -uo pipefail
S="$(cd "$(dirname "$0")" && pwd)"; W="${1:?work dir required}"; mkdir -p "$W"; W="$(cd "$W" && pwd)"
REAL_PY="$(python3 -I -c 'import sys;print(sys.executable)')"
fail=0; check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fail=1; fi; }

# minimal wheel, no build backend or network needed
python3 -I - "$W" <<'PY'
import sys, zipfile, pathlib
w = pathlib.Path(sys.argv[1]) / "sbxprobe-0.0.1-py3-none-any.whl"
with zipfile.ZipFile(w, "w") as z:
    z.writestr("sbxprobe/__init__.py", "")
    z.writestr("sbxprobe-0.0.1.dist-info/METADATA", "Metadata-Version: 2.1\nName: sbxprobe\nVersion: 0.0.1\n")
    z.writestr("sbxprobe-0.0.1.dist-info/WHEEL", "Wheel-Version: 1.0\nGenerator: test\nRoot-Is-Purelib: true\nTag: py3-none-any\n")
    z.writestr("sbxprobe-0.0.1.dist-info/RECORD", "")
PY
WHL="$W/sbxprobe-0.0.1-py3-none-any.whl"
real_has() { "$REAL_PY" -I -c 'import sbxprobe' 2>/dev/null; }
check "precondition: probe absent from real python" '! real_has'

bash "$S/sandbox.sh" guard-start "$W/guard" >/dev/null
bash "$S/sandbox.sh" install "$W/a" "pip install --no-index '$WHL'" >/dev/null
check "pip install → sandbox venv" '[ -n "$(find "$W/a/home/.venv" -path "*site-packages/sbxprobe" -type d)" ]'
check "pip install → real python untouched" '! real_has'
bash "$S/sandbox.sh" install "$W/b" "python3 -m pip install --no-index '$WHL'" >/dev/null
check "python3 -m pip → sandbox venv" '[ -n "$(find "$W/b/home/.venv" -path "*site-packages/sbxprobe" -type d)" ]'
bash "$S/sandbox.sh" install "$W/c" "'$REAL_PY' -m pip install --no-index '$WHL'" >/dev/null
check "absolute real interpreter → refused" 'grep -q "rc=[1-9]" <(tail -1 "$W/c/results.jsonl" | python3 -I -c "import json,sys;print(\"rc=%d\"%json.load(sys.stdin)[\"rc\"])")'
check "absolute real interpreter → real python untouched" '! real_has'
check "guard lists real site-packages" 'grep -q "^pysite " "$W/guard/.guard"'
bash "$S/sandbox.sh" guard-check "$W/guard" | grep pysite && { echo "FAIL guard saw pysite change"; fail=1; } || echo "PASS guard: no pysite change"

# cleanup if a regression leaked the probe into the real python (our own mess only)
real_has && "$REAL_PY" -m pip uninstall -y sbxprobe >/dev/null 2>&1
[ $fail = 0 ] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }
