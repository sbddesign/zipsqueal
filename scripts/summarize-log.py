#!/usr/bin/env python3
"""Summarize the zipsqueal action log for docs/SPIKE_AX_COVERAGE.md.

    scripts/summarize-log.py [~/Library/Logs/zipsqueal/actions.jsonl] [--since 2026-11-30T00:00]

Per app and command: tries, ok, and release-to-action latency (median, p90).
"""
import json, os, statistics, sys
from collections import defaultdict

args = sys.argv[1:]
since = None
if "--since" in args:
    i = args.index("--since")
    since = args[i + 1]
    del args[i:i + 2]
path = args[0] if args else os.path.expanduser("~/Library/Logs/zipsqueal/actions.jsonl")

rows = defaultdict(list)
transcribe = []
with open(path) as f:
    for line in f:
        r = json.loads(line)
        if "note" in r or "command" not in r:
            continue
        if since and r["time"] < since:
            continue
        rows[(r.get("frontApp") or "?", r["command"])].append(r)
        t = r.get("timings", {}).get("releaseToTranscriptMs")
        if t is not None:
            transcribe.append(t)

def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(round(p * (len(xs) - 1))))] if xs else None

print("| app | command | tries | ok | median ms | p90 ms | failures |")
print("|---|---|---|---|---|---|---|")
for (app, cmd), rs in sorted(rows.items()):
    ok = [r for r in rs if r["result"] == "ok"]
    lat = [r["timings"]["releaseToActionMs"] for r in rs if r.get("timings", {}).get("releaseToActionMs") is not None]
    fails = sorted({r["result"] for r in rs if r["result"] != "ok"})
    med = round(statistics.median(lat)) if lat else "-"
    p90 = round(pct(lat, 0.9)) if lat else "-"
    print(f"| {app} | {cmd} | {len(rs)} | {len(ok)} | {med} | {p90} | {'; '.join(fails)[:120]} |")
if transcribe:
    print(f"\nrelease -> transcript: median {round(statistics.median(transcribe))} ms, p90 {round(pct(transcribe, 0.9))} ms, n={len(transcribe)}")
