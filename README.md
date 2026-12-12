# WhatsApp AI Receptionist for Clinics

**An AI receptionist on a clinic's own WhatsApp number.** It answers patients in English, Hindi or Hinglish, by text or voice note. It books, reschedules and cancels real appointments, reminds patients the day before, and hands over to staff whenever a human is needed. It is built on self-hosted **n8n**, the **Meta WhatsApp Cloud API**, **OpenAI**, **Postgres** and **Google Calendar**.

<img width="1913" height="986" alt="image" src="https://github.com/user-attachments/assets/4b8fb197-5bc7-42e0-bdfb-d5b0794705f2" />
<img width="1913" height="985" alt="image" src="https://github.com/user-attachments/assets/c1ad3d72-fcda-4300-a7bc-96b1582bb853" />
<img width="1911" height="985" alt="image" src="https://github.com/user-attachments/assets/cd480527-ab41-4c97-9ff7-b568f04d2111" />



<img width="1916" height="1145" alt="image" src="https://github.com/user-attachments/assets/948c2bb5-4b2f-4b85-8504-4a73b682bdc9" />
<img width="1269" height="932" alt="image" src="https://github.com/user-attachments/assets/7961f09a-90d8-4819-a389-78473a578780" />


<img width="1385" height="1140" alt="image" src="https://github.com/user-attachments/assets/31f43a0b-a41b-4024-8bb7-4e636c3a218e" />
<img width="1668" height="944" alt="image" src="https://github.com/user-attachments/assets/b2cf26ec-296c-49d5-9ab4-6d1c30b53810" />
<img width="1912" height="982" alt="image" src="https://github.com/user-attachments/assets/66c46ec7-4200-4122-a4ae-7f510112e9d3" />
<img width="1913" height="981" alt="image" src="https://github.com/user-attachments/assets/38beea7f-3ed9-47d1-b9aa-4f2c79f57d24" />
<img width="1910" height="988" alt="image" src="https://github.com/user-attachments/assets/a9bc889c-3de6-4282-9cca-47af759ec018" />
<img width="1888" height="986" alt="image" src="https://github.com/user-attachments/assets/ff760ed2-d869-4b9a-9540-4be600d18712" />







> Demo clinic: **Sunrise Dental Clinic** (fictional). 2 doctors, Mon–Sat 10:00–14:00 and 17:00–20:00, 30-minute slots, closed Sundays.

## 📚 Documentation

| Document | For | What's inside |
|---|---|---|
| **[PROJECT.md](PROJECT.md)** | Clinic owners, staff, doctors | Product guide: features, example patient and staff chats, Google Calendar, Telegram alerts, the dashboard, scope, going live, FAQ |
| **[docs/architecture.md](docs/architecture.md)** | Developers | Flow diagram, design decisions, data model, workflow list |
| **[docs/setup.md](docs/setup.md)** | Developers / ops | Env vars, credentials, database, deploy, tests, dashboard, staff commands |
| **[prompts/receptionist.md](prompts/receptionist.md)** | Anyone tuning behaviour | The receptionist's system prompt (clinic data is injected per message) |

---

## The problem

Small clinics lose bookings on WhatsApp. Messages arrive after hours, the front desk is busy with patients in the room, and the same questions about timings, fees and parking get answered fifty times a day. Forgotten appointments turn into no-shows.

## What it does

| | Feature | Details |
|---|---|---|
| 💬 | **Answers FAQs** | Timings, address, fees, doctors, services, parking, insurance, all from the clinic's own data and never invented |
| 📅 | **Books appointments** | Understands "kal shaam 5 baje" and checks real free slots, which it offers as a tappable WhatsApp list. It confirms, collects the patient's name and reason, and saves to Postgres **and** Google Calendar |
| 🔁 | **Reschedules and cancels** | Only the patient's own bookings, found by their phone number, and always after a yes/no confirmation |
| 🎤 | **Understands voice notes** | Transcribed, then handled like text, in Hindi, English or Hinglish |
| ⏰ | **Sends reminders** | Daily at 6 PM using an approved template. The patient replies **1** to confirm or **2** to reschedule |
| 🙋 | **Hands off to a human** | For emergencies, medical questions, complaints or when unsure. It pauses itself for that patient, alerts staff on Telegram, and staff reply from the clinic number with `/reply` |
| ☀️ | **Sends a daily summary** | At 8 AM on Telegram: today's list by doctor, yesterday's cancellations, no-shows and handoffs |
| 🧑‍💼 | **Staff commands** | `/today`, `/resume`, `/block`, `/reply`, sent from whitelisted staff WhatsApp numbers |
| 🖥️ | **Admin dashboard** | At `/dashboard`, behind a password. Shows the schedule and chat transcripts, can pause or resume the bot, and lets staff edit appointments, patients, doctors, hours, holidays, the FAQ and the bot prompt. Every change is recorded in the activity log |

It also handles WhatsApp's duplicate deliveries (each message is processed once), STOP/START opt-out, a one-time privacy notice, and photos or stickers (it asks the patient to type instead).

👉 See **[PROJECT.md](PROJECT.md)** for full example conversations.

## Stack

| Purpose | Tool |
|---|---|
| Orchestration | **n8n** (self-hosted, Docker): AI Agent node and sub-workflow tools |
| Channel | **Meta WhatsApp Cloud API**, directly (no BSP) |
| LLM | **OpenAI** `gpt-5.4-nano`, temperature 0.2 (set by env `OPENAI_MODEL`) |
| Voice notes | OpenAI `gpt-4o-mini-transcribe` |
| Memory | n8n Postgres Chat Memory, keyed by the patient's phone, last 12 messages |
| Database | **Postgres**: the single source of truth for slots and bookings |
| Calendar | **Google Calendar**: a mirror so doctors see their day |
| Alerts | **Telegram** |
| Edge | **Caddy**: HTTPS, and the password-protected dashboard |

## How it works

```
Patient ─▶ WhatsApp ─▶ n8n router ─▶ dedup · staff? · paused? · voice note → transcript
                                   └▶ AI Agent (OpenAI) ◀──▶ tools: slots · book · find · reschedule · cancel · handoff
                                                              │          │
                                                          Postgres   Google Calendar · Telegram
                                   ◀── reply (text, or a slot list) ──┘
Schedules: 18:00 reminders · 08:00 daily summary        Errors: Telegram alert + apology to the patient
```

The full Mermaid diagram and data model are in **[docs/architecture.md](docs/architecture.md)**.

## Quick start

Prerequisites: n8n with Postgres running (see `../00-setup-guide.md`), a `.env` one folder up, and the WhatsApp and Google Calendar credentials created in n8n. Details are in **[docs/setup.md](docs/setup.md)**.

```bash
bash scripts/apply-sql.sh            # schema, seed data, functions (idempotent)
python scripts/deploy.py             # build + deploy + activate all workflows, create missing credentials
bash scripts/setup-dashboard-server.sh && bash scripts/deploy-dashboard.sh   # admin dashboard (one-time + publish)
bash tests/run.sh                    # 14 automated acceptance checks
```

## Design decisions: what I deliberately did not use

- **Twilio, WATI, AiSensy or any other BSP.** Meta's Cloud API is used directly: no per-message markup, no lock-in, and the clinic owns its number and data. If a client already pays for a BSP, the workflows can be pointed at it.
- **Unofficial WhatsApp libraries** (Baileys, whatsapp-web.js, Evolution API). They automate a personal account, break WhatsApp's terms and get numbers banned.
- **A vector database** (Pinecone etc.). A clinic's knowledge base fits on one page. It lives in Postgres (`clinic.faq_markdown`) and is injected into the prompt. The upgrade path for a large knowledge base is **pgvector** in the same Postgres.
- **Google Calendar as the availability source.** Postgres decides availability, and a unique index makes double booking impossible even when two patients tap the same slot at once. Calendar is written after the booking commits, so quotas or outages never lose a booking.
- **A separate backend service.** Everything runs in n8n plus SQL functions: one thing to deploy and monitor.
- **Medical advice.** The assistant never diagnoses or suggests medicines. Emergency words trigger the emergency message and a human handoff.

## Reliability

- **Retries:** every OpenAI, WhatsApp, Calendar and Telegram call retries 3 times with backoff.
- **Deduplication:** WhatsApp webhook retries are de-duplicated on the message id.
- **Error workflow on every workflow:** it sends a Telegram alert (workflow, node, error, execution link), writes to `event_log`, and sends the waiting patient *"Sorry, something went wrong — our staff will reply shortly."*
- **Time:** all times are `timestamptz`, and all logic runs in Asia/Kolkata.
- **Audit trail:** bookings, cancellations, reschedules, handoffs, opt-outs, staff actions and dashboard edits all go to `event_log`.
- **No secrets in the workflow JSON:** credentials are referenced by name. The dashboard API only accepts listed tables and bound parameters.

## Acceptance tests

| # | Scenario | Result |
|---|---|---|
| 1 | "Hi, timings kya hai?" → correct hours in Hinglish | ✅ automated |
| 2 | Hindi voice note "kal shaam…" → real evening slots | ✅ verified with text; a real voice note needs a phone |
| 3 | Pick a slot → row in `appointment` + Google Calendar event | ✅ |
| 4 | Two patients book the same slot at once → one wins, the other gets alternatives | ✅ automated (parallel DB sessions) |
| 5 | "Mera appointment cancel karo" → finds, confirms, cancels in DB + Calendar | ✅ |
| 6 | Bleeding → emergency text, bot paused, Telegram alert, silence, `/resume` | ✅ automated |
| 7 | Sunday / holiday → "closed" + next working day | ✅ automated |
| 8 | Same webhook twice → processed once | ✅ automated |
| 9 | Reminder template arrives | ⏳ waiting for Meta to approve `appointment_reminder`; the "1" confirm reply is tested |
| 10 | Broken OpenAI key → patient fallback + Telegram alert | ✅ |

Run `bash tests/run.sh` for the automated set (14 checks).

## Project layout

| Path | Contents |
|---|---|
| [`PROJECT.md`](PROJECT.md) | Product guide for non-technical readers |
| [`docs/architecture.md`](docs/architecture.md) | Mermaid flow, design decisions, data model |
| [`docs/setup.md`](docs/setup.md) | Credentials, env vars, deploy, tests, dashboard |
| [`prompts/receptionist.md`](prompts/receptionist.md) | System prompt (clinic data injected per message) |
| [`workflows/`](workflows/) | All 12 n8n workflows (generated, don't hand-edit) |
| [`sql/001_schema.sql`](sql/001_schema.sql) | Tables, enum, the no-double-booking index |
| [`sql/002_seed.sql`](sql/002_seed.sql) | Sunrise Dental: doctors, hours, FAQ, holiday |
| [`sql/003_functions.sql`](sql/003_functions.sql) | Availability, booking, reschedule, cancel, handoff, staff commands, summary |
| [`sql/004_admin.sql`](sql/004_admin.sql) | `admin_api()`: dashboard backend (allowed tables only, audited writes) |
| [`dashboard/index.html`](dashboard/index.html) | Admin page (single file, no external scripts) |
| [`infra/Caddyfile`](infra/Caddyfile) | HTTPS, dashboard basic auth, admin API proxy |
| [`scripts/build_workflows.py`](scripts/build_workflows.py) | Single source for every workflow JSON |
| [`scripts/deploy.py`](scripts/deploy.py) | Creates credentials, deploys and activates workflows via the n8n API |
| [`scripts/apply-sql.sh`](scripts/apply-sql.sh) | Applies `sql/` to the `app` database |
| [`scripts/setup-dashboard-server.sh`](scripts/setup-dashboard-server.sh), [`scripts/deploy-dashboard.sh`](scripts/deploy-dashboard.sh) | Dashboard server setup and publish |
| [`tests/run.sh`](tests/run.sh), [`tests/send.py`](tests/send.py), [`tests/check.py`](tests/check.py) | Automated acceptance checks and helpers |
| [`tests/sample-webhooks/`](tests/sample-webhooks/) | Text, audio, list reply, failed and delivered status, duplicate |

## What I'd add for production

- **The clinic's own number and Meta Business Verification**, a production system-user token and an approved display name.
- **A shared staff inbox** (Chatwoot or similar), so handoffs land there instead of in Telegram plus `/reply`.
- **Multi-clinic support:** resolve `clinic_id` from the receiving phone number, so one deployment serves many clinics.
- **No-show automation:** an automatic "missed you, rebook?" template after a `no_show`.
- **Payments:** UPI deposit links for high-value treatments, to cut no-shows.
- **Two-way calendar sync,** so dashboard edits move Google Calendar events too.
- **Observability:** dashboards on `event_log` (Metabase or Grafana), cost per conversation and handoff rate.
- **Evaluation:** a regression set of anonymised real conversations, run against every prompt or model change.
- **Backups and staging:** nightly `pg_dump` off the box (S3), and a staging n8n for workflow changes.
- **Model routing:** keep `gpt-5.4-nano` for FAQs and send complex booking chains to a stronger model if accuracy needs it.
