#!/usr/bin/env python3
"""Snapshot GitHub release downloads, traffic and repo counters. Stdlib only."""
import json, os, sys, urllib.request, urllib.error
from datetime import datetime, timezone
from pathlib import Path

REPO = os.environ.get("REPO", "bitopsy/voidborn")
TOKEN = os.environ.get("GH_TOKEN", "")
OUT = Path(sys.argv[1] if len(sys.argv) > 1 else "data")
OUT.mkdir(parents=True, exist_ok=True)


def get(path):
    req = urllib.request.Request(
        "https://api.github.com" + path,
        headers={
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "voidborn-stats",
            **({"Authorization": f"Bearer {TOKEN}"} if TOKEN else {}),
        },
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def try_get(path):
    try:
        return get(path)
    except urllib.error.HTTPError as e:
        print(f"warn: {path} -> HTTP {e.code} (traffic needs push access)", file=sys.stderr)
        return None


# ---- releases (paginated) ----
releases, page = [], 1
while True:
    batch = get(f"/repos/{REPO}/releases?per_page=100&page={page}")
    releases += batch
    if len(batch) < 100:
        break
    page += 1

repo = get(f"/repos/{REPO}")
paths = try_get(f"/repos/{REPO}/traffic/popular/paths") or []
refs = try_get(f"/repos/{REPO}/traffic/popular/referrers") or []

snap = {
    "ts": datetime.now(timezone.utc).isoformat(timespec="seconds"),
    "stars": repo["stargazers_count"],
    "forks": repo["forks_count"],
    "watchers": repo["subscribers_count"],
    "issues": repo["open_issues_count"],
    "releases": [
        {
            "tag": r["tag_name"],
            "published": r["published_at"],
            "prerelease": r["prerelease"],
            "assets": [{"name": a["name"], "count": a["download_count"]} for a in r["assets"]],
        }
        for r in releases
    ],
    "paths": paths,
    "referrers": refs,
}
with open(OUT / "snapshots.jsonl", "a") as f:
    f.write(json.dumps(snap) + "\n")

# ---- traffic: GitHub only keeps 14 days, so merge into a growing history ----
tf_file = OUT / "traffic.json"
hist = json.loads(tf_file.read_text()) if tf_file.exists() else {"views": {}, "clones": {}}
for kind in ("views", "clones"):
    data = try_get(f"/repos/{REPO}/traffic/{kind}")
    if data:
        for d in data[kind]:
            hist[kind][d["timestamp"][:10]] = {"count": d["count"], "uniques": d["uniques"]}
tf_file.write_text(json.dumps(hist, indent=1, sort_keys=True))
print("ok:", len(releases), "releases,", sum(a["download_count"] for r in releases for a in r["assets"]), "total downloads")
