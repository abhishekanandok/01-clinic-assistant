#!/usr/bin/env python3
"""Fill a sample webhook template and POST it to the router's test entry point.

  python tests/send.py text --text "Hi, timings kya hai?"
  python tests/send.py text --text "hello" --msg-id wamid.FIXED1     # send twice to test dedup
  python tests/send.py button-reply --slot-id "slot|1|2026-12-14T17:30" --slot-title "Mon 14 Dec, 5:30 PM" --slot-doctor "Dr. Priya Sharma"
  python tests/send.py status-update

Uses .env one folder above the project: N8N_HOST, TEST_WEBHOOK_SECRET, WHATSAPP_PHONE_NUMBER_ID,
WHATSAPP_WABA_ID, TEST_PATIENT_NUMBER (the sender, must be a number verified on the Meta test app).
"""
import argparse
import json
import pathlib
import re
import sys
import urllib.request
import uuid

ROOT = pathlib.Path(__file__).resolve().parent.parent


def load_env():
    env = {}
    for line in (ROOT.parent / ".env").read_text(encoding="utf8").splitlines():
        m = re.match(r"\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$", line)
        if m:
            env[m.group(1)] = m.group(2)
    return env


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("template")
    ap.add_argument("--text", default="hi")
    ap.add_argument("--from", dest="sender")
    ap.add_argument("--msg-id")
    ap.add_argument("--media-id", default="0000000000")
    ap.add_argument("--slot-id", default="")
    ap.add_argument("--slot-title", default="")
    ap.add_argument("--slot-doctor", default="")
    a = ap.parse_args()
    env = load_env()

    raw = (ROOT / "tests" / "sample-webhooks" / f"{a.template}.json").read_text(encoding="utf8")
    subs = {
        "__WABA_ID__": env["WHATSAPP_WABA_ID"],
        "__PHONE_NUMBER_ID__": env["WHATSAPP_PHONE_NUMBER_ID"],
        "__FROM__": a.sender or env["TEST_PATIENT_NUMBER"],
        "__MSG_ID__": a.msg_id or f"wamid.TEST{uuid.uuid4().hex[:20]}",
        "__MEDIA_ID__": a.media_id,
        "__TEXT__": a.text, "__SLOT_ID__": a.slot_id, "__SLOT_TITLE__": a.slot_title, "__SLOT_DOCTOR__": a.slot_doctor,
    }
    for k, v in subs.items():
        raw = raw.replace(k, json.dumps(v)[1:-1])   # JSON-escape inside the string literal
    body = json.loads(raw)

    req = urllib.request.Request(f"https://{env['N8N_HOST']}/webhook/clinic-test-inbound",
                                 data=json.dumps(body).encode(), method="POST",
                                 headers={"Content-Type": "application/json", "X-Test-Secret": env["TEST_WEBHOOK_SECRET"]})
    with urllib.request.urlopen(req, timeout=30) as r:
        print(r.status, r.read().decode()[:200], subs["__MSG_ID__"])


if __name__ == "__main__":
    sys.exit(main())
