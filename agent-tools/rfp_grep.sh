#!/usr/bin/env bash
# 원문 텍스트 추출본을 쪽 번호와 함께 검색한다.
# 사용: rfp_grep.sh [-i] <추출본.txt> '<ERE 정규식>'
# 출력: p.<쪽> L<행>: <내용>
#   쪽 = 그 줄까지 나온 폼피드(\f) 수 + 1 (pdftotext는 쪽이 끝날 때 \f를 넣어 다음 쪽 첫 줄 앞에 붙는다)
#   행 = 추출본 파일의 행 번호 (Read의 offset으로 그대로 쓸 수 있다)
# 종료 코드: 0 일치 있음, 1 일치 없음, 2 사용법·파일 오류
set -uo pipefail

flag=""
if [ "${1:-}" = "-i" ]; then flag="-i"; shift; fi
if [ $# -ne 2 ]; then
  echo "사용: rfp_grep.sh [-i] <추출본.txt> '<ERE 정규식>'" >&2
  exit 2
fi
file=$1; pat=$2
if [ ! -f "$file" ]; then echo "파일 없음: $file" >&2; exit 2; fi

# 폼피드가 없으면 모든 줄이 p.1로 나오므로 쪽 번호를 믿을 수 없다.
if ! grep -q $'\f' "$file"; then
  echo "경고: 추출본에 폼피드가 없어 쪽 번호를 믿을 수 없음 (모두 p.1로 나옴)" >&2
fi

# -a: 폼피드 때문에 바이너리로 판정되는 것을 막는다.
grep -a -n -E $flag -e "$pat" "$file" | awk '
  NR == FNR { pg += gsub(/\f/, "&"); page[FNR] = pg + 1; next }
  {
    i = index($0, ":"); ln = substr($0, 1, i - 1); txt = substr($0, i + 1)
    gsub(/\f/, "", txt)
    printf "p.%d L%d: %s\n", page[ln], ln, txt
  }' "$file" -
rc=${PIPESTATUS[0]}
if [ "$rc" -eq 1 ]; then echo "(일치 없음: $pat)" >&2; fi
exit "$rc"
