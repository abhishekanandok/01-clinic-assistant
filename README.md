# WhatsApp AI Receptionist for Clinics (n8n)

An AI receptionist that answers patients on WhatsApp, in English, Hindi or Hinglish, by text or voice note. It books, reschedules and cancels real appointments, sends reminders, and hands over to staff when it should.

Demo clinic: **Sunrise Dental Clinic** (fictional), 2 doctors, Mon–Sat 10:00–14:00 and 17:00–20:00, 30-minute slots.

## The problem

Small clinics lose bookings on WhatsApp. Messages arrive after hours, the front desk is busy with patients in the room, and the same questions (timings, fees, parking) are answered fifty times a day. Missed reminders mean no-shows.

## The solution

A receptionist on the clinic's own WhatsApp number that:

1. **Answers FAQs** (timings, address, fees, doctors, services, parking, insurance) only from the clinic's own data, never invented.
2. **Books appointments** from natural language ("kal shaam 5 baje"). It checks real free slots, offers 2–3 as a tappable WhatsApp list, confirms, collects name and reason, and saves to Postgres **and** Google Calendar.
3. **Reschedules and cancels**, only the patient's own bookings, found by their phone number, after a yes/no confirmation.
4. **Sends reminders** the day before with an approved template. The patient replies "1" to confirm or "2" to reschedule.
5. **Hands off to a human** for emergencies, medical questions, complaints, or when unsure. It pauses itself for that patient, alerts staff on Telegram, and staff can reply from the clinic number with `/reply`.
6. **Daily summary** to staff on Telegram at 8 AM: today's list by doctor, yesterday's cancellations, no-shows and handoffs.

7. **Admin dashboard** at `/dashboard`, behind a password. Staff see today's schedule and who is waiting for a human, read chat transcripts, pause and resume the bot, and edit appointments, patients, doctors, working hours, holidays, the clinic FAQ and the bot's prompt. Every change is live and recorded in the audit log.

It also handles voice notes (transcribed), Meta webhook retries (dedup), STOP/START opt-out, a one-time privacy notice, and staff commands (`/today`, `/resume`, `/block`, `/reply`).

## Stack

| Purpose | Tool |
|---|---|
| Orchestration | **n8n** (self-hosted, Docker) using the AI Agent node and sub-workflow tools |
| Channel | **Meta WhatsApp Cloud API**, directly |
| LLM | **OpenAI** `gpt-5.4-nano`, temperature 0.2 (model set by env `OPENAI_MODEL`) |
| Voice notes | OpenAI `gpt-4o-mini-transcribe` |
| Memory | n8n Postgres Chat Memory, keyed by the patient's phone, last 12 messages |
| Database | **Postgres**: single source of truth for slots and bookings |
| Calendar | **Google Calendar**: a mirror, so doctors see their day |
| Alerts | **Telegram** |

See [docs/architecture.md](docs/architecture.md) for the flow diagram and data model, and [docs/setup.md](docs/setup.md) to run it.

## What I deliberately did not use

- **Twilio, WATI, AiSensy or any BSP.** Meta's Cloud API is used directly, with no per-message markup and no vendor lock-in, and the clinic owns its number and data. If a client already pays for a BSP, the same workflows can be pointed at it.
- **Unofficial WhatsApp libraries** (Baileys, whatsapp-web.js, Evolution API). They automate a personal WhatsApp account, which breaks WhatsApp's terms and gets numbers banned. They are not something to put in front of a paying clinic.
- **A vector database** (Pinecone etc.). A clinic's knowledge base is one page. It lives in Postgres (`clinic.faq_markdown`) and is injected into the prompt, which is cheaper, simpler and exact. For a large knowledge base, the upgrade is **pgvector** in the same Postgres.
- **Google Calendar as the availability source.** Postgres decides availability, and a unique index makes double-booking impossible even when two patients tap the same slot at once. Calendar is written after the booking commits, so Calendar API quotas or outages never lose a booking.
- **A separate backend service.** Everything runs inside n8n plus SQL functions, so there is one thing to deploy and monitor.
- **Medical advice.** The assistant never diagnoses or suggests medicines. Emergency words trigger the emergency message and a human handoff.

## Reliability

- Every OpenAI, WhatsApp, Calendar and Telegram call retries 3 times with backoff.
- Meta webhook retries are de-duplicated on the WhatsApp message id.
- **Error workflow** on every workflow: it sends a Telegram alert (workflow, node, error, execution link), writes to `event_log`, and sends the waiting patient "Sorry, something went wrong — our staff will reply shortly."
- All times are `timestamptz`, and all logic runs in Asia/Kolkata.
- Bookings, cancellations, reschedules, handoffs, opt-outs and staff actions are all written to `event_log`.
- There are no secrets in the workflow JSON; credentials are referenced by name.

## Acceptance tests

| # | Scenario | Result |
|---|---|---|
| 1 | "Hi, timings kya hai?" → correct hours in Hinglish | ✅ automated |
| 2 | Hindi voice note "kal shaam…" → real evening slots | ✅ same flow verified with text; voice needs a phone |
| 3 | Pick a slot → row in `appointment` + Google Calendar event | ✅ |
| 4 | Two patients book the same slot at once → one wins, the other gets alternatives | ✅ automated (parallel DB sessions) |
| 5 | "Mera appointment cancel karo" → finds it, confirms, cancels in DB + Calendar | ✅ |
| 6 | Bleeding → emergency text, bot paused, Telegram alert, silence, `/resume` | ✅ automated |
| 7 | Sunday / holiday → "closed" + next working day | ✅ automated |
| 8 | Same webhook twice → processed once | ✅ automated |
| 9 | Reminder template arrives | ⏳ waiting for Meta to approve `appointment_reminder`; the reply "1" confirm path is tested |
| 10 | Broken OpenAI key → patient fallback + Telegram alert | ✅ |

`bash tests/run.sh` runs the automated set (13 checks).

## Project layout

```
workflows/*.json          all 12 workflows (generated by scripts/build_workflows.py)
sql/001_schema.sql        tables, enum, the no-double-booking index
sql/002_seed.sql          Sunrise Dental: doctors, hours, FAQ, holiday
sql/003_functions.sql     availability, booking, reschedule, cancel, handoff, staff commands, summary
sql/004_admin.sql         admin_api(): dashboard backend that only allows listed tables and logs every write
dashboard/index.html      admin page (single file, no external scripts)
infra/Caddyfile           HTTPS, /dashboard basic auth, admin API proxy
prompts/receptionist.md   system prompt (clinic data injected per message)
scripts/deploy.py         creates credentials, deploys + activates workflows via the n8n API
scripts/apply-sql.sh      applies sql/ to the app database
docs/architecture.md      Mermaid flow + data model
docs/setup.md             credentials, env vars, import order, manual tests
tests/sample-webhooks/    text, audio, list reply, failed status, delivered status, duplicate
tests/run.sh              automated acceptance checks
```

## What I'd add for production

- **The clinic's own number and Meta Business Verification**, a production system-user token, and a WhatsApp Business display name.
- **Staff inbox:** a Chatwoot (or similar) integration so handoffs land in a shared inbox instead of Telegram plus `/reply`.
- **Multi-clinic:** a `clinic_id` resolved from the receiving phone number, so one deployment serves many clinics.
- **No-show automation:** mark `completed` / `no_show` from the doctor's day view, with an automatic "missed you, rebook?" template.
- **Payments:** UPI deposit links for high-value treatments to cut no-shows.
- **Observability:** `event_log` dashboards (Metabase or Grafana), cost per conversation, and handoff rate.
- **Evaluation:** a regression set of real (anonymised) conversations run against prompt and model changes before deploying.
- **Backups:** nightly `pg_dump` off the box (S3), plus a staging n8n for workflow changes.
- **A bigger model on hard turns:** keep `gpt-5.4-nano` for FAQs and route complex booking chains to a stronger model if accuracy needs it.
