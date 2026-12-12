> 📚 [README](../README.md) · [Product guide](../PROJECT.md) · [Architecture](architecture.md) · **Setup** · [Bot prompt](../prompts/receptionist.md)

# Setup

Assumes n8n is running with Postgres (database `app`) as described in [`00-setup-guide.md`](../../00-setup-guide.md).

## 1. Environment variables

**Local `.env`** (one folder above this project; the scripts read it):

| Variable | Used for |
|---|---|
| `N8N_HOST`, `N8N_API_KEY` | deploy and test scripts (n8n public API) |
| `POSTGRES_PASSWORD` | creating the "Clinic Postgres (app)" credential |
| `OPENAI_API_KEY` | creating the "OpenAI" credential |
| `TELEGRAM_BOT_TOKEN` | creating the "Telegram Alerts" credential |
| `TEST_WEBHOOK_SECRET` | the test entry point's header auth (any random string) |
| `TEST_PATIENT_NUMBER` | sender used by `tests/` (must be verified on the Meta test app) |
| `WHATSAPP_WABA_ID`, `WHATSAPP_PHONE_NUMBER_ID` | test payloads |

**n8n container** (`~/n8n/.env` on the server, passed through `docker-compose.yml`):

| Variable | Value |
|---|---|
| `N8N_BLOCK_ENV_ACCESS_IN_NODE` | `false` (lets workflows read the variables below) |
| `OPENAI_MODEL` | `gpt-5.4-nano` (cheapest model with tool calling on this key) |
| `TRANSCRIBE_MODEL` | `gpt-4o-mini-transcribe` |
| `STAFF_NUMBERS` | comma-separated staff WhatsApp numbers, digits only, e.g. `917808263676` |
| `WHATSAPP_PHONE_NUMBER_ID` | sender for reminders and fallbacks |
| `TELEGRAM_ALERT_CHAT_ID` | where alerts and summaries go |
| `WA_GRAPH_VERSION` | `v23.0` |
| `WA_REMINDER_TEMPLATE`, `WA_REMINDER_TEMPLATE_LANG` | `appointment_reminder`, `en` |

After changing them: `cd ~/n8n && sudo docker compose up -d n8n`.

## 2. Credentials in n8n

| Name (must match exactly) | Type | How it's created |
|---|---|---|
| WhatsApp account | WhatsApp API | by hand: permanent system-user token + WABA ID |
| WhatsApp OAuth account | WhatsApp OAuth (trigger) | by hand: Meta App ID + App Secret |
| Google Calendar account | Google Calendar OAuth2 | by hand: Client ID/Secret, then click **Connect** |
| Clinic Postgres (app) | Postgres | `deploy.py` (host `postgres`, db `app`, user `n8n`) |
| OpenAI | OpenAI | `deploy.py` |
| Telegram Alerts | Telegram | `deploy.py` |
| Clinic Test Webhook | Header Auth (`X-Test-Secret`) | `deploy.py` |

No secret is stored in the workflow JSON. Nodes reference credentials by name, and `deploy.py` swaps in the ids.

## 3. Database

```bash
bash scripts/apply-sql.sh        # 001_schema → 002_seed → 003_functions (all idempotent)
```

To give each doctor their own Google Calendar, set `doctor.google_calendar_id` to that calendar's ID. It defaults to `primary`, the account's own calendar.

## 4. Deploy (import order handled for you)

```bash
python scripts/deploy.py
```

This regenerates `workflows/*.json` from `scripts/build_workflows.py`, creates missing credentials and upserts workflows **by name** in dependency order: error handler → tools → staff → router → reminders → summary. It sets WF-05 as every workflow's error workflow, deactivates any other active workflow with a WhatsApp Trigger, and activates everything.

Activating the router makes n8n register its webhook URL on the Meta app. The WABA must also be subscribed to the app; this is a one-time step:

```bash
curl -X POST "https://graph.facebook.com/v23.0/$WHATSAPP_WABA_ID/subscribed_apps" -H "Authorization: Bearer $WHATSAPP_ACCESS_TOKEN"
```

**Manual import instead?** Import the JSON files in the order above. In each node, pick the credential with the same name. In WF-01's six tool nodes and in "Run Staff Command", re-select the target workflow. Set WF-05 as the error workflow in each workflow's settings.

**Editing the prompt:** change [`prompts/receptionist.md`](../prompts/receptionist.md), then run `python scripts/deploy.py`. The prompt is embedded into WF-01's "Build Prompt" node.

## 5. Test

```bash
bash tests/run.sh                                # 14 automated checks (FAQ, holiday, dedup, race, emergency, staff, /reply)
python tests/send.py text --text "kal shaam appointment chahiye"   # send any single message
```

The test entry point is `POST https://<N8N_HOST>/webhook/clinic-test-inbound` with header `X-Test-Secret`, and it takes a raw Meta webhook body (see `tests/sample-webhooks/`). Replies really go out on WhatsApp, so the sender must be a verified test number.

By hand, from your phone:
- **Voice note** (test 2): send a Hindi voice note to the test number.
- **Reminders** (test 9): needs the `appointment_reminder` template to be **approved**. Book a slot for tomorrow, open "Clinic WF-03 reminders" and click **Execute workflow**.
- **Daily summary**: open "Clinic WF-04 daily-summary" and click **Execute workflow**.

## Staff numbers

Add, rename or deactivate staff in **Dashboard → Clinic setup → Staff**, using E.164 numbers such as `+919876543210`. Changes take effect from the next message, with no restart. These are stored in the `staff_member` table. The `STAFF_NUMBERS` env var on the n8n container still works as a fallback. A staff number always gets command replies, never the patient assistant, so test patient flows from a different number.

## Staff commands (from a staff number)

| Command | Effect |
|---|---|
| `/today` | today's appointments by doctor |
| `/resume 9198xxxxxxxx` | turn the bot back on for a patient |
| `/block 2026-12-25 [reason]` | close the clinic on a date; lists bookings that need moving |
| `/reply 9198xxxxxxxx <message>` | reply to a patient from the clinic number (during a handoff) |

## Admin dashboard (`https://<N8N_HOST>/dashboard/`)

- **Login:** browser basic auth with `DASHBOARD_USER` / `DASHBOARD_PASSWORD` from your local `.env`. To change the password, edit `.env`, then run `bash scripts/setup-dashboard-server.sh && bash scripts/deploy-dashboard.sh`.
- **Pages:** Overview (stats, next 7 days, patients waiting for staff, recent activity), Appointments, Conversations (transcripts, pause/resume, clear memory), Patients, Doctors, Working hours, Holidays, Clinic info & FAQ, Bot prompt, Activity log, Inbound messages, raw chat memory.
- **How it works:**
  - Caddy serves `dashboard/index.html` from `~/n8n/dashboard`.
  - `POST /dashboard/api` is proxied to the n8n webhook of **Clinic WF-07 admin-api**, and Caddy adds the `X-Admin-Secret` header (credential "Clinic Admin API"). That workflow runs `select admin_api(request)` (`sql/004_admin.sql`).
  - Only tables in `admin_tables()` are reachable, identifiers are quoted, values are bound, and every write lands in `event_log` with workflow `dashboard`.
  - Calling `/webhook/clinic-admin` directly returns 404.
- **Prompt override:** saving a custom prompt stores it in `app_setting.receptionist_prompt`, and it is used from the next message. "Reset to default" goes back to `prompts/receptionist.md`.
- **Appointment edits** change the database only. They do not move Google Calendar events or message the patient; ask the bot or the patient for that.
- **Publish page changes:** `bash scripts/deploy-dashboard.sh`.
