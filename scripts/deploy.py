#!/usr/bin/env python3
"""Deploys workflows/*.json to n8n through its public API.

  python scripts/deploy.py            # create missing credentials, upsert + activate all workflows
  python scripts/deploy.py --no-activate

Reads the .env one folder up (or ENV_FILE). Needs N8N_HOST, N8N_API_KEY and, for credentials it
creates: POSTGRES_PASSWORD, OPENAI_API_KEY, TELEGRAM_BOT_TOKEN, TEST_WEBHOOK_SECRET.
Workflows are matched by name, so re-running updates them in place (ids and webhook URLs stay the same).
"""
import json
import os
import pathlib
import re
import sys
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import build_workflows as B  # noqa: E402

DEPLOY_ORDER = ["errors", "slots", "book", "find", "resched", "cancel", "handoff", "staff", "router", "reminders", "summary", "admin"]
ACTIVATE = {"router", "reminders", "summary", "admin"}


def load_env():
    path = pathlib.Path(os.environ.get("ENV_FILE", ROOT.parent / ".env"))
    env = {}
    for line in path.read_text(encoding="utf8").splitlines():
        m = re.match(r"\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$", line)
        if m and not line.lstrip().startswith("#"):
            env[m.group(1)] = m.group(2)
    return env


class N8n:
    def __init__(self, host, key):
        self.base = f"https://{host}/api/v1"
        self.key = key

    def req(self, method, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(self.base + path, data=data, method=method,
                                   headers={"X-N8N-API-KEY": self.key, "Content-Type": "application/json",
                                            "Accept": "application/json"})
        try:
            with urllib.request.urlopen(r, timeout=60) as resp:
                txt = resp.read().decode()
                return json.loads(txt) if txt else {}
        except urllib.error.HTTPError as e:
            raise RuntimeError(f"{method} {path} -> {e.code}: {e.read().decode()[:800]}") from None

    def list_all(self, path):
        items, cursor = [], None
        while True:
            sep = "&" if "?" in path else "?"
            page = self.req("GET", f"{path}{sep}limit=100" + (f"&cursor={cursor}" if cursor else ""))
            items += page.get("data", [])
            cursor = page.get("nextCursor")
            if not cursor:
                return items


def ensure_credentials(api, env):
    have = {c["name"]: c for c in api.list_all("/credentials")}
    wanted = {
        B.CRED_PG: ("postgres", {"host": "postgres", "database": "app", "user": "n8n",
                                 "password": env.get("POSTGRES_PASSWORD", ""), "port": 5432,
                                 "ssl": "disable", "allowUnauthorizedCerts": False, "sshTunnel": False,
                                 "maxConnections": 10}),
        B.CRED_OPENAI: ("openAiApi", {"apiKey": env.get("OPENAI_API_KEY", ""), "header": False}),
        B.CRED_TG: ("telegramApi", {"accessToken": env.get("TELEGRAM_BOT_TOKEN", "")}),
        B.CRED_TEST_HOOK: ("httpHeaderAuth", {"name": "X-Test-Secret", "value": env.get("TEST_WEBHOOK_SECRET", "")}),
        B.CRED_ADMIN: ("httpHeaderAuth", {"name": "X-Admin-Secret", "value": env.get("CLINIC_ADMIN_SECRET", "")}),
    }
    ids = {}
    for name, (ctype, data) in wanted.items():
        if name in have:
            ids[name] = have[name]["id"]
            continue
        missing = [k for k, v in data.items() if v == ""]
        if missing:
            raise SystemExit(f"Cannot create credential '{name}': missing {missing} in .env")
        created = api.req("POST", "/credentials", {"name": name, "type": ctype, "data": data})
        ids[name] = created["id"]
        print(f"  created credential '{name}' ({ctype})")
    for name in (B.CRED_WA, B.CRED_WA_TRIGGER, B.CRED_GCAL):
        if name not in have:
            raise SystemExit(f"Credential '{name}' must exist in n8n (create it in the UI, see docs/setup.md).")
        ids[name] = have[name]["id"]
    return ids


def resolve(obj, cred_ids, wf_ids):
    txt = json.dumps(obj, ensure_ascii=False)

    def cred(m):
        return cred_ids[m.group(1)]

    def wf(m):
        name = m.group(1)
        if name not in wf_ids:
            raise SystemExit(f"Workflow '{name}' referenced before it was deployed")
        return wf_ids[name]

    txt = re.sub(r"__CRED:(.+?)__", cred, txt)
    txt = re.sub(r"__WF:(.+?)__", wf, txt)
    return json.loads(txt)


def main():
    activate = "--no-activate" not in sys.argv
    env = load_env()
    api = N8n(env["N8N_HOST"], env["N8N_API_KEY"])

    print("Building workflow JSON…")
    B.main()
    print("Credentials…")
    cred_ids = ensure_credentials(api, env)

    existing = {w["name"]: w for w in api.list_all("/workflows")}
    wf_ids = {name: w["id"] for name, w in existing.items()}

    print("Workflows…")
    for key in DEPLOY_ORDER:
        data = json.loads((B.OUT / B.FILES[key]).read_text(encoding="utf8"))
        body = resolve(data, cred_ids, wf_ids)
        body = {k: body[k] for k in ("name", "nodes", "connections", "settings")}
        if body["name"] in wf_ids:
            wid = wf_ids[body["name"]]
            api.req("PUT", f"/workflows/{wid}", body)
            print(f"  updated  {body['name']}  ({wid})")
        else:
            wid = api.req("POST", "/workflows", body)["id"]
            wf_ids[body["name"]] = wid
            print(f"  created  {body['name']}  ({wid})")

    if activate:
        # Only one workflow can own the Meta app's webhook: deactivate other active WhatsApp-trigger workflows.
        for w in api.list_all("/workflows"):
            if w["name"] not in B.WF.values() and w.get("active"):
                full = api.req("GET", f"/workflows/{w['id']}")
                if any(n["type"] == "n8n-nodes-base.whatsAppTrigger" for n in full.get("nodes", [])):
                    api.req("POST", f"/workflows/{w['id']}/deactivate")
                    print(f"  deactivated '{w['name']}' (it also had a WhatsApp Trigger; Meta allows one webhook per app)")
        print("Activating…")
        for key in DEPLOY_ORDER:
            name = B.WF[key]
            wid = wf_ids[name]
            try:
                api.req("POST", f"/workflows/{wid}/activate")
                print(f"  active   {name}")
            except RuntimeError as e:
                if key in ACTIVATE:
                    raise
                print(f"  (not activated: {name}: {str(e)[:160]})")

    (ROOT / "workflows" / ".deployed-ids.json").write_text(
        json.dumps({k: wf_ids[B.WF[k]] for k in DEPLOY_ORDER}, indent=2) + "\n", encoding="utf8")
    print("Done.")


if __name__ == "__main__":
    main()
