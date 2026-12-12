> 📚 [README](../README.md) · [Product guide](../PROJECT.md) · **Architecture** · [Setup](setup.md) · [Bot prompt](../prompts/receptionist.md)

# Architecture

## Message flow

```mermaid
flowchart TD
    P([Patient on WhatsApp]) -->|text / voice note / list tap| META[Meta WhatsApp Cloud API]
    META -->|webhook, signed| TRIG[WF-01 WhatsApp Trigger<br/>responds 200 immediately]
    TEST[Test Webhook<br/>X-Test-Secret] -.-> NORM
    TRIG --> NORM[Normalize<br/>phone → E.164, type, text, ids]
    NORM -->|status = failed| LOGS[(event_log)]
    NORM -->|message| DEDUP[fn_wa_inbound<br/>dedup · state · patient upsert]
    DEDUP -->|duplicate| STOP1([stop])
    DEDUP --> READ[Mark read + typing indicator]
    DEDUP --> ROUTE{Route}
    ROUTE -->|staff number| WF06[WF-06 staff-commands<br/>/today /resume /block /reply]
    ROUTE -->|bot paused| TG1[Telegram: forward to staff]
    ROUTE -->|STOP / START| OPT[opt-out reply]
    ROUTE -->|voice note| AUDIO[download media → gpt-4o-mini-transcribe]
    ROUTE -->|text| RM
    AUDIO --> RM{Reminder reply 1/2?}
    RM -->|1| CONF[fn_confirm_appointment]
    RM -->|else| CTX[fn_agent_context<br/>clinic, FAQ, doctors, date table]
    CTX --> AGENT[AI Agent<br/>OpenAI gpt-5.4-nano, temp 0.2<br/>Postgres chat memory, 12 msgs]
    AGENT <-->|Call n8n Workflow Tool| TOOLS
    subgraph TOOLS [WF-02 tool sub-workflows]
      T1[get_available_slots]
      T2[book_appointment]
      T3[find_my_appointments]
      T4[reschedule_appointment]
      T5[cancel_appointment]
      T6[handoff_to_human]
    end
    T2 & T4 & T5 --> GCAL[Google Calendar<br/>mirror only]
    T6 --> TG2[Telegram alert]
    AGENT --> FMT[Format Reply<br/>≤1000-char chunks · slot list as interactive message]
    CONF --> SEND
    OPT --> SEND
    FMT --> SEND[Send via Graph API<br/>one at a time, retries]
    SEND --> P

    CRON1[WF-03 18:00 IST] --> REM[appointment_reminder template] --> P
    CRON2[WF-04 08:00 IST] --> TG3[Telegram daily summary]
    ERR[WF-05 Error Trigger<br/>error workflow for all others] --> TG4[Telegram alert + event_log]
    ERR --> FB[fallback message to the waiting patient]
```

## Why it is built this way

| Decision | Reason |
|---|---|
| **Postgres decides availability, Calendar is a mirror** | A unique partial index on `(doctor_id, starts_at) WHERE status IN ('booked','confirmed')` makes double booking impossible, even under a race. Calendar API calls happen after the commit, and a Calendar failure never loses a booking. |
| **Business logic in SQL functions** (`sql/003_functions.sql`) | Every tool sub-workflow is about three nodes: trigger → `select tool_x(...)` → result. The logic is testable with plain SQL, sits in one transaction and is easy to review. |
| **Patient phone is injected, never taken from the LLM** | Tools receive the sender's phone from the router. The model cannot book, move or cancel someone else's appointment, and `fn_own_appointment` enforces ownership again. |
| **Date table in the system prompt** | Small models get "kal shaam" wrong when they do date maths themselves. The prompt lists the next 14 dates with today/tomorrow and closed days. |
| **Dedup on `wa_message_id`** | Meta retries webhooks. `INSERT … ON CONFLICT DO NOTHING` makes the router idempotent. |
| **`exec_id` stored on each inbound message** | The error workflow can find which patient was waiting and send them a fallback. |
| **No vector DB** | Clinic knowledge is about 1 page. It is injected into the prompt from `clinic.faq_markdown`. The upgrade path for large knowledge bases is pgvector in the same Postgres. |

## Data model

```mermaid
erDiagram
    clinic ||--o{ doctor : has
    clinic ||--o{ holiday : closes_on
    doctor ||--o{ working_hours : works
    doctor ||--o{ appointment : sees
    patient ||--o{ appointment : books
    patient ||--|| conversation_state : "phone"
    patient ||--o{ inbound_message : "phone"

    clinic { int id PK
             text name
             text address
             text timezone
             text faq_markdown
             text emergency_text }
    doctor { int id PK
             int clinic_id FK
             text name
             text specialty
             text google_calendar_id
             bool active }
    working_hours { int doctor_id FK
                    smallint weekday "0=Sun..6=Sat"
                    time start_time
                    time end_time
                    int slot_minutes }
    holiday { int clinic_id FK
              date date
              text reason }
    patient { int id PK
              text phone UK "E.164"
              text name
              timestamptz consent_at
              timestamptz opted_out_at }
    appointment { int id PK
                  int patient_id FK
                  int doctor_id FK
                  timestamptz starts_at "unique per doctor while active"
                  timestamptz ends_at
                  enum status "booked/confirmed/cancelled/completed/no_show"
                  text gcal_event_id
                  timestamptz reminder_sent_at }
    conversation_state { text phone PK
                         bool bot_paused
                         text paused_reason
                         timestamptz last_inbound_at }
    inbound_message { text wa_message_id PK
                      text phone
                      text type
                      text body
                      text exec_id }
    event_log { bigint id PK
                timestamptz ts
                text workflow
                text level
                text phone
                text message
                jsonb payload }
```

Chat memory lives in `n8n_chat_histories`, which the Postgres Chat Memory node creates. The session key is the patient's E.164 phone number.

## Workflows

| File | n8n name | Trigger |
|---|---|---|
| `wf-01-wa-inbound-router.json` | Clinic WF-01 wa-inbound-router | WhatsApp Trigger + test webhook |
| `wf-02a…f-tool-*.json` | Clinic WF-02a–f tool-* | called by the agent |
| `wf-03-reminders.json` | Clinic WF-03 reminders | daily 18:00 IST |
| `wf-04-daily-summary.json` | Clinic WF-04 daily-summary | daily 08:00 IST |
| `wf-05-error-handler.json` | Clinic WF-05 error-handler | Error Trigger (set on all others) |
| `wf-06-staff-commands.json` | Clinic WF-06 staff-commands | called by the router |

How to run it: [setup.md](setup.md). What it looks like for clinic staff and patients: [PROJECT.md](../PROJECT.md).
