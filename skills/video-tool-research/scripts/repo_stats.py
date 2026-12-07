#!/usr/bin/env python3
"""GitHub recognition metrics for repos (and optional npm weekly downloads).

Usage: repo_stats.py owner/repo[=npm-package] ...  > repos.tsv
Needs `gh` authenticated. Inflation flags are heuristics, not verdicts.
"""
import json, re, subprocess, sys, urllib.request
from datetime import date


def gh(path, headers=False):
    args = ["gh", "api", "-i", path] if headers else ["gh", "api", path]
    r = subprocess.run(args, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(r.stderr.strip() or r.stdout.strip())
    return r.stdout if headers else json.loads(r.stdout)


def count_via_link(path):
    """Total items of a list endpoint using per_page=1 and the Link rel=last page number."""
    out = gh(f"{path}{'&' if '?' in path else '?'}per_page=1", headers=True)
    m = re.search(r'[?&]page=(\d+)>; rel="last"', out)
    if m:
        return int(m.group(1))
    body = out.split("\r\n\r\n", 1)[-1] if "\r\n\r\n" in out else out.split("\n\n", 1)[-1]
    try:
        return len(json.loads(body))
    except ValueError:
        return None


def npm_weekly(pkg):
    try:
        with urllib.request.urlopen(f"https://api.npmjs.org/downloads/point/last-week/{pkg}", timeout=15) as r:
            return json.load(r).get("downloads")
    except Exception:
        return None


def flags(stars, forks, watchers, contributors, closed_issues, age_days):
    f = []
    per_day = stars / max(age_days, 1)
    if per_day > 1000:
        f.append(f"stars/day={per_day:.0f}")
    if stars > 5000 and watchers is not None and watchers / stars < 0.002:
        f.append("low-watchers")
    if stars > 5000 and forks / stars < 0.02:
        f.append("low-forks")
    if stars > 20000 and contributors is not None and contributors < 5:
        f.append("few-contributors")
    if stars > 20000 and closed_issues is not None and closed_issues < 20:
        f.append("few-closed-issues")
    return ",".join(f) or "-"


COLS = ["repo", "stars", "forks", "watchers", "contributors", "open_issues_prs", "closed_issues",
        "license", "created", "pushed", "age_days", "stars_per_day", "latest_release",
        "archived", "npm_pkg", "npm_weekly", "inflation_flags", "description"]


def main(specs):
    print("\t".join(COLS))
    for spec in specs:
        repo, _, pkg = spec.partition("=")
        try:
            d = gh(f"repos/{repo}")
        except RuntimeError as e:
            print(f"{repo}\tERROR: {e}", flush=True)
            continue
        age = (date.today() - date.fromisoformat(d["created_at"][:10])).days
        contrib = count_via_link(f"repos/{repo}/contributors?anon=1")
        closed = gh(f"search/issues?q=repo:{repo}+type:issue+state:closed&per_page=1").get("total_count")
        try:
            rel = gh(f"repos/{repo}/releases/latest")
            latest = f"{rel['tag_name']}@{rel['published_at'][:10]}"
        except RuntimeError:
            latest = "-"
        npm = npm_weekly(pkg) if pkg else None
        row = [d["full_name"], d["stargazers_count"], d["forks_count"], d.get("subscribers_count"),
               contrib, d["open_issues_count"], closed, (d.get("license") or {}).get("spdx_id") or "none",
               d["created_at"][:10], d["pushed_at"][:10], age, round(d["stargazers_count"] / max(age, 1)),
               latest, d["archived"], pkg or "-", npm if npm is not None else "-",
               flags(d["stargazers_count"], d["forks_count"], d.get("subscribers_count"), contrib, closed, age),
               (d.get("description") or "").replace("\t", " ")]
        print("\t".join(map(str, row)), flush=True)


if __name__ == "__main__":
    assert flags(100, 10, 5, 3, 1, 365) == "-"  # small healthy repo → no flags
    assert "low-forks" in flags(100000, 100, 500, 50, 500, 365)
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    main(sys.argv[1:])
