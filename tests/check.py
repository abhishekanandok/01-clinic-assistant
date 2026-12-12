#!/usr/bin/env python3
"""Assert on the latest n8n execution of a workflow (used by tests/run.sh).

  python tests/check.py router --node "Format Reply" --match "10:00 AM"     # output of a node matches regex
  python tests/check.py router --node "Prepare" --items 0                   # node produced N items
  python tests/check.py router --status error
Exit code 0 = pass, 1 = fail. Reads N8N_HOST / N8N_API_KEY from ../.env and workflow ids
from workflows/.deployed-ids.json (written by scripts/deploy.py).
"""
import argparse
import calendar
import json
import pathlib
import re
import sys
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent


def env():
    e = {}
    for line in (ROOT.parent / ".env").read_text(encoding="utf8").splitlines():
        m = re.match(r"\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$", line)
        if m:
            e[m.group(1)] = m.group(2)
    return e


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("workflow")
    ap.add_argument("--node")
    ap.add_argument("--match")
    ap.add_argument("--items", type=int)
    ap.add_argument("--status")
    ap.add_argument("--since", type=float, default=0, help="only executions started after this unix time")
    ap.add_argument("--wait", type=int, default=90)
    a = ap.parse_args()
    E = env()
    ids = json.loads((ROOT / "workflows" / ".deployed-ids.json").read_text())

    def get(p):
        r = urllib.request.Request(f"https://{E['N8N_HOST']}/api/v1{p}", headers={"X-N8N-API-KEY": E["N8N_API_KEY"]})
        return json.load(urllib.request.urlopen(r, timeout=30))

    deadline = time.time() + a.wait
    ex = None
    while time.time() < deadline:
        rows = get(f"/executions?workflowId={ids[a.workflow]}&limit=1")["data"]
        if rows and rows[0].get("stoppedAt"):
            started = calendar.timegm(time.strptime(rows[0]["startedAt"][:19], "%Y-%m-%dT%H:%M:%S"))
            if started >= a.since - 2:
                ex = get(f"/executions/{rows[0]['id']}?includeData=true")
                break
        time.sleep(3)
    if not ex:
        print(f"FAIL  no finished {a.workflow} execution within {a.wait}s")
        return 1

    if a.status and ex["status"] != a.status:
        print(f"FAIL  status {ex['status']} != {a.status}")
        return 1
    if a.node:
        runs = ex["data"]["resultData"]["runData"].get(a.node)
        items = [it for r in (runs or []) for out in r.get("data", {}).get("main", []) for it in (out or [])]
        if a.items is not None and len(items) != a.items:
            print(f"FAIL  {a.node}: {len(items)} items, expected {a.items}")
            return 1
        if a.match:
            blob = json.dumps([i.get("json") for i in items], ensure_ascii=False)
            if not re.search(a.match, blob, re.I):
                print(f"FAIL  {a.node} output does not match /{a.match}/: {blob[:400]}")
                return 1
    print(f"PASS  exec {ex['id']} ({ex['status']})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
