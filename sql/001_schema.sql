-- 001_schema.sql — Sunrise Dental WhatsApp receptionist (database: app)
-- Idempotent: safe to run more than once.
-- Weekday convention everywhere: 0 = Sunday … 6 = Saturday (same as Postgres EXTRACT(DOW)).

SET client_min_messages = warning;

DO $$ BEGIN
  CREATE TYPE appointment_status AS ENUM ('booked','confirmed','cancelled','completed','no_show');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE TABLE IF NOT EXISTS clinic (
  id             serial PRIMARY KEY,
  name           text NOT NULL,
  address        text,
  maps_url       text,
  phone          text,
  timezone       text NOT NULL DEFAULT 'Asia/Kolkata',
  faq_markdown   text NOT NULL DEFAULT '',
  emergency_text text NOT NULL
);

CREATE TABLE IF NOT EXISTS doctor (
  id                 serial PRIMARY KEY,
  clinic_id          int  NOT NULL REFERENCES clinic(id),
  name               text NOT NULL,
  specialty          text,
  google_calendar_id text,
  active             boolean NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS working_hours (
  id           serial PRIMARY KEY,
  doctor_id    int      NOT NULL REFERENCES doctor(id) ON DELETE CASCADE,
  weekday      smallint NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  start_time   time     NOT NULL,
  end_time     time     NOT NULL,
  slot_minutes int      NOT NULL DEFAULT 30 CHECK (slot_minutes BETWEEN 5 AND 240),
  CHECK (end_time > start_time)
);

CREATE TABLE IF NOT EXISTS holiday (
  id        serial PRIMARY KEY,
  clinic_id int  NOT NULL REFERENCES clinic(id),
  date      date NOT NULL,
  reason    text,
  UNIQUE (clinic_id, date)
);

CREATE TABLE IF NOT EXISTS patient (
  id                 serial PRIMARY KEY,
  phone              text NOT NULL UNIQUE CHECK (phone ~ '^\+[1-9][0-9]{7,14}$'),  -- E.164
  name               text,
  preferred_language text,
  consent_at         timestamptz,
  opted_out_at       timestamptz,          -- set when the patient replies STOP
  created_at         timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS appointment (
  id               serial PRIMARY KEY,
  patient_id       int  NOT NULL REFERENCES patient(id),
  doctor_id        int  NOT NULL REFERENCES doctor(id),
  starts_at        timestamptz NOT NULL,
  ends_at          timestamptz NOT NULL,
  reason           text,
  status           appointment_status NOT NULL DEFAULT 'booked',
  gcal_event_id    text,
  reminder_sent_at timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_at > starts_at)
);

-- Double-booking is impossible at the database level.
CREATE UNIQUE INDEX IF NOT EXISTS uq_appointment_doctor_slot
  ON appointment (doctor_id, starts_at) WHERE status IN ('booked','confirmed');
CREATE INDEX IF NOT EXISTS ix_appointment_starts_at ON appointment (starts_at);
CREATE INDEX IF NOT EXISTS ix_appointment_patient   ON appointment (patient_id);

CREATE TABLE IF NOT EXISTS conversation_state (
  phone           text PRIMARY KEY,
  bot_paused      boolean NOT NULL DEFAULT false,
  paused_reason   text,
  paused_at       timestamptz,
  last_inbound_at timestamptz
);

-- Meta retries webhooks; the PK makes processing idempotent.
CREATE TABLE IF NOT EXISTS inbound_message (
  wa_message_id text PRIMARY KEY,
  phone         text NOT NULL,
  type          text,
  body          text,
  received_at   timestamptz NOT NULL DEFAULT now(),
  exec_id       text            -- n8n execution id, lets the error handler find the patient
);
CREATE INDEX IF NOT EXISTS ix_inbound_message_exec ON inbound_message (exec_id);

CREATE TABLE IF NOT EXISTS event_log (
  id       bigserial PRIMARY KEY,
  ts       timestamptz NOT NULL DEFAULT now(),
  workflow text,
  level    text NOT NULL DEFAULT 'info',
  phone    text,
  message  text,
  payload  jsonb
);
CREATE INDEX IF NOT EXISTS ix_event_log_ts ON event_log (ts DESC);

-- Staff WhatsApp numbers allowed to send /today, /resume, /block, /reply (managed in the dashboard).
-- The STAFF_NUMBERS env var on the n8n container still works as a fallback.
CREATE TABLE IF NOT EXISTS staff_member (
  phone      text PRIMARY KEY CHECK (phone ~ '^\+[1-9][0-9]{7,14}$'),   -- E.164, e.g. +919876543210
  name       text NOT NULL,
  role       text,
  active     boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Settings editable from the dashboard (e.g. receptionist_prompt override).
CREATE TABLE IF NOT EXISTS app_setting (
  key        text PRIMARY KEY,
  value      text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION trg_touch_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.updated_at := now(); RETURN NEW; END $$;

DROP TRIGGER IF EXISTS appointment_touch ON appointment;
CREATE TRIGGER appointment_touch BEFORE UPDATE ON appointment
  FOR EACH ROW EXECUTE FUNCTION trg_touch_updated_at();

ALTER DATABASE app SET timezone TO 'Asia/Kolkata';
