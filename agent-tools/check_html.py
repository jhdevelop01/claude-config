#!/usr/bin/env python3
"""md에서 만든 자기완결 html이 md와 짝이 맞는지 검사한다.

사용: python3 check_html.py <md> <html> [--ids '<정규식>']... [--width 360]
      python3 check_html.py --self-test

검사 항목
  1. 파싱 오류   : 짝이 맞지 않는 태그, 닫히지 않은 태그
  2. 외부 리소스 : src·srcset·poster·<link href>·CSS url()/@import 가운데 data: 와 # 이 아닌 것
  3. 360px 넘침  : headless Chrome의 iframe 폭으로 잰다. 표·코드처럼 스스로 스크롤되는 영역 안은 세지 않는다
  4. ID 짝       : --ids 정규식마다 md와 html 본문의 ID 집합이 같은지. --ids가 없으면 생략으로 보고한다
                   \\b를 쓸 때는 정규식 앞에 (?a)를 붙인다. 안 붙이면 "IF-01은"처럼 한글 조사가 붙은 ID를 놓친다
  5. 제목 수     : md 제목 수(코드 블록 안과 "목차" 제목 제외) = html h1~h6 수(<nav> 안 제외)

종료 코드: 0 전부 통과, 1 FAIL 있음, 2 FAIL은 없지만 검사 불가·생략 항목 있음
"""
import argparse
import html
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
from html.parser import HTMLParser

VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}
# 닫는 태그를 생략해도 되는 요소. 이것들이 안 닫힌 것은 오류로 세지 않는다.
OPTIONAL_END = {"p", "li", "dt", "dd", "tr", "td", "th", "thead", "tbody", "tfoot", "option", "optgroup",
                "colgroup", "caption", "rp", "rt", "html", "head", "body"}
# 글자 사이에 끼는 요소. 이 밖의 태그 경계에는 공백을 넣어 옆 칸의 글자와 ID가 붙지 않게 한다.
INLINE = {"a", "b", "i", "em", "strong", "code", "span", "mark", "sup", "sub", "small", "u", "s", "abbr",
          "kbd", "var", "q", "cite", "time", "del", "ins"}
HEADINGS = {"h1", "h2", "h3", "h4", "h5", "h6"}
CSS_EXT = re.compile(r"""@import\b[^;]*|url\(\s*['"]?(?!data:|#)[^'")\s]+""", re.I)


def local(v):
    v = (v or "").strip()
    return not v or v.startswith(("data:", "#")) or v == "about:blank"


class Scan(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack, self.errors, self.external, self.text = [], [], [], []
        self.headings = self.nav = 0
        self.raw = None  # script/style/title 안에 있을 때 그 태그 이름

    def attrs(self, tag, attrs):
        line = self.getpos()[0]
        for k, v in attrs:
            if k in ("src", "srcset", "poster") or (k == "data" and tag == "object") \
                    or (k in ("href", "xlink:href") and tag in ("link", "use", "image")):
                # shortcut: <link rel=canonical> 같은 비로딩 링크도 잡는다, 그런 문서가 생기면 rel로 거른다
                if not local(v):
                    self.external.append(f"L{line} <{tag} {k}={v!r}>")
            elif k == "style":
                self.css(v or "", line)

    def css(self, text, line):
        for m in CSS_EXT.finditer(text):
            self.external.append(f"L{line} CSS {m.group(0)[:80]}")

    def handle_starttag(self, tag, attrs):
        self.attrs(tag, attrs)
        if tag not in INLINE:
            self.text.append(" ")
        if tag in VOID:
            return
        if tag == "nav":
            self.nav += 1
        if tag in HEADINGS and not self.nav:
            self.headings += 1
        if tag in ("script", "style", "title"):
            self.raw = tag
        self.stack.append((tag, self.getpos()[0]))

    def handle_startendtag(self, tag, attrs):
        self.attrs(tag, attrs)

    def handle_endtag(self, tag):
        if tag not in INLINE:
            self.text.append(" ")
        if tag in VOID:
            return
        if tag == self.raw:
            self.raw = None
        line = self.getpos()[0]
        idx = next((i for i in range(len(self.stack) - 1, -1, -1) if self.stack[i][0] == tag), None)
        if idx is None:
            self.errors.append(f"L{line} 여는 태그 없는 </{tag}>")
            return
        for t, l in self.stack[idx + 1:]:
            if t not in OPTIONAL_END:
                self.errors.append(f"L{l} <{t}>가 닫히지 않음 (L{line}의 </{tag}>에서 발견)")
        if tag == "nav":
            self.nav -= 1
        del self.stack[idx:]

    def handle_data(self, data):
        if self.raw == "style":
            self.css(data, self.getpos()[0])
        elif self.raw is None:
            self.text.append(data)

    def finish(self):
        self.close()
        for t, l in self.stack:
            if t not in OPTIONAL_END:
                self.errors.append(f"L{l} <{t}>가 문서 끝까지 닫히지 않음")
        return self


def scan_html(text):
    s = Scan()
    s.feed(text)
    return s.finish()


def md_headings(md):
    """코드 블록 밖의 ATX 제목 수. "목차" 제목은 html에서 nav로 바뀌므로 뺀다."""
    n, fenced = 0, False
    for ln in md.split("\n"):
        if ln.lstrip().startswith(("```", "~~~")):
            fenced = not fenced
            continue
        m = None if fenced else re.match(r"#{1,6}\s+(.*?)\s*#*\s*$", ln)
        if m and m.group(1).strip() != "목차":
            n += 1
    return n  # shortcut: ===/--- 밑줄 제목(setext)은 세지 않는다, 그런 md가 생기면 추가


def id_sets(patterns, md, html_text):
    a, b = set(), set()
    for p in patterns:
        rx = re.compile(p)
        a |= {m.group(0) for m in rx.finditer(md)}
        b |= {m.group(0) for m in rx.finditer(html_text)}
    return a, b


def find_chrome():
    cands = [os.environ.get("CHROME"),
             "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
             "/Applications/Chromium.app/Contents/MacOS/Chromium",
             shutil.which("google-chrome"), shutil.which("chromium"), shutil.which("chromium-browser")]
    return next((c for c in cands if c and os.path.exists(c)), None)


MEASURE_JS = r"""
function measure(f) {
  const d = f.contentDocument, w = f.clientWidth, bad = [];
  // 스스로 가로 스크롤되거나 잘리는 조상(표·코드 영역) 안에 있으면 넘침으로 세지 않는다
  const contained = e => {
    for (let p = e.parentElement; p && p !== d.body && p !== d.documentElement; p = p.parentElement)
      if (getComputedStyle(p).overflowX !== 'visible') return true;
    return false;
  };
  for (const e of d.body.querySelectorAll('*')) {
    const r = e.getBoundingClientRect();
    if (r.width && r.right > w + 1 && !contained(e)) {
      const cls = typeof e.className === 'string' && e.className.trim() ? '.' + e.className.trim().split(/\s+/).join('.') : '';
      bad.push(e.tagName.toLowerCase() + (e.id ? '#' + e.id : '') + cls + ' right=' + Math.round(r.right));
    }
  }
  const out = document.createElement('pre');
  out.id = '__check_html_result__';
  out.textContent = JSON.stringify({width: w, scrollWidth: d.documentElement.scrollWidth, n: bad.length, bad: bad.slice(0, 8)});
  document.body.appendChild(out);
}
"""


def overflow(html_text, width):
    """(결과 dict, None) 또는 (None, 검사 불가 사유). headless Chrome은 500px 미만 창을 못 만들어 iframe 폭으로 잰다."""
    chrome = find_chrome()
    if not chrome:
        return None, "Chrome을 찾지 못함 (CHROME 환경변수로 경로 지정 가능)"
    page = (f'<!doctype html><meta charset="utf-8"><body style="margin:0"><script>{MEASURE_JS}</script>'
            f'<iframe style="width:{width}px;height:800px;border:0" onload="measure(this)" '
            f'srcdoc="{html.escape(html_text, quote=True)}"></iframe>')
    with tempfile.TemporaryDirectory() as tmp:
        wrapper = pathlib.Path(tmp, "wrap.html")
        wrapper.write_text(page, encoding="utf-8")
        cmd = [chrome, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
               f"--user-data-dir={tmp}/profile", "--window-size=1200,900", "--virtual-time-budget=5000",
               "--dump-dom", wrapper.as_uri()]
        try:
            out = subprocess.run(cmd, capture_output=True, text=True, timeout=120).stdout
        except (subprocess.TimeoutExpired, OSError) as e:
            return None, f"Chrome 실행 실패: {e}"
    m = re.search(r'<pre id="__check_html_result__">(.*?)</pre>', out, re.S)
    if not m:
        return None, "Chrome이 측정 결과를 내지 않음"
    return json.loads(html.unescape(m.group(1))), None


def check(md_path, html_path, patterns, width):
    md = pathlib.Path(md_path).read_text(encoding="utf-8")
    html_text = pathlib.Path(html_path).read_text(encoding="utf-8")
    s = scan_html(html_text)
    rows, detail = [], []

    def row(name, ok, figure, items=()):
        rows.append((name, ok, figure))
        detail.extend(f"  [{name}] {x}" for x in list(items)[:20])

    row("파싱 오류", "PASS" if not s.errors else "FAIL", str(len(s.errors)), s.errors)
    row("외부 리소스", "PASS" if not s.external else "FAIL", str(len(s.external)), s.external)

    res, why = overflow(html_text, width)
    if res is None:
        row(f"{width}px 넘침", "검사 불가", why)
    else:
        over = res["scrollWidth"] > res["width"] or res["n"] > 0
        row(f"{width}px 넘침", "FAIL" if over else "PASS",
            f"문서 폭 {res['scrollWidth']}px / 창 {res['width']}px, 넘친 요소 {res['n']}", res["bad"])

    if patterns:
        a, b = id_sets(patterns, md, "".join(s.text))
        only_md, only_html = sorted(a - b), sorted(b - a)
        row("ID 짝", "PASS" if a == b else "FAIL", f"md {len(a)} / html {len(b)} (정규식 {len(patterns)}개)",
            [f"md에만: {x}" for x in only_md] + [f"html에만: {x}" for x in only_html])
    else:
        row("ID 짝", "생략", "--ids 정규식이 없음")

    hm = md_headings(md)
    row("제목 수", "PASS" if hm == s.headings else "FAIL", f"md {hm} / html {s.headings}")

    print(f"check_html: {md_path} ↔ {html_path}")
    print("항목 | 결과 | 수치")
    for r in rows:
        print(" | ".join(r))
    print("\n".join(detail)) if detail else None
    results = {r[1] for r in rows}
    code = 1 if "FAIL" in results else (2 if results - {"PASS"} else 0)
    print("결과:", {0: "PASS", 1: "FAIL", 2: "미완 (FAIL은 없으나 검사 불가·생략 항목 있음)"}[code])
    return code


def self_test():
    md = "# T\n\n## 목차\n\n## A\n\nREQ-01 IF-02\n\n```\n# 제목 아님\n```\n"
    good = ('<!doctype html><html><head><title>REQ-99</title><style>a{color:red;background:url(data:x)}</style></head>'
            '<body><nav><h2>CONTENTS</h2></nav><h1>T</h1><h2>A</h2><p>REQ-<b>01</b><table><tr><td>IF-02<td>7</table>'
            '<img src="data:image/png;base64,AA"><svg><use href="#i"/></svg></body></html>')
    bad = ('<html><body><h1>T</h1><div><span></div></section><img src="https://x/y.png"><link href="a.css">'
           '<style>@import "b.css"; i{background:url(http://x/z.png)}</style><p>IF-02</p><p>3</body></html>')
    g, b = scan_html(good), scan_html(bad)
    assert g.errors == [] and g.external == [], (g.errors, g.external)
    assert md_headings(md) == 2 == g.headings, (md_headings(md), g.headings)
    ids = [r"REQ-\d+", r"IF-\d+"]
    assert id_sets(ids, md, "".join(g.text)) == ({"REQ-01", "IF-02"},) * 2  # <title>의 REQ-99, 옆 칸의 7은 섞이지 않는다
    assert len(b.errors) == 2, b.errors          # 안 닫힌 <span>, 여는 태그 없는 </section>
    assert len(b.external) == 4, b.external      # img, link, @import, url()
    assert b.headings == 1
    assert id_sets(ids, md, "".join(b.text))[1] == {"IF-02"}
    print("self-test: 통과")
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    ap = argparse.ArgumentParser(description="md↔html 짝 검사")
    ap.add_argument("md")
    ap.add_argument("html")
    ap.add_argument("--ids", action="append", default=[], metavar="REGEX", help="ID 정규식. 여러 번 줄 수 있다")
    ap.add_argument("--width", type=int, default=360)
    a = ap.parse_args()
    sys.exit(check(a.md, a.html, a.ids, a.width))
