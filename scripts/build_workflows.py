#!/usr/bin/env python3
"""Generates every n8n workflow JSON in ../workflows from this single source.

Run:  python scripts/build_workflows.py
The receptionist prompt (prompts/receptionist.md) is embedded into WF-01 at build time.

Placeholders resolved by scripts/deploy.py at deploy time:
  __CRED:<credential name>__   -> credential id (looked up by name in n8n)
  __WF:<workflow name>__       -> workflow id   (looked up by name in n8n)
"""
import json
import pathlib
import uuid

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "workflows"
NS = uuid.UUID("6f1c2a52-9d7e-4c1e-8f3a-5b0d9e2c7a10")

# ------------------------------------------------------------------ names
WF = {
    "router": "Clinic WF-01 wa-inbound-router",
    "slots": "Clinic WF-02a tool-get-available-slots",
    "book": "Clinic WF-02b tool-book-appointment",
    "find": "Clinic WF-02c tool-find-my-appointments",
    "resched": "Clinic WF-02d tool-reschedule-appointment",
    "cancel": "Clinic WF-02e tool-cancel-appointment",
    "handoff": "Clinic WF-02f tool-handoff-to-human",
    "reminders": "Clinic WF-03 reminders",
    "summary": "Clinic WF-04 daily-summary",
    "errors": "Clinic WF-05 error-handler",
    "staff": "Clinic WF-06 staff-commands",
    "admin": "Clinic WF-07 admin-api",
}
FILES = {
    "router": "wf-01-wa-inbound-router.json",
    "slots": "wf-02a-tool-get-available-slots.json",
    "book": "wf-02b-tool-book-appointment.json",
    "find": "wf-02c-tool-find-my-appointments.json",
    "resched": "wf-02d-tool-reschedule-appointment.json",
    "cancel": "wf-02e-tool-cancel-appointment.json",
    "handoff": "wf-02f-tool-handoff-to-human.json",
    "reminders": "wf-03-reminders.json",
    "summary": "wf-04-daily-summary.json",
    "errors": "wf-05-error-handler.json",
    "staff": "wf-06-staff-commands.json",
    "admin": "wf-07-admin-api.json",
}

CRED_PG = "Clinic Postgres (app)"
CRED_OPENAI = "OpenAI"
CRED_TG = "Telegram Alerts"
CRED_WA = "WhatsApp account"            # whatsAppApi: permanent token + WABA id (already in n8n)
CRED_WA_TRIGGER = "WhatsApp OAuth account"  # whatsAppTriggerApi: app id + secret (already in n8n)
CRED_GCAL = "Google Calendar account"   # googleCalendarOAuth2Api (already in n8n)
CRED_TEST_HOOK = "Clinic Test Webhook"  # httpHeaderAuth for the test entry point
CRED_ADMIN = "Clinic Admin API"         # httpHeaderAuth (X-Admin-Secret) — Caddy adds it for /dashboard/api


def cred(kind, name):
    return {kind: {"id": f"__CRED:{name}__", "name": name}}


def wfref(key):
    return {"__rl": True, "mode": "id", "value": f"__WF:{WF[key]}__", "cachedResultName": WF[key]}


GRAPH = "https://graph.facebook.com/{{ $env.WA_GRAPH_VERSION || 'v23.0' }}"
RETRY = {"retryOnFail": True, "maxTries": 3, "waitBetweenTries": 2000}
CONTINUE = {"onError": "continueRegularOutput"}


class Workflow:
    def __init__(self, key):
        self.key = key
        self.name = WF[key]
        self.nodes = []
        self.connections = {}

    def node(self, name, ntype, version, params, pos, creds=None, **extra):
        n = {
            "id": str(uuid.uuid5(NS, f"{self.key}/{name}")),
            "name": name,
            "type": ntype,
            "typeVersion": version,
            "position": list(pos),
            "parameters": params,
        }
        if creds:
            n["credentials"] = creds
        n.update(extra)
        self.nodes.append(n)
        return name

    def connect(self, src, dst, out=0, kind="main", inp=0):
        outs = self.connections.setdefault(src, {}).setdefault(kind, [])
        while len(outs) <= out:
            outs.append([])
        outs[out].append({"node": dst, "type": kind, "index": inp})

    def chain(self, *names):
        for a, b in zip(names, names[1:]):
            self.connect(a, b)

    def to_json(self, error_workflow=True):
        settings = {
            "executionOrder": "v1",
            "timezone": "Asia/Kolkata",
            "saveManualExecutions": True,
            "callerPolicy": "workflowsFromSameOwner",
        }
        if error_workflow:
            settings["errorWorkflow"] = f"__WF:{WF['errors']}__"
        return {"name": self.name, "nodes": self.nodes, "connections": self.connections, "settings": settings}


# ------------------------------------------------------------------ node helpers
def pg(wf, name, query, params_expr, pos, **extra):
    p = {"operation": "executeQuery", "query": query, "options": {}}
    if params_expr:
        p["options"]["queryReplacement"] = "={{ " + params_expr + " }}"
    return wf.node(name, "n8n-nodes-base.postgres", 2.6, p, pos, cred("postgres", CRED_PG), **extra)


def code(wf, name, js, pos, per_item=False):
    p = {"jsCode": js}
    if per_item:
        p["mode"] = "runOnceForEachItem"
    return wf.node(name, "n8n-nodes-base.code", 2, p, pos)


def cond_if(wf, name, left_expr, pos, op="true"):
    """IF node: boolean check on an expression (op 'true' = is true)."""
    p = {
        "conditions": {
            "options": {"caseSensitive": True, "leftValue": "", "typeValidation": "loose", "version": 2},
            "conditions": [{
                "id": str(uuid.uuid5(NS, f"{wf.key}/{name}/c")),
                "leftValue": "={{ " + left_expr + " }}",
                "rightValue": "",
                "operator": {"type": "boolean", "operation": op, "singleValue": True},
            }],
            "combinator": "and",
        },
        "looseTypeValidation": True,
        "options": {},
    }
    return wf.node(name, "n8n-nodes-base.if", 2.2, p, pos)


def switch_expr(wf, name, n_out, expr, pos):
    p = {"mode": "expression", "numberOutputs": n_out, "output": "={{ " + expr + " }}"}
    return wf.node(name, "n8n-nodes-base.switch", 3.2, p, pos)


def telegram(wf, name, text_expr, pos, **extra):
    p = {
        "resource": "message",
        "operation": "sendMessage",
        "chatId": "={{ $env.TELEGRAM_ALERT_CHAT_ID }}",
        "text": "={{ " + text_expr + " }}",
        "additionalFields": {"appendAttribution": False, "disable_web_page_preview": True},
    }
    return wf.node(name, "n8n-nodes-base.telegram", 1.2, p, pos, cred("telegramApi", CRED_TG), **RETRY, **extra)


def wa_send(wf, name, pos, **extra):
    """Sends items shaped {phone_number_id, payload} to the WhatsApp Cloud API, one at a time, in order."""
    p = {
        "method": "POST",
        "url": "=" + GRAPH + "/{{ $json.phone_number_id }}/messages",
        "authentication": "predefinedCredentialType",
        "nodeCredentialType": "whatsAppApi",
        "sendBody": True,
        "specifyBody": "json",
        "jsonBody": "={{ JSON.stringify($json.payload) }}",
        "options": {"batching": {"batch": {"batchSize": 1, "batchInterval": 400}}},
    }
    return wf.node(name, "n8n-nodes-base.httpRequest", 4.2, p, pos, cred("whatsAppApi", CRED_WA), **RETRY, **extra)


def sub_trigger(wf, fields, pos=(0, 0)):
    p = {"inputSource": "workflowInputs",
         "workflowInputs": {"values": [{"name": f, "type": "string"} for f in fields]}}
    return wf.node("When called by the agent", "n8n-nodes-base.executeWorkflowTrigger", 1.1, p, pos)


def gcal(wf, name, operation, params, pos):
    p = {"resource": "event", "operation": operation,
         "calendar": {"__rl": True, "mode": "list", "value": "={{ $json.r.google_calendar_id || 'primary' }}"}}
    p.update(params)
    return wf.node(name, "n8n-nodes-base.googleCalendar", 1.3, p, pos,
                   cred("googleCalendarOAuth2Api", CRED_GCAL), **RETRY, **CONTINUE)


S = lambda field: f"($json.{field} == null || $json.{field} === '' ? null : String($json.{field}))"

# Shared JS used by several Code nodes that build outgoing WhatsApp messages.
JS_OUT = r"""
const MAX = 1000;
function chunks(text) {
  const out = []; let rest = String(text || '').trim();
  while (rest.length > MAX) {
    let cut = rest.lastIndexOf('\n', MAX);
    if (cut < MAX * 0.5) cut = rest.lastIndexOf('. ', MAX) + 1;
    if (cut <= 0) cut = MAX;
    out.push(rest.slice(0, cut).trim()); rest = rest.slice(cut).trim();
  }
  if (rest) out.push(rest);
  return out;
}
function textMsg(to, body) {
  return { messaging_product: 'whatsapp', recipient_type: 'individual', to, type: 'text', text: { preview_url: false, body } };
}
"""

CONSENT = "We store your name and number only to manage appointments. Reply STOP anytime."


# ================================================================== WF-02 tools
def tool_slots():
    wf = Workflow("slots")
    sub_trigger(wf, ["doctor", "date_from", "date_to", "time_of_day"])
    pg(wf, "Get Available Slots", "select tool_get_available_slots($1, $2, $3, $4) as r",
       f"[{S('doctor')}, {S('date_from')}, {S('date_to')}, {S('time_of_day')}]", (220, 0))
    code(wf, "Result", "return [{ json: $json.r }];", (440, 0))
    wf.chain("When called by the agent", "Get Available Slots", "Result")
    return wf


def tool_book():
    wf = Workflow("book")
    sub_trigger(wf, ["phone", "name", "doctor_id", "starts_at", "reason"])
    pg(wf, "Book In Postgres", "select tool_book_appointment($1, $2, $3, $4, $5) as r",
       f"[{S('phone')}, {S('name')}, {S('doctor_id')}, {S('starts_at')}, {S('reason')}]", (220, 0))
    cond_if(wf, "Booked?", "$json.r.ok", (440, 0))
    gcal(wf, "Create Calendar Event", "create", {
        "start": "={{ $json.r.starts_at }}",
        "end": "={{ $json.r.ends_at }}",
        "useDefaultReminders": True,
        "additionalFields": {
            "summary": "={{ $json.r.patient_name + ' — ' + ($json.r.reason || 'Dental appointment') + ' (' + $json.r.doctor + ')' }}",
            "description": "={{ 'Booked via WhatsApp receptionist\\nPatient: ' + $json.r.patient_name + '\\nPhone: ' + $json.r.phone + '\\nReason: ' + ($json.r.reason || '-') + '\\nAppointment #' + $json.r.appointment_id }}",
            "location": "={{ $json.r.clinic_address }}",
        },
    }, (660, -100))
    pg(wf, "Save Calendar Event Id", "select fn_set_gcal_event($1::int, $2) as saved",
       "[$('Book In Postgres').item.json.r.appointment_id, $json.id || null]", (880, -100))
    code(wf, "Result", r"""
const r = $('Book In Postgres').first().json.r;
const ev = $('Create Calendar Event').first().json;
return [{ json: { ...r, calendar: ev && ev.id ? 'synced' : 'not synced (booking is still valid)',
                  google_calendar_id: undefined, phone: undefined, clinic_address: undefined } }];
""", (1100, -100))
    code(wf, "Result (not booked)", "return [{ json: $('Book In Postgres').first().json.r }];", (660, 120))
    wf.chain("When called by the agent", "Book In Postgres", "Booked?")
    wf.connect("Booked?", "Create Calendar Event", 0)
    wf.connect("Booked?", "Result (not booked)", 1)
    wf.chain("Create Calendar Event", "Save Calendar Event Id", "Result")
    return wf


def tool_find():
    wf = Workflow("find")
    sub_trigger(wf, ["phone"])
    pg(wf, "Find Appointments", "select tool_find_my_appointments($1) as r", f"[{S('phone')}]", (220, 0))
    code(wf, "Result", "return [{ json: $json.r }];", (440, 0))
    wf.chain("When called by the agent", "Find Appointments", "Result")
    return wf


def tool_resched():
    wf = Workflow("resched")
    sub_trigger(wf, ["phone", "appointment_id", "new_starts_at"])
    pg(wf, "Reschedule In Postgres", "select tool_reschedule_appointment($1, $2, $3) as r",
       f"[{S('phone')}, {S('appointment_id')}, {S('new_starts_at')}]", (220, 0))
    cond_if(wf, "Has Calendar Event?", "$json.r.ok === true && !!$json.r.gcal_event_id", (440, 0))
    gcal(wf, "Move Calendar Event", "update", {
        "eventId": "={{ $json.r.gcal_event_id }}",
        "modifyTarget": "instance",
        "useDefaultReminders": True,
        "updateFields": {"start": "={{ $json.r.starts_at }}", "end": "={{ $json.r.ends_at }}"},
    }, (660, -100))
    code(wf, "Result", r"""
const r = $('Reschedule In Postgres').first().json.r;
const ev = $('Move Calendar Event').first().json;
return [{ json: { ...r, calendar: ev && ev.id ? 'synced' : 'not synced', google_calendar_id: undefined, gcal_event_id: undefined } }];
""", (880, -100))
    code(wf, "Result (no calendar)", r"""
const r = $('Reschedule In Postgres').first().json.r;
return [{ json: { ...r, google_calendar_id: undefined, gcal_event_id: undefined } }];
""", (660, 120))
    wf.chain("When called by the agent", "Reschedule In Postgres", "Has Calendar Event?")
    wf.connect("Has Calendar Event?", "Move Calendar Event", 0)
    wf.connect("Has Calendar Event?", "Result (no calendar)", 1)
    wf.connect("Move Calendar Event", "Result")
    return wf


def tool_cancel():
    wf = Workflow("cancel")
    sub_trigger(wf, ["phone", "appointment_id", "reason"])
    pg(wf, "Cancel In Postgres", "select tool_cancel_appointment($1, $2, $3) as r",
       f"[{S('phone')}, {S('appointment_id')}, {S('reason')}]", (220, 0))
    cond_if(wf, "Has Calendar Event?", "$json.r.ok === true && !!$json.r.gcal_event_id", (440, 0))
    gcal(wf, "Delete Calendar Event", "delete", {"eventId": "={{ $json.r.gcal_event_id }}", "options": {}}, (660, -100))
    js = r"""
const r = $('Cancel In Postgres').first().json.r;
return [{ json: { ...r, google_calendar_id: undefined, gcal_event_id: undefined } }];
"""
    code(wf, "Result", js, (880, -100))
    code(wf, "Result (no calendar)", js, (660, 120))
    wf.chain("When called by the agent", "Cancel In Postgres", "Has Calendar Event?")
    wf.connect("Has Calendar Event?", "Delete Calendar Event", 0)
    wf.connect("Has Calendar Event?", "Result (no calendar)", 1)
    wf.connect("Delete Calendar Event", "Result")
    return wf


def tool_handoff():
    wf = Workflow("handoff")
    sub_trigger(wf, ["phone", "reason", "summary"])
    pg(wf, "Pause Bot", "select tool_handoff_to_human($1, $2, $3) as r",
       f"[{S('phone')}, {S('reason')}, {S('summary')}]", (220, 0))
    telegram(wf, "Alert Staff",
             "'🙋 HANDOFF: ' + ($json.r.reason || 'patient needs a human') + '\\n'"
             " + 'Patient: ' + ($json.r.patient_name || 'unknown') + ' (' + $json.r.phone + ')\\n\\n'"
             " + ($json.r.summary || '') + '\\n\\n'"
             " + 'The bot is paused for this patient. Reply from the clinic number with:\\n/reply ' + $json.r.phone.slice(1) + ' <message>\\n'"
             " + 'or chat directly: https://wa.me/' + $json.r.phone.slice(1) + '\\n'"
             " + 'When done, send /resume ' + $json.r.phone.slice(1)",
             (440, 0))
    code(wf, "Result", "const r = $('Pause Bot').first().json.r; return [{ json: { ok: r.ok, message: r.message || r.error } }];", (660, 0))
    wf.chain("When called by the agent", "Pause Bot", "Alert Staff", "Result")
    return wf


# ================================================================== WF-01 router
TOOLS = [
    # (node name = tool name, workflow key, description, fields: (name, fromAI description or None for phone))
    ("get_available_slots", "slots",
     "Find free appointment slots. Use for ANY question about availability. Returns up to 6 slots with exact starts_at and doctor_id, plus closed_days and next_available.",
     [("doctor", "Doctor id or name. Leave empty for any doctor."),
      ("date_from", "First date to search, YYYY-MM-DD from the date table."),
      ("date_to", "Last date to search, YYYY-MM-DD. Same as date_from for a single day."),
      ("time_of_day", "morning, afternoon, evening or any.")]),
    ("book_appointment", "book",
     "Book a slot AFTER the patient has confirmed date, time, doctor, name and reason. starts_at and doctor_id must come from get_available_slots.",
     [("phone", None),
      ("name", "Patient's full name."),
      ("doctor_id", "doctor_id of the chosen slot."),
      ("starts_at", "starts_at of the chosen slot, e.g. 2026-12-14T17:30."),
      ("reason", "Reason for the visit, e.g. teeth cleaning.")]),
    ("find_my_appointments", "find",
     "List this patient's upcoming appointments (with appointment_id). Call before rescheduling or cancelling.",
     [("phone", None)]),
    ("reschedule_appointment", "resched",
     "Move an existing appointment to a new free slot with the same doctor, after the patient confirms.",
     [("phone", None),
      ("appointment_id", "appointment_id from find_my_appointments."),
      ("new_starts_at", "starts_at of the new slot from get_available_slots, e.g. 2026-12-14T17:30.")]),
    ("cancel_appointment", "cancel",
     "Cancel an existing appointment after the patient confirms.",
     [("phone", None),
      ("appointment_id", "appointment_id from find_my_appointments."),
      ("reason", "Why the patient is cancelling, if they said. Otherwise 'not given'.")]),
    ("handoff_to_human", "handoff",
     "Pause the bot and alert clinic staff. Use for emergencies, medical questions, requests for a human, complaints, or when unsure after 2 tries.",
     [("phone", None),
      ("reason", "Short reason, e.g. emergency, wants human, medical question."),
      ("summary", "2-line summary of the conversation for staff.")]),
]


def router(prompt_text):
    wf = Workflow("router")
    wf.node("WhatsApp Trigger", "n8n-nodes-base.whatsAppTrigger", 1,
            {"updates": ["messages"], "options": {"messageStatusUpdates": ["failed"]}},
            (0, 0), cred("whatsAppTriggerApi", CRED_WA_TRIGGER),
            webhookId=str(uuid.uuid5(NS, "router/wa-trigger-webhook")))
    wf.node("Test Webhook", "n8n-nodes-base.webhook", 2,
            {"httpMethod": "POST", "path": "clinic-test-inbound", "authentication": "headerAuth",
             "responseMode": "onReceived", "options": {}},
            (0, 200), cred("httpHeaderAuth", CRED_TEST_HOOK),
            webhookId=str(uuid.uuid5(NS, "router/test-webhook")))

    code(wf, "Normalize", r"""
// Accepts the WhatsApp Trigger output (change.value objects) or a raw Meta webhook body (test entry point).
const staff = String($env.STAFF_NUMBERS || '').split(',').map(s => s.replace(/\D/g, '')).filter(Boolean);
const out = [];
for (const item of $input.all()) {
  const j = item.json;
  const raw = j.body && j.body.entry ? j.body : (j.entry ? j : null);
  const values = raw ? raw.entry.flatMap(e => e.changes || []).map(c => c.value) : [j];
  for (const v of values) {
    const phoneNumberId = (v.metadata && v.metadata.phone_number_id) || $env.WHATSAPP_PHONE_NUMBER_ID;
    for (const s of (v.statuses || [])) {
      if (s.status === 'failed') {
        out.push({ json: { kind: 'status_failed', phone: '+' + String(s.recipient_id || '').replace(/\D/g, ''),
                           wa_message_id: s.id, errors: s.errors || [] } });
      }
    }
    for (const m of (v.messages || [])) {
      const digits = String(m.from || '').replace(/\D/g, '');
      const contact = (v.contacts || []).find(c => c.wa_id === m.from);
      let text = null, audioId = null, iId = null, iTitle = null, iDesc = null;
      if (m.type === 'text') text = m.text && m.text.body;
      else if (m.type === 'audio') audioId = m.audio && m.audio.id;
      else if (m.type === 'button') { text = m.button && m.button.text; iId = m.button && m.button.payload; }
      else if (m.type === 'interactive') {
        const r = (m.interactive && (m.interactive.list_reply || m.interactive.button_reply)) || {};
        iId = r.id || null; iTitle = r.title || null; iDesc = r.description || null; text = r.title || null;
      }
      out.push({ json: {
        kind: 'message', wa_message_id: m.id, phone: '+' + digits, wa_to: digits, type: m.type,
        text, audio_id: audioId, interactive_id: iId, interactive_title: iTitle, interactive_desc: iDesc,
        profile_name: contact && contact.profile ? contact.profile.name : null,
        phone_number_id: phoneNumberId, is_staff: staff.includes(digits), wa_timestamp: m.timestamp } });
    }
  }
}
return out;
""", (220, 100))

    switch_expr(wf, "Message Or Status?", 2, "$json.kind === 'message' ? 0 : 1", (440, 100))
    pg(wf, "Log Failed Status",
       "select fn_log('wa-inbound-router', 'warn', $1, 'outbound message failed', $2::jsonb)",
       "[$json.phone, JSON.stringify({ wa_message_id: $json.wa_message_id, errors: $json.errors })]", (660, 260))

    pg(wf, "Dedup + State",
       "select $7::jsonb || fn_wa_inbound($1, $2, $3, $4, $5, $6) as r",
       "[$json.wa_message_id, $json.phone, $json.type, $json.text ?? null, $execution.id, $json.is_staff, JSON.stringify($json)]",
       (660, 80), **RETRY)

    code(wf, "Prepare", r"""
// Drops duplicates (Meta retries) and decides the first route.
return $input.all().filter(i => !i.json.r.duplicate).map(i => {
  const m = i.json.r;
  let route = 'continue';
  if (m.is_staff) route = 'staff';
  else if (m.bot_paused) route = 'paused';
  else if (m.opt) route = 'opt';
  else if (m.type === 'audio' && m.audio_id) route = 'audio';
  return { json: { ...m, route } };
});
""", (880, 80))

    wf.node("Mark Read + Typing", "n8n-nodes-base.httpRequest", 4.2, {
        "method": "POST",
        "url": "=" + GRAPH + "/{{ $json.phone_number_id }}/messages",
        "authentication": "predefinedCredentialType",
        "nodeCredentialType": "whatsAppApi",
        "sendBody": True,
        "specifyBody": "json",
        "jsonBody": "={{ JSON.stringify({ messaging_product: 'whatsapp', status: 'read', message_id: $json.wa_message_id, typing_indicator: { type: 'text' } }) }}",
        "options": {},
    }, (1100, -120), cred("whatsAppApi", CRED_WA), **CONTINUE)

    switch_expr(wf, "Route", 5, "['staff', 'paused', 'opt', 'audio', 'continue'].indexOf($json.route)", (1100, 80))

    # 0 staff
    wf.node("Run Staff Command", "n8n-nodes-base.executeWorkflow", 1.2, {
        "source": "database",
        "workflowId": wfref("staff"),
        "workflowInputs": {
            "mappingMode": "defineBelow",
            "value": {"wa_to": "={{ $json.wa_to }}", "text": "={{ $json.text || '' }}",
                      "phone_number_id": "={{ $json.phone_number_id }}"},
            "matchingColumns": [],
            "schema": [{"id": f, "displayName": f, "required": False, "defaultMatch": False, "display": True,
                        "canBeUsedToMatch": True, "type": "string", "removed": False}
                       for f in ("wa_to", "text", "phone_number_id")],
            "attemptToConvertTypes": False, "convertFieldsToString": True,
        },
        "mode": "each",
        "options": {"waitForSubWorkflow": True},
    }, (1340, -140))

    # 1 paused
    telegram(wf, "Forward To Staff",
             "'⏸️ Message from ' + ($json.patient_name || $json.profile_name || 'patient') + ' (' + $json.phone + '), bot is paused:\\n\\n'"
             " + ($json.type === 'audio' ? '[voice note]' : ($json.text || '[' + $json.type + ' message]'))"
             " + '\\n\\nReply: /reply ' + $json.wa_to + ' <message>   or   https://wa.me/' + $json.wa_to"
             " + '\\nResume bot: /resume ' + $json.wa_to",
             (1340, -20))

    # 2 opt (STOP / START)
    code(wf, "Opt Reply", JS_OUT + r"""
return $input.all().map(i => {
  const m = i.json;
  const body = m.opt === 'stop'
    ? "You're unsubscribed. We won't send you reminders. Reply START to turn them back on. You can still message us anytime."
    : "Welcome back! Appointment reminders are on again.";
  return { json: { phone_number_id: m.phone_number_id, payload: textMsg(m.wa_to, body) } };
});
""", (1340, 100))

    # 3 audio -> transcribe
    wf.node("Get Media URL", "n8n-nodes-base.httpRequest", 4.2, {
        "method": "GET",
        "url": "=" + GRAPH + "/{{ $json.audio_id }}",
        "authentication": "predefinedCredentialType",
        "nodeCredentialType": "whatsAppApi",
        "options": {},
    }, (1340, 240), cred("whatsAppApi", CRED_WA), **RETRY)
    wf.node("Download Voice Note", "n8n-nodes-base.httpRequest", 4.2, {
        "method": "GET",
        "url": "={{ $json.url }}",
        "authentication": "predefinedCredentialType",
        "nodeCredentialType": "whatsAppApi",
        "options": {"response": {"response": {"responseFormat": "file", "outputPropertyName": "audio"}}},
    }, (1560, 240), cred("whatsAppApi", CRED_WA), **RETRY)
    code(wf, "Name Audio File", r"""
const item = $input.item;
item.binary.audio.fileName = 'voice.ogg';
item.binary.audio.mimeType = 'audio/ogg';
item.binary.audio.fileExtension = 'ogg';
return item;
""", (1780, 240), per_item=True)
    wf.node("Transcribe", "n8n-nodes-base.httpRequest", 4.2, {
        "method": "POST",
        "url": "https://api.openai.com/v1/audio/transcriptions",
        "authentication": "predefinedCredentialType",
        "nodeCredentialType": "openAiApi",
        "sendBody": True,
        "contentType": "multipart-form-data",
        "bodyParameters": {"parameters": [
            {"parameterType": "formBinaryData", "name": "file", "inputDataFieldName": "audio"},
            {"name": "model", "value": "={{ $env.TRANSCRIBE_MODEL || 'gpt-4o-mini-transcribe' }}"},
            {"name": "prompt", "value": "A patient messaging a dental clinic in Hindi, English or Hinglish about appointments."},
        ]},
        "options": {},
    }, (2000, 240), cred("openAiApi", CRED_OPENAI), **RETRY)
    code(wf, "Use Transcript", r"""
return { json: { ...$('Prepare').item.json, text: $json.text || '', transcribed: true } };
""", (2220, 240), per_item=True)

    # 4 continue -> reminder replies / agent
    code(wf, "Route Message", r"""
return $input.all().map(i => {
  const m = i.json;
  let text = String(m.text || '').trim();
  let route = 'agent';
  const rem = m.reminder_appt;
  if (rem && (text === '1' || text === '2')) {
    if (text === '1') route = 'confirm';
    else text = `I want to reschedule my appointment on ${rem.label} with ${rem.doctor} (appointment_id ${rem.appointment_id}).`;
  }
  if (m.interactive_id && String(m.interactive_id).startsWith('slot|')) {
    const [, doc, st] = String(m.interactive_id).split('|');
    text = `[Selected slot] ${m.interactive_title || st} with ${m.interactive_desc || 'doctor ' + doc} (doctor_id ${doc}, starts_at ${st})`;
  }
  if (!text) text = `[The patient sent a ${m.type} message that cannot be read. Ask them to type their message or send a voice note.]`;
  return { json: { ...m, agent_text: text, route2: route } };
});
""", (2440, 80))
    switch_expr(wf, "Confirm Or Agent?", 2, "$json.route2 === 'confirm' ? 0 : 1", (2660, 80))

    pg(wf, "Confirm Appointment", "select fn_confirm_appointment($1, $2::int) as r, $3::jsonb as msg",
       "[$json.phone, $json.reminder_appt.appointment_id, JSON.stringify($json)]", (2880, -60))
    code(wf, "Confirm Reply", JS_OUT + r"""
return $input.all().map(i => {
  const { r, msg } = i.json;
  const body = r.ok
    ? `✅ Thank you! Your appointment on ${r.label} with ${r.doctor} is confirmed. See you then!`
    : 'Thanks for your reply! Our team will get back to you shortly.';
  return { json: { phone_number_id: msg.phone_number_id, payload: textMsg(msg.wa_to, body) } };
});
""", (3100, -60))

    pg(wf, "Load Clinic Context", "select fn_agent_context($1) as ctx, $2::jsonb as msg",
       "[$json.phone, JSON.stringify($json)]", (2880, 160), **RETRY)

    code(wf, "Build Prompt", "const TEMPLATE = " + json.dumps(prompt_text, ensure_ascii=False) + ";\n" + r"""
return $input.all().map(i => {
  const { ctx, msg } = i.json;
  const up = Array.isArray(ctx.upcoming) && ctx.upcoming.length
    ? ctx.upcoming.map(a => `appointment_id ${a.appointment_id}: ${a.label} with ${a.doctor} (${a.status})`).join('; ')
    : 'none';
  const vals = { ...ctx, upcoming: up, patient_name: ctx.patient_name || `not known yet (WhatsApp profile name: ${msg.profile_name || 'n/a'})` };
  const tpl = ctx.prompt_override || TEMPLATE;   // dashboard override wins
  const system = tpl.replace(/\{\{(\w+)\}\}/g, (_, k) => (vals[k] == null ? '' : String(vals[k])));
  return { json: { ...msg, system_prompt: system } };
});
""", (3100, 160))

    wf.node("AI Receptionist", "@n8n/n8n-nodes-langchain.agent", 3, {
        "promptType": "define",
        "text": "={{ $json.agent_text }}",
        "options": {
            "systemMessage": "={{ $json.system_prompt }}",
            "maxIterations": 8,
            "returnIntermediateSteps": True,
            "enableStreaming": False,
        },
    }, (3340, 160), **RETRY)
    wf.node("OpenAI Chat Model", "@n8n/n8n-nodes-langchain.lmChatOpenAi", 1.3, {
        "model": {"__rl": True, "mode": "id", "value": "={{ $env.OPENAI_MODEL }}"},
        "responsesApiEnabled": False,
        "options": {"temperature": 0.2, "maxRetries": 2, "timeout": 60000},
    }, (3200, 400), cred("openAiApi", CRED_OPENAI))
    wf.node("Chat Memory", "@n8n/n8n-nodes-langchain.memoryPostgresChat", 1.3, {
        "sessionIdType": "customKey",
        "sessionKey": "={{ $('Build Prompt').item.json.phone }}",
        "tableName": "n8n_chat_histories",
        "contextWindowLength": 12,
    }, (3340, 400), cred("postgres", CRED_PG))
    wf.connect("OpenAI Chat Model", "AI Receptionist", kind="ai_languageModel")
    wf.connect("Chat Memory", "AI Receptionist", kind="ai_memory")

    for idx, (tname, key, desc, fields) in enumerate(TOOLS):
        value, schema = {}, []
        for fname, fdesc in fields:
            if fdesc is None:
                value[fname] = "={{ $('Build Prompt').item.json.phone }}"
            else:
                value[fname] = "={{ $fromAI('" + fname + "', " + json.dumps(fdesc) + ", 'string') }}"
            schema.append({"id": fname, "displayName": fname, "required": False, "defaultMatch": False,
                           "display": True, "canBeUsedToMatch": True, "type": "string", "removed": False})
        wf.node(tname, "@n8n/n8n-nodes-langchain.toolWorkflow", 2.2, {
            "description": desc,
            "workflowId": wfref(key),
            "workflowInputs": {"mappingMode": "defineBelow", "value": value, "matchingColumns": [],
                               "schema": schema, "attemptToConvertTypes": False, "convertFieldsToString": False},
        }, (3480 + 140 * idx, 400))
        wf.connect(tname, "AI Receptionist", kind="ai_tool")

    code(wf, "Format Reply", JS_OUT + "const CONSENT = " + json.dumps(CONSENT) + ";\n" + r"""
function parseObs(o) {
  let v = o;
  for (let k = 0; k < 3 && typeof v === 'string'; k++) { try { v = JSON.parse(v); } catch (e) { break; } }
  if (Array.isArray(v)) v = v[0];
  if (v && v.json) v = v.json;
  if (v && typeof v.response === 'string') return parseObs(v.response);
  return v && typeof v === 'object' ? v : {};
}
const prompts = $('Build Prompt').all();
const out = [];
$input.all().forEach((it, i) => {
  const msg = prompts[i] ? prompts[i].json : prompts[0].json;
  let reply = String(it.json.output || '').trim()
    .replace(/\*\*(.+?)\*\*/g, '*$1*').replace(/^#+\s*/gm, '');
  if (!reply) reply = 'Sorry, could you say that again?';

  // Slots offered in this turn -> WhatsApp interactive list (cleared if a booking/change succeeded after).
  let offered = [];
  for (const s of (it.json.intermediateSteps || [])) {
    const tool = s.action && s.action.tool;
    const obs = parseObs(s.observation);
    if (tool === 'get_available_slots') offered = (obs.slots && obs.slots.length ? obs.slots : obs.next_available) || [];
    else if (['book_appointment', 'reschedule_appointment'].includes(tool)) offered = obs.ok ? [] : (obs.alternatives || []);
    else if (['cancel_appointment', 'handoff_to_human'].includes(tool)) offered = [];
  }

  const to = msg.wa_to, pid = msg.phone_number_id;
  if (msg.new_patient) out.push({ json: { phone_number_id: pid, payload: textMsg(to, CONSENT) } });

  if (offered.length && reply.length <= 1024) {
    out.push({ json: { phone_number_id: pid, payload: {
      messaging_product: 'whatsapp', recipient_type: 'individual', to, type: 'interactive',
      interactive: { type: 'list', body: { text: reply }, action: { button: 'Choose a slot', sections: [{
        title: 'Available slots',
        rows: offered.slice(0, 10).map(s => ({ id: `slot|${s.doctor_id}|${s.starts_at}`,
          title: String(s.label).slice(0, 24), description: String(s.doctor).slice(0, 72) })) }] } } } } });
  } else {
    for (const c of chunks(reply)) out.push({ json: { phone_number_id: pid, payload: textMsg(to, c) } });
  }
});
return out;
""", (3700, 160))

    wa_send(wf, "Send WhatsApp", (3960, 100))

    # wiring
    wf.connect("WhatsApp Trigger", "Normalize")
    wf.connect("Test Webhook", "Normalize")
    wf.connect("Normalize", "Message Or Status?")
    wf.connect("Message Or Status?", "Dedup + State", 0)
    wf.connect("Message Or Status?", "Log Failed Status", 1)
    wf.connect("Dedup + State", "Prepare")
    wf.connect("Prepare", "Mark Read + Typing")
    wf.connect("Prepare", "Route")
    wf.connect("Route", "Run Staff Command", 0)
    wf.connect("Route", "Forward To Staff", 1)
    wf.connect("Route", "Opt Reply", 2)
    wf.connect("Route", "Get Media URL", 3)
    wf.connect("Route", "Route Message", 4)
    wf.chain("Get Media URL", "Download Voice Note", "Name Audio File", "Transcribe", "Use Transcript", "Route Message")
    wf.connect("Opt Reply", "Send WhatsApp")
    wf.connect("Route Message", "Confirm Or Agent?")
    wf.connect("Confirm Or Agent?", "Confirm Appointment", 0)
    wf.connect("Confirm Or Agent?", "Load Clinic Context", 1)
    wf.chain("Confirm Appointment", "Confirm Reply", "Send WhatsApp")
    wf.chain("Load Clinic Context", "Build Prompt", "AI Receptionist", "Format Reply", "Send WhatsApp")
    return wf


# ================================================================== WF-03 reminders
def reminders():
    wf = Workflow("reminders")
    wf.node("Every Day 18:00 IST", "n8n-nodes-base.scheduleTrigger", 1.2,
            {"rule": {"interval": [{"field": "cronExpression", "expression": "0 18 * * *"}]}}, (0, 0))
    pg(wf, "Tomorrow's Bookings", "select * from fn_reminders_due()", None, (220, 0))
    code(wf, "Build Template", r"""
return $input.all().map(i => {
  const a = i.json;
  return { json: { ...a, phone_number_id: $env.WHATSAPP_PHONE_NUMBER_ID, payload: {
    messaging_product: 'whatsapp', to: a.wa_to, type: 'template',
    template: {
      name: $env.WA_REMINDER_TEMPLATE || 'appointment_reminder',
      language: { code: $env.WA_REMINDER_TEMPLATE_LANG || 'en' },
      components: [{ type: 'body', parameters: [
        { type: 'text', text: a.patient_name },
        { type: 'text', text: `${a.clinic_name} with ${a.doctor}` },
        { type: 'text', text: a.time_label } ] }] } } } };
});
""", (440, 0))
    wa_send(wf, "Send Reminder", (660, 0), onError="continueErrorOutput")
    pg(wf, "Mark Sent", "select fn_mark_reminder_sent($1::int)",
       "[$('Build Template').item.json.appointment_id]", (900, -80))
    pg(wf, "Log Failure", "select fn_log('reminders', 'warn', $1, 'reminder failed', $2::jsonb)",
       "[$('Build Template').item.json.phone, JSON.stringify({ appointment_id: $('Build Template').item.json.appointment_id, error: $json.error })]",
       (900, 100))
    wf.chain("Every Day 18:00 IST", "Tomorrow's Bookings", "Build Template", "Send Reminder")
    wf.connect("Send Reminder", "Mark Sent", 0)
    wf.connect("Send Reminder", "Log Failure", 1)
    return wf


# ================================================================== WF-04 summary
def summary():
    wf = Workflow("summary")
    wf.node("Every Day 08:00 IST", "n8n-nodes-base.scheduleTrigger", 1.2,
            {"rule": {"interval": [{"field": "cronExpression", "expression": "0 8 * * *"}]}}, (0, 0))
    pg(wf, "Build Summary", "select fn_daily_summary() as text", None, (220, 0))
    telegram(wf, "Send To Staff", "$json.text", (440, 0))
    wf.chain("Every Day 08:00 IST", "Build Summary", "Send To Staff")
    return wf


# ================================================================== WF-05 errors
def errors():
    wf = Workflow("errors")
    wf.node("Error Trigger", "n8n-nodes-base.errorTrigger", 1, {}, (0, 0))
    code(wf, "Extract", r"""
const e = $json.execution || {};
const t = $json.trigger || {};
const err = e.error || t.error || {};
return [{ json: {
  workflow: ($json.workflow && $json.workflow.name) || 'unknown',
  exec_id: e.id ? String(e.id) : null,
  url: e.url || null,
  node: e.lastNodeExecuted || (err.node && err.node.name) || null,
  message: String(err.message || err.description || 'Unknown error').slice(0, 800),
  mode: e.mode || null } }];
""", (220, 0))
    pg(wf, "Log + Find Patient", "select fn_log_error($1, $2, $3, $4, $5::jsonb) as r",
       "[$json.workflow, $json.node, $json.message, $json.exec_id, JSON.stringify($json)]", (440, 0))
    telegram(wf, "Alert Staff",
             "'🚨 n8n error in ' + $('Extract').item.json.workflow + '\\n'"
             " + 'Node: ' + ($('Extract').item.json.node || '?') + '\\n'"
             " + 'Error: ' + $('Extract').item.json.message + '\\n'"
             " + ($json.r.phone ? 'Patient: ' + $json.r.phone + ' (sent the fallback message)\\n' : '')"
             " + ($('Extract').item.json.url ? 'Execution: ' + $('Extract').item.json.url : '')",
             (660, 0), **CONTINUE)
    cond_if(wf, "Patient Waiting?", "!!$('Log + Find Patient').item.json.r.wa_to", (880, 0))
    code(wf, "Fallback Message", JS_OUT + r"""
const r = $('Log + Find Patient').first().json.r;
return [{ json: { phone_number_id: $env.WHATSAPP_PHONE_NUMBER_ID,
  payload: textMsg(r.wa_to, 'Sorry, something went wrong — our staff will reply shortly.') } }];
""", (1100, -80))
    wa_send(wf, "Send Fallback", (1320, -80))
    wf.chain("Error Trigger", "Extract", "Log + Find Patient", "Alert Staff", "Patient Waiting?")
    wf.connect("Patient Waiting?", "Fallback Message", 0)
    wf.connect("Fallback Message", "Send Fallback")
    return wf


# ================================================================== WF-06 staff
def staff():
    wf = Workflow("staff")
    wf.node("When called by the router", "n8n-nodes-base.executeWorkflowTrigger", 1.1,
            {"inputSource": "workflowInputs",
             "workflowInputs": {"values": [{"name": f, "type": "string"} for f in ("wa_to", "text", "phone_number_id")]}},
            (0, 0))
    code(wf, "Parse", r"""
const text = String($json.text || '').trim();
const m = text.match(/^\/reply\s+(\+?\d[\d\s-]{7,})\s+([\s\S]+)$/i);
return [{ json: { ...$json, text, is_reply: !!m,
  reply_to: m ? m[1].replace(/\D/g, '') : null, reply_text: m ? m[2].trim() : null } }];
""", (220, 0))
    cond_if(wf, "Is /reply?", "$json.is_reply", (440, 0))
    code(wf, "Relay To Patient", JS_OUT + r"""
const j = $('Parse').first().json;   // input here is the Log Relay row, so read the parsed command explicitly
return [
  { json: { phone_number_id: j.phone_number_id, payload: textMsg(j.reply_to, j.reply_text) } },
  { json: { phone_number_id: j.phone_number_id, payload: textMsg(j.wa_to, `✉️ Sent to +${j.reply_to}.`) } },
];
""", (660, -100))
    pg(wf, "Run Command", "select fn_staff_command($1, $2) as reply",
       "[$json.text, '+' + $json.wa_to]", (660, 100))
    code(wf, "Reply To Staff", JS_OUT + r"""
const p = $('Parse').first().json;
return chunks($json.reply).map(c => ({ json: { phone_number_id: p.phone_number_id, payload: textMsg(p.wa_to, c) } }));
""", (880, 100))
    pg(wf, "Log Relay", "select fn_log('staff-commands', 'info', $1, 'staff replied to patient', $2::jsonb)",
       "['+' + $('Parse').first().json.reply_to, JSON.stringify({ staff: '+' + $('Parse').first().json.wa_to, text: $('Parse').first().json.reply_text })]",
       (880, -100))
    wa_send(wf, "Send WhatsApp", (1120, 0))
    wf.chain("When called by the router", "Parse", "Is /reply?")
    wf.connect("Is /reply?", "Log Relay", 0)
    wf.connect("Is /reply?", "Run Command", 1)
    wf.connect("Log Relay", "Relay To Patient")
    wf.connect("Relay To Patient", "Send WhatsApp")
    wf.chain("Run Command", "Reply To Staff", "Send WhatsApp")
    return wf


# ================================================================== WF-07 admin API (dashboard backend)
def admin(prompt_text):
    wf = Workflow("admin")
    wf.node("Dashboard API", "n8n-nodes-base.webhook", 2,
            {"httpMethod": "POST", "path": "clinic-admin", "authentication": "headerAuth",
             "responseMode": "responseNode", "options": {}},
            (0, 0), cred("httpHeaderAuth", CRED_ADMIN),
            webhookId=str(uuid.uuid5(NS, "admin/webhook")))
    code(wf, "Attach Default Prompt", "const DEFAULT_PROMPT = " + json.dumps(prompt_text, ensure_ascii=False) + ";\n" + r"""
const body = $json.body && typeof $json.body === 'object' ? $json.body : {};
return [{ json: { request: body, default_prompt: body.action === 'get_prompt' ? DEFAULT_PROMPT : null } }];
""", (220, 0))
    pg(wf, "admin_api", "select admin_api($1::jsonb, $2) as r",
       "[JSON.stringify($json.request), $json.default_prompt]", (440, 0), **CONTINUE)
    wf.node("Respond", "n8n-nodes-base.respondToWebhook", 1.1, {
        "respondWith": "json",
        "responseBody": "={{ JSON.stringify($json.r || { ok: false, error: $json.error || 'Database error' }) }}",
        "options": {"responseHeaders": {"entries": [{"name": "Cache-Control", "value": "no-store"}]}},
    }, (660, 0))
    wf.chain("Dashboard API", "Attach Default Prompt", "admin_api", "Respond")
    return wf


def main():
    OUT.mkdir(exist_ok=True)
    prompt = (ROOT / "prompts" / "receptionist.md").read_text(encoding="utf8")
    built = {
        "slots": tool_slots(), "book": tool_book(), "find": tool_find(), "resched": tool_resched(),
        "cancel": tool_cancel(), "handoff": tool_handoff(), "router": router(prompt),
        "reminders": reminders(), "summary": summary(), "errors": errors(), "staff": staff(),
        "admin": admin(prompt),
    }
    for key, wf in built.items():
        data = wf.to_json(error_workflow=(key != "errors"))
        (OUT / FILES[key]).write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf8")
        print(f"wrote workflows/{FILES[key]}  ({len(wf.nodes)} nodes)")


if __name__ == "__main__":
    main()
