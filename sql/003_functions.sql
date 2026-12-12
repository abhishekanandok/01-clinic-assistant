-- 003_functions.sql — business logic that n8n calls. Idempotent (CREATE OR REPLACE).
-- Postgres is the single source of truth for availability; Google Calendar is only a mirror.
-- Every tool_* function returns small JSON with ok=true/false and a message the LLM can act on.

SET client_min_messages = warning;

-- ---------------------------------------------------------------- helpers
CREATE OR REPLACE FUNCTION fn_norm_phone(p text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
           WHEN d = '' THEN NULL
           WHEN length(d) = 10 THEN '+91' || d                          -- bare Indian mobile
           WHEN length(d) = 11 AND left(d, 1) = '0' THEN '+91' || substr(d, 2)
           WHEN left(d, 2) = '00' THEN '+' || substr(d, 3)
           ELSE '+' || d
         END
  FROM (SELECT regexp_replace(coalesce(p, ''), '\D', '', 'g') AS d) x
$$;

CREATE OR REPLACE FUNCTION fn_slot_label(ts timestamptz) RETURNS text
LANGUAGE sql STABLE SET timezone TO 'Asia/Kolkata' AS $$
  SELECT to_char(ts, 'Dy DD Mon, FMHH12:MI AM')
$$;

CREATE OR REPLACE FUNCTION fn_tod_match(ts timestamptz, tod text) RETURNS boolean
LANGUAGE sql STABLE SET timezone TO 'Asia/Kolkata' AS $$
  SELECT CASE coalesce(tod, 'any')
           WHEN 'morning'   THEN ts::time <  '12:00'
           WHEN 'afternoon' THEN ts::time >= '12:00' AND ts::time < '17:00'
           WHEN 'evening'   THEN ts::time >= '17:00'
           ELSE true
         END
$$;

CREATE OR REPLACE FUNCTION fn_log(p_workflow text, p_level text, p_phone text, p_message text, p_payload jsonb DEFAULT NULL)
RETURNS void LANGUAGE sql AS $$
  INSERT INTO event_log (workflow, level, phone, message, payload)
  VALUES (p_workflow, coalesce(p_level, 'info'), p_phone, p_message, p_payload)
$$;

-- Accepts a doctor id ("1"), a name ("Priya", "Dr. Mehta") or empty/"any" (= NULL, any doctor).
CREATE OR REPLACE FUNCTION fn_resolve_doctor(p text) RETURNS int
LANGUAGE plpgsql STABLE AS $$
DECLARE
  v text := btrim(coalesce(p, ''));
  r int;
BEGIN
  IF v = '' OR lower(v) IN ('any', 'anyone', 'either', 'null', 'none', 'undefined', 'any doctor') THEN
    RETURN NULL;
  END IF;
  IF v ~ '^\d+$' THEN
    SELECT id INTO r FROM doctor WHERE id = v::int AND active;
  ELSE
    v := regexp_replace(lower(v), '^dr\.?\s*', '');
    SELECT id INTO r FROM doctor WHERE active AND lower(name) LIKE '%' || v || '%' ORDER BY id LIMIT 1;
  END IF;
  IF r IS NULL THEN
    RAISE EXCEPTION 'unknown_doctor';
  END IF;
  RETURN r;
END $$;

CREATE OR REPLACE FUNCTION fn_doctor_list() RETURNS jsonb
LANGUAGE sql STABLE AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('doctor_id', id, 'name', name, 'specialty', specialty) ORDER BY id), '[]')
  FROM doctor WHERE active
$$;

-- Free slots = working_hours − holidays − booked/confirmed appointments − past (and next 30 min).
CREATE OR REPLACE FUNCTION fn_free_slots(p_doctor int, p_from date, p_to date)
RETURNS TABLE (doctor_id int, doctor_name text, starts_at timestamptz, ends_at timestamptz)
LANGUAGE sql STABLE SET timezone TO 'Asia/Kolkata' AS $$
  SELECT d.id, d.name, s.st, s.st + make_interval(mins => wh.slot_minutes)
  FROM doctor d
  JOIN clinic c         ON c.id = d.clinic_id
  JOIN working_hours wh ON wh.doctor_id = d.id
  CROSS JOIN generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') AS g(day)
  CROSS JOIN LATERAL (
    SELECT (lt AT TIME ZONE c.timezone) AS st
    FROM generate_series(g.day::date + wh.start_time,
                         g.day::date + wh.end_time - make_interval(mins => wh.slot_minutes),
                         make_interval(mins => wh.slot_minutes)) AS lt
  ) s
  WHERE d.active
    AND (p_doctor IS NULL OR d.id = p_doctor)
    AND EXTRACT(DOW FROM g.day) = wh.weekday
    AND NOT EXISTS (SELECT 1 FROM holiday h WHERE h.clinic_id = d.clinic_id AND h.date = g.day::date)
    AND s.st > now() + interval '30 minutes'
    AND NOT EXISTS (
      SELECT 1 FROM appointment a
      WHERE a.doctor_id = d.id
        AND a.status IN ('booked', 'confirmed')
        AND a.starts_at < s.st + make_interval(mins => wh.slot_minutes)
        AND a.ends_at   > s.st)
$$;

-- ---------------------------------------------------------------- tools
CREATE OR REPLACE FUNCTION tool_get_available_slots(p_doctor text, p_date_from text, p_date_to text, p_time_of_day text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SET timezone TO 'Asia/Kolkata' AS $$
DECLARE
  v_today  date := now()::date;
  v_doc    int;
  v_from   date;
  v_to     date;
  v_tod    text := lower(coalesce(nullif(btrim(p_time_of_day), ''), 'any'));
  v_slots  jsonb;
  v_closed jsonb;
  v_next   jsonb;
BEGIN
  BEGIN
    v_doc := fn_resolve_doctor(p_doctor);
  EXCEPTION WHEN raise_exception THEN
    RETURN jsonb_build_object('ok', false,
      'error', format('Unknown doctor "%s". Use a doctor_id from this list.', p_doctor),
      'doctors', fn_doctor_list());
  END;

  BEGIN
    v_from := coalesce(nullif(btrim(p_date_from), '')::date, v_today);
    v_to   := coalesce(nullif(btrim(p_date_to), '')::date, v_from);
  EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('ok', false, 'error', 'date_from and date_to must be YYYY-MM-DD (use the date table in your instructions).');
  END;

  IF v_from < v_today THEN v_from := v_today; END IF;
  IF v_to < v_from THEN v_to := v_from; END IF;
  IF v_to > v_from + 30 THEN v_to := v_from + 30; END IF;
  IF v_tod NOT IN ('morning', 'afternoon', 'evening', 'any') THEN v_tod := 'any'; END IF;

  -- One row per start time (least-busy doctor first when no doctor is requested),
  -- then thin out evenly so at most 6 options cover the whole range.
  WITH f AS (
    SELECT DISTINCT ON (fs.starts_at) fs.*
    FROM fn_free_slots(v_doc, v_from, v_to) fs
    WHERE fn_tod_match(fs.starts_at, v_tod)
    ORDER BY fs.starts_at,
             (SELECT count(*) FROM appointment a
               WHERE a.doctor_id = fs.doctor_id AND a.status IN ('booked', 'confirmed')
                 AND a.starts_at::date = fs.starts_at::date),
             fs.doctor_id
  ), n AS (
    SELECT f.*, row_number() OVER (ORDER BY f.starts_at) AS rn, count(*) OVER () AS cnt FROM f
  ), pick AS (
    SELECT * FROM n
    WHERE cnt <= 6 OR (rn - 1) % ceil(cnt / 6.0)::int = 0
    ORDER BY starts_at LIMIT 6
  )
  SELECT jsonb_agg(jsonb_build_object(
           'doctor_id', doctor_id, 'doctor', doctor_name,
           'starts_at', to_char(starts_at, 'YYYY-MM-DD"T"HH24:MI'),
           'label', fn_slot_label(starts_at)) ORDER BY starts_at)
  INTO v_slots FROM pick;

  SELECT jsonb_agg(jsonb_build_object(
           'date', d::date, 'day', to_char(d, 'Dy DD Mon'),
           'reason', CASE WHEN h.id IS NOT NULL THEN 'Holiday: ' || coalesce(h.reason, 'clinic closed')
                          ELSE 'Clinic closed on ' || to_char(d, 'FMDay') || 's' END) ORDER BY d)
  INTO v_closed
  FROM generate_series(v_from::timestamp, v_to::timestamp, interval '1 day') d
  LEFT JOIN holiday h ON h.clinic_id = 1 AND h.date = d::date
  WHERE h.id IS NOT NULL
     OR NOT EXISTS (SELECT 1 FROM working_hours wh JOIN doctor dr ON dr.id = wh.doctor_id
                    WHERE dr.active AND wh.weekday = EXTRACT(DOW FROM d));

  IF v_slots IS NULL THEN
    SELECT jsonb_agg(x ORDER BY x->>'starts_at') INTO v_next FROM (
      SELECT DISTINCT ON (fs.starts_at)
             jsonb_build_object('doctor_id', fs.doctor_id, 'doctor', fs.doctor_name,
                                'starts_at', to_char(fs.starts_at, 'YYYY-MM-DD"T"HH24:MI'),
                                'label', fn_slot_label(fs.starts_at)) AS x
      FROM fn_free_slots(v_doc, v_to + 1, v_to + 21) fs
      WHERE fn_tod_match(fs.starts_at, v_tod)
      ORDER BY fs.starts_at, fs.doctor_id
      LIMIT 3) s;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'searched', jsonb_build_object('from', v_from, 'to', v_to, 'time_of_day', v_tod,
                                   'doctor_id', v_doc),
    'slots', coalesce(v_slots, '[]'),
    'closed_days', coalesce(v_closed, '[]'),
    'next_available', v_next,
    'note', CASE WHEN v_slots IS NULL
                 THEN 'No free slots in the requested range. Say so (mention closed_days if any) and offer next_available.'
                 ELSE 'Offer 2-3 of these slots. Only these exact times are bookable.' END);
END $$;

CREATE OR REPLACE FUNCTION tool_book_appointment(p_phone text, p_name text, p_doctor_id text, p_starts_at text, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SET timezone TO 'Asia/Kolkata' AS $$
DECLARE
  v_phone text := fn_norm_phone(p_phone);
  v_name  text := nullif(btrim(coalesce(p_name, '')), '');
  v_doc   int;
  v_ts    timestamptz;
  v_slot  record;
  v_pid   int;
  v_id    int;
  v_alt   jsonb;
  v_d     record;
  v_c     record;
BEGIN
  IF v_phone IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Missing patient phone.');
  END IF;
  IF v_name IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Patient name is required. Ask the patient for their full name, then call book_appointment again.');
  END IF;

  BEGIN
    v_doc := fn_resolve_doctor(p_doctor_id);
  EXCEPTION WHEN raise_exception THEN
    v_doc := NULL;
  END;
  IF v_doc IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'A valid doctor_id is required (take it from the slot returned by get_available_slots).', 'doctors', fn_doctor_list());
  END IF;

  BEGIN
    v_ts := btrim(p_starts_at)::timestamptz;
  EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('ok', false, 'error', 'starts_at must look like 2026-12-14T17:30 (copy it from get_available_slots).');
  END;

  SELECT * INTO v_slot FROM fn_free_slots(v_doc, v_ts::date, v_ts::date) fs WHERE fs.starts_at = v_ts;
  IF NOT FOUND THEN
    v_alt := tool_get_available_slots(v_doc::text, v_ts::date::text, (v_ts::date + 3)::text, NULL) -> 'slots';
    IF EXISTS (SELECT 1 FROM appointment WHERE doctor_id = v_doc AND starts_at = v_ts AND status IN ('booked', 'confirmed')) THEN
      RETURN jsonb_build_object('ok', false, 'error', 'slot_taken',
        'message', 'Sorry, that slot was just taken by someone else. Apologise and offer these alternatives.', 'alternatives', v_alt);
    END IF;
    RETURN jsonb_build_object('ok', false, 'error', 'invalid_slot',
      'message', 'That time is not bookable (outside working hours, a holiday, in the past or not a slot start). Offer these alternatives.', 'alternatives', v_alt);
  END IF;

  INSERT INTO patient (phone, name, consent_at) VALUES (v_phone, v_name, now())
  ON CONFLICT (phone) DO UPDATE SET name = EXCLUDED.name
  RETURNING id INTO v_pid;

  BEGIN
    INSERT INTO appointment (patient_id, doctor_id, starts_at, ends_at, reason)
    VALUES (v_pid, v_doc, v_slot.starts_at, v_slot.ends_at, nullif(btrim(coalesce(p_reason, '')), ''))
    RETURNING id INTO v_id;
  EXCEPTION WHEN unique_violation THEN
    v_alt := tool_get_available_slots(v_doc::text, v_ts::date::text, (v_ts::date + 3)::text, NULL) -> 'slots';
    PERFORM fn_log('tool-book-appointment', 'warn', v_phone, 'slot taken during booking (race)',
                   jsonb_build_object('doctor_id', v_doc, 'starts_at', v_ts));
    RETURN jsonb_build_object('ok', false, 'error', 'slot_taken',
      'message', 'Sorry, that slot was just taken by someone else. Apologise and offer these alternatives.', 'alternatives', v_alt);
  END;

  SELECT * INTO v_d FROM doctor WHERE id = v_doc;
  SELECT * INTO v_c FROM clinic WHERE id = v_d.clinic_id;
  PERFORM fn_log('tool-book-appointment', 'info', v_phone, 'appointment booked',
                 jsonb_build_object('appointment_id', v_id, 'doctor_id', v_doc, 'starts_at', v_slot.starts_at));

  RETURN jsonb_build_object(
    'ok', true, 'appointment_id', v_id,
    'doctor_id', v_doc, 'doctor', v_d.name, 'google_calendar_id', v_d.google_calendar_id,
    'patient_name', v_name, 'phone', v_phone, 'reason', nullif(btrim(coalesce(p_reason, '')), ''),
    'starts_at', v_slot.starts_at, 'ends_at', v_slot.ends_at, 'label', fn_slot_label(v_slot.starts_at),
    'clinic_name', v_c.name, 'clinic_address', v_c.address);
END $$;

CREATE OR REPLACE FUNCTION fn_set_gcal_event(p_appointment_id int, p_event_id text) RETURNS void
LANGUAGE sql AS $$
  UPDATE appointment SET gcal_event_id = p_event_id WHERE id = p_appointment_id
$$;

CREATE OR REPLACE FUNCTION tool_find_my_appointments(p_phone text)
RETURNS jsonb LANGUAGE sql STABLE SET timezone TO 'Asia/Kolkata' AS $$
  SELECT jsonb_build_object(
    'ok', true,
    'appointments', coalesce(jsonb_agg(jsonb_build_object(
        'appointment_id', a.id, 'doctor_id', d.id, 'doctor', d.name,
        'starts_at', to_char(a.starts_at, 'YYYY-MM-DD"T"HH24:MI'), 'label', fn_slot_label(a.starts_at),
        'status', a.status, 'reason', a.reason) ORDER BY a.starts_at), '[]'),
    'note', CASE WHEN count(a.id) = 0 THEN 'No upcoming appointments for this WhatsApp number.' END)
  FROM patient p
  JOIN appointment a ON a.patient_id = p.id
  JOIN doctor d      ON d.id = a.doctor_id
  WHERE p.phone = fn_norm_phone(p_phone)
    AND a.status IN ('booked', 'confirmed')
    AND a.starts_at > now()
$$;

-- Finds an upcoming appointment that belongs to this phone (patients can only touch their own).
CREATE OR REPLACE FUNCTION fn_own_appointment(p_phone text, p_appointment_id text)
RETURNS TABLE (id int, doctor_id int, starts_at timestamptz, reason text, gcal_event_id text,
               doctor_name text, google_calendar_id text, patient_name text)
LANGUAGE sql STABLE AS $$
  SELECT a.id, a.doctor_id, a.starts_at, a.reason, a.gcal_event_id, d.name, d.google_calendar_id, p.name
  FROM appointment a
  JOIN patient p ON p.id = a.patient_id
  JOIN doctor d  ON d.id = a.doctor_id
  WHERE a.id = nullif(regexp_replace(coalesce(p_appointment_id, ''), '\D', '', 'g'), '')::int
    AND p.phone = fn_norm_phone(p_phone)
    AND a.status IN ('booked', 'confirmed')
    AND a.starts_at > now()
$$;

CREATE OR REPLACE FUNCTION tool_reschedule_appointment(p_phone text, p_appointment_id text, p_new_starts_at text)
RETURNS jsonb LANGUAGE plpgsql SET timezone TO 'Asia/Kolkata' AS $$
DECLARE
  v_phone text := fn_norm_phone(p_phone);
  v_a     record;
  v_ts    timestamptz;
  v_slot  record;
  v_alt   jsonb;
BEGIN
  SELECT * INTO v_a FROM fn_own_appointment(v_phone, p_appointment_id);
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'No upcoming appointment with that id for this WhatsApp number. Call find_my_appointments first.');
  END IF;

  BEGIN
    v_ts := btrim(p_new_starts_at)::timestamptz;
  EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('ok', false, 'error', 'new_starts_at must look like 2026-12-14T17:30 (copy it from get_available_slots).');
  END;

  IF v_ts = v_a.starts_at THEN
    RETURN jsonb_build_object('ok', false, 'error', 'That is already the appointment time.');
  END IF;

  SELECT * INTO v_slot FROM fn_free_slots(v_a.doctor_id, v_ts::date, v_ts::date) fs WHERE fs.starts_at = v_ts;
  IF NOT FOUND THEN
    v_alt := tool_get_available_slots(v_a.doctor_id::text, v_ts::date::text, (v_ts::date + 3)::text, NULL) -> 'slots';
    RETURN jsonb_build_object('ok', false, 'error', 'slot_unavailable',
      'message', format('%s is not free at that time. Offer these alternatives (same doctor).', v_a.doctor_name),
      'alternatives', v_alt);
  END IF;

  BEGIN
    UPDATE appointment
       SET starts_at = v_slot.starts_at, ends_at = v_slot.ends_at, status = 'booked', reminder_sent_at = NULL
     WHERE appointment.id = v_a.id;
  EXCEPTION WHEN unique_violation THEN
    v_alt := tool_get_available_slots(v_a.doctor_id::text, v_ts::date::text, (v_ts::date + 3)::text, NULL) -> 'slots';
    RETURN jsonb_build_object('ok', false, 'error', 'slot_taken',
      'message', 'That slot was just taken. Offer these alternatives.', 'alternatives', v_alt);
  END;

  PERFORM fn_log('tool-reschedule-appointment', 'info', v_phone, 'appointment rescheduled',
                 jsonb_build_object('appointment_id', v_a.id, 'from', v_a.starts_at, 'to', v_slot.starts_at));

  RETURN jsonb_build_object(
    'ok', true, 'appointment_id', v_a.id, 'doctor', v_a.doctor_name,
    'google_calendar_id', v_a.google_calendar_id, 'gcal_event_id', v_a.gcal_event_id,
    'patient_name', v_a.patient_name, 'reason', v_a.reason,
    'old_label', fn_slot_label(v_a.starts_at),
    'starts_at', v_slot.starts_at, 'ends_at', v_slot.ends_at, 'label', fn_slot_label(v_slot.starts_at));
END $$;

CREATE OR REPLACE FUNCTION tool_cancel_appointment(p_phone text, p_appointment_id text, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SET timezone TO 'Asia/Kolkata' AS $$
DECLARE
  v_phone text := fn_norm_phone(p_phone);
  v_a     record;
BEGIN
  SELECT * INTO v_a FROM fn_own_appointment(v_phone, p_appointment_id);
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'No upcoming appointment with that id for this WhatsApp number. Call find_my_appointments first.');
  END IF;

  UPDATE appointment SET status = 'cancelled' WHERE appointment.id = v_a.id;
  PERFORM fn_log('tool-cancel-appointment', 'info', v_phone, 'appointment cancelled',
                 jsonb_build_object('appointment_id', v_a.id, 'starts_at', v_a.starts_at, 'reason', p_reason));

  RETURN jsonb_build_object(
    'ok', true, 'appointment_id', v_a.id, 'doctor', v_a.doctor_name, 'label', fn_slot_label(v_a.starts_at),
    'google_calendar_id', v_a.google_calendar_id, 'gcal_event_id', v_a.gcal_event_id);
END $$;

CREATE OR REPLACE FUNCTION tool_handoff_to_human(p_phone text, p_reason text, p_summary text)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_phone text := fn_norm_phone(p_phone);
  v_name  text;
BEGIN
  IF v_phone IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Missing patient phone.');
  END IF;
  INSERT INTO conversation_state (phone, bot_paused, paused_reason, paused_at)
  VALUES (v_phone, true, left(coalesce(p_reason, 'handoff'), 500), now())
  ON CONFLICT (phone) DO UPDATE
    SET bot_paused = true, paused_reason = EXCLUDED.paused_reason, paused_at = now();
  SELECT name INTO v_name FROM patient WHERE phone = v_phone;
  PERFORM fn_log('tool-handoff-to-human', 'warn', v_phone, 'handoff to human',
                 jsonb_build_object('reason', p_reason, 'summary', p_summary));
  RETURN jsonb_build_object(
    'ok', true, 'phone', v_phone, 'patient_name', v_name,
    'reason', p_reason, 'summary', p_summary,
    'message', 'Staff have been alerted and the bot is paused for this patient. Tell the patient a staff member will reply shortly.');
END $$;

-- ---------------------------------------------------------------- router support
-- One call per inbound message: dedup, conversation state, patient upsert, STOP/START, reminder context.
CREATE OR REPLACE FUNCTION fn_wa_inbound(p_msg_id text, p_phone text, p_type text, p_body text,
                                         p_exec_id text, p_is_staff boolean)
RETURNS jsonb LANGUAGE plpgsql SET timezone TO 'Asia/Kolkata' AS $$
DECLARE
  v_phone text := fn_norm_phone(p_phone);
  v_rows  int;
  v_state record;
  v_pat   record;
  v_new   boolean := false;
  v_cmd   text := upper(btrim(coalesce(p_body, '')));
  v_stop  text := NULL;
  v_rem   jsonb;
BEGIN
  INSERT INTO inbound_message (wa_message_id, phone, type, body, exec_id)
  VALUES (p_msg_id, v_phone, p_type, left(p_body, 4000), p_exec_id)
  ON CONFLICT (wa_message_id) DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN
    RETURN jsonb_build_object('duplicate', true, 'phone', v_phone);
  END IF;

  IF p_is_staff OR EXISTS (SELECT 1 FROM staff_member WHERE phone = v_phone AND active) THEN
    RETURN jsonb_build_object('duplicate', false, 'phone', v_phone, 'is_staff', true);
  END IF;

  INSERT INTO conversation_state (phone, last_inbound_at) VALUES (v_phone, now())
  ON CONFLICT (phone) DO UPDATE SET last_inbound_at = now()
  RETURNING * INTO v_state;

  SELECT * INTO v_pat FROM patient WHERE phone = v_phone;
  IF NOT FOUND THEN
    INSERT INTO patient (phone, consent_at) VALUES (v_phone, now()) RETURNING * INTO v_pat;
    v_new := true;
  END IF;

  IF v_cmd IN ('STOP', 'UNSUBSCRIBE') THEN
    UPDATE patient SET opted_out_at = now() WHERE id = v_pat.id;
    PERFORM fn_log('wa-inbound-router', 'info', v_phone, 'patient opted out (STOP)');
    v_stop := 'stop';
  ELSIF v_cmd = 'START' AND v_pat.opted_out_at IS NOT NULL THEN
    UPDATE patient SET opted_out_at = NULL WHERE id = v_pat.id;
    v_stop := 'start';
  END IF;

  SELECT jsonb_build_object('appointment_id', a.id, 'label', fn_slot_label(a.starts_at), 'doctor', d.name)
  INTO v_rem
  FROM appointment a JOIN doctor d ON d.id = a.doctor_id
  WHERE a.patient_id = v_pat.id AND a.status = 'booked'
    AND a.reminder_sent_at IS NOT NULL AND a.starts_at > now()
  ORDER BY a.starts_at LIMIT 1;

  RETURN jsonb_build_object(
    'duplicate', false, 'is_staff', false, 'phone', v_phone,
    'bot_paused', v_state.bot_paused, 'new_patient', v_new,
    'patient_name', v_pat.name, 'opt', v_stop,
    'reminder_appt', v_rem);
END $$;

-- Patient replied "1" to a reminder.
CREATE OR REPLACE FUNCTION fn_confirm_appointment(p_phone text, p_appointment_id int)
RETURNS jsonb LANGUAGE plpgsql SET timezone TO 'Asia/Kolkata' AS $$
DECLARE v_a record;
BEGIN
  SELECT * INTO v_a FROM fn_own_appointment(p_phone, p_appointment_id::text);
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false);
  END IF;
  UPDATE appointment SET status = 'confirmed' WHERE id = v_a.id;
  PERFORM fn_log('wa-inbound-router', 'info', fn_norm_phone(p_phone), 'appointment confirmed from reminder',
                 jsonb_build_object('appointment_id', v_a.id));
  RETURN jsonb_build_object('ok', true, 'label', fn_slot_label(v_a.starts_at), 'doctor', v_a.doctor_name);
END $$;

-- Prompt override saved from the dashboard (NULL = use prompts/receptionist.md).
CREATE OR REPLACE FUNCTION fn_prompt_override() RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT value FROM app_setting WHERE key = 'receptionist_prompt' AND btrim(value) <> ''
$$;

-- Everything the system prompt needs, in one round trip.
CREATE OR REPLACE FUNCTION fn_agent_context(p_phone text)
RETURNS jsonb LANGUAGE sql STABLE SET timezone TO 'Asia/Kolkata' AS $$
  SELECT jsonb_build_object(
    'prompt_override', fn_prompt_override(),
    'clinic_name',    c.name,
    'clinic_address', c.address,
    'clinic_phone',   c.phone,
    'maps_url',       c.maps_url,
    'faq',            c.faq_markdown,
    'emergency_text', c.emergency_text,
    'now',            to_char(now(), 'FMDay DD Mon YYYY, FMHH12:MI AM') || ' (Asia/Kolkata)',
    'doctors', (SELECT string_agg(format('- doctor_id %s: %s (%s)', id, name, specialty), E'\n' ORDER BY id)
                FROM doctor WHERE active AND clinic_id = c.id),
    'holidays', coalesce((SELECT string_agg(format('- %s: %s', to_char(date, 'Dy DD Mon YYYY'), reason), E'\n' ORDER BY date)
                FROM holiday WHERE clinic_id = c.id AND date >= now()::date AND date < now()::date + 60), '- none'),
    'date_table', (
      SELECT string_agg(
               to_char(d, 'Dy DD Mon YYYY') || ' = ' || to_char(d, 'YYYY-MM-DD')
               || CASE WHEN d::date = now()::date THEN '  (today / aaj)'
                       WHEN d::date = now()::date + 1 THEN '  (tomorrow / kal)'
                       WHEN d::date = now()::date + 2 THEN '  (day after tomorrow / parson)'
                       ELSE '' END
               || CASE WHEN h.id IS NOT NULL THEN '  CLOSED: ' || coalesce(h.reason, 'holiday')
                       WHEN NOT EXISTS (SELECT 1 FROM working_hours wh JOIN doctor dr ON dr.id = wh.doctor_id
                                        WHERE dr.active AND wh.weekday = EXTRACT(DOW FROM d)) THEN '  CLOSED'
                       ELSE '' END,
               E'\n' ORDER BY d)
      FROM generate_series(now()::date::timestamp, now()::date::timestamp + interval '13 days', interval '1 day') d
      LEFT JOIN holiday h ON h.clinic_id = c.id AND h.date = d::date),
    'patient_phone', fn_norm_phone(p_phone),
    'patient_name',  (SELECT name FROM patient WHERE phone = fn_norm_phone(p_phone)),
    'upcoming', (SELECT tool_find_my_appointments(p_phone) -> 'appointments'))
  FROM clinic c WHERE c.id = 1
$$;

-- ---------------------------------------------------------------- staff, reminders, summary, errors
CREATE OR REPLACE FUNCTION fn_day_list(p_day date) RETURNS text
LANGUAGE sql STABLE SET timezone TO 'Asia/Kolkata' AS $$
  SELECT coalesce(string_agg(block, E'\n\n' ORDER BY doc_id), 'No appointments.')
  FROM (
    SELECT d.id AS doc_id,
           d.name || E'\n' || string_agg(
             format('• %s  %s%s  [%s]', to_char(a.starts_at, 'FMHH12:MI AM'),
                    coalesce(p.name, p.phone), coalesce(' — ' || a.reason, ''), a.status),
             E'\n' ORDER BY a.starts_at) AS block
    FROM appointment a
    JOIN doctor d  ON d.id = a.doctor_id
    JOIN patient p ON p.id = a.patient_id
    WHERE a.starts_at::date = p_day AND a.status IN ('booked', 'confirmed', 'completed', 'no_show')
    GROUP BY d.id, d.name
  ) x
$$;

CREATE OR REPLACE FUNCTION fn_staff_command(p_text text, p_staff_phone text)
RETURNS text LANGUAGE plpgsql SET timezone TO 'Asia/Kolkata' AS $$
DECLARE
  v      text := btrim(coalesce(p_text, ''));
  v_cmd  text := lower(split_part(v, ' ', 1));
  v_arg  text := btrim(substr(v, length(split_part(v, ' ', 1)) + 1));
  v_phone text;
  v_n    int;
  v_date date;
  v_why  text;
  v_aff  text;
BEGIN
  IF v_cmd = '/resume' THEN
    v_phone := fn_norm_phone(v_arg);
    IF v_phone IS NULL THEN
      RETURN 'Usage: /resume 9198xxxxxxxx';
    END IF;
    UPDATE conversation_state SET bot_paused = false, paused_reason = NULL, paused_at = NULL
    WHERE phone = v_phone AND bot_paused;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    PERFORM fn_log('staff-commands', 'info', v_phone, 'bot resumed by staff', jsonb_build_object('staff', p_staff_phone));
    RETURN CASE WHEN v_n = 0 THEN 'The bot was not paused for ' || v_phone || '.'
                ELSE '✅ Bot resumed for ' || v_phone || '.' END;

  ELSIF v_cmd = '/today' THEN
    RETURN '📅 Today, ' || to_char(now(), 'Dy DD Mon') || E'\n\n' || fn_day_list(now()::date);

  ELSIF v_cmd = '/block' THEN
    BEGIN
      v_date := split_part(v_arg, ' ', 1)::date;
    EXCEPTION WHEN others THEN
      RETURN 'Usage: /block 2026-12-25 [reason]';
    END;
    IF v_date < now()::date THEN
      RETURN 'That date is in the past.';
    END IF;
    v_why := nullif(btrim(substr(v_arg, length(split_part(v_arg, ' ', 1)) + 1)), '');
    INSERT INTO holiday (clinic_id, date, reason) VALUES (1, v_date, coalesce(v_why, 'Blocked by staff'))
    ON CONFLICT (clinic_id, date) DO UPDATE SET reason = EXCLUDED.reason;
    PERFORM fn_log('staff-commands', 'info', NULL, 'date blocked', jsonb_build_object('date', v_date, 'staff', p_staff_phone));
    SELECT string_agg(format('• %s %s (%s)', to_char(a.starts_at, 'FMHH12:MI AM'), coalesce(p.name, ''), p.phone), E'\n' ORDER BY a.starts_at)
    INTO v_aff
    FROM appointment a JOIN patient p ON p.id = a.patient_id
    WHERE a.starts_at::date = v_date AND a.status IN ('booked', 'confirmed');
    RETURN '⛔ ' || to_char(v_date, 'Dy DD Mon YYYY') || ' is now blocked. The bot will not offer slots on that day.'
           || coalesce(E'\n\n⚠️ These existing appointments need to be moved:\n' || v_aff, '');

  ELSE
    RETURN E'Staff commands:\n/today: today''s appointments\n/resume 9198xxxxxxxx: turn the bot back on for a patient\n/block 2026-12-25 [reason]: close the clinic on a date';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION fn_reminders_due()
RETURNS TABLE (appointment_id int, phone text, wa_to text, patient_name text, clinic_name text,
               doctor text, time_label text)
LANGUAGE sql STABLE SET timezone TO 'Asia/Kolkata' AS $$
  SELECT a.id, p.phone, substr(p.phone, 2), coalesce(p.name, 'there'),
         c.name, d.name, to_char(a.starts_at, 'FMHH12:MI AM')
  FROM appointment a
  JOIN patient p ON p.id = a.patient_id
  JOIN doctor d  ON d.id = a.doctor_id
  JOIN clinic c  ON c.id = d.clinic_id
  WHERE a.status = 'booked'
    AND a.reminder_sent_at IS NULL
    AND a.starts_at::date = now()::date + 1
    AND p.opted_out_at IS NULL
  ORDER BY a.starts_at
$$;

CREATE OR REPLACE FUNCTION fn_mark_reminder_sent(p_appointment_id int) RETURNS void
LANGUAGE sql AS $$
  UPDATE appointment SET reminder_sent_at = now() WHERE id = p_appointment_id;
  INSERT INTO event_log (workflow, level, message, payload)
  VALUES ('reminders', 'info', 'reminder sent', jsonb_build_object('appointment_id', p_appointment_id));
$$;

CREATE OR REPLACE FUNCTION fn_daily_summary() RETURNS text
LANGUAGE sql STABLE SET timezone TO 'Asia/Kolkata' AS $$
  SELECT '☀️ Sunrise Dental: daily summary, ' || to_char(now(), 'Dy DD Mon') || E'\n\n'
    || E'📅 TODAY\n' || fn_day_list(now()::date) || E'\n\n'
    || E'❌ CANCELLED YESTERDAY\n' || coalesce((
         SELECT string_agg(format('• %s %s with %s', fn_slot_label(a.starts_at), coalesce(p.name, p.phone), d.name), E'\n' ORDER BY a.starts_at)
         FROM appointment a JOIN patient p ON p.id = a.patient_id JOIN doctor d ON d.id = a.doctor_id
         WHERE a.status = 'cancelled' AND a.updated_at::date = now()::date - 1), 'None') || E'\n\n'
    || E'🚫 NO-SHOWS YESTERDAY\n' || coalesce((
         SELECT string_agg(format('• %s %s', to_char(a.starts_at, 'FMHH12:MI AM'), coalesce(p.name, p.phone)), E'\n' ORDER BY a.starts_at)
         FROM appointment a JOIN patient p ON p.id = a.patient_id
         WHERE a.status = 'no_show' AND a.starts_at::date = now()::date - 1), 'None') || E'\n\n'
    || E'🙋 HANDOFFS YESTERDAY\n' || coalesce((
         SELECT string_agg(format('• %s %s: %s', to_char(e.ts, 'FMHH12:MI AM'), e.phone, coalesce(e.payload->>'reason', '')), E'\n' ORDER BY e.ts)
         FROM event_log e WHERE e.message = 'handoff to human' AND e.ts::date = now()::date - 1), 'None') || E'\n\n'
    || E'⏸️ STILL PAUSED NOW\n' || coalesce((
         SELECT string_agg(format('• %s (%s)', s.phone, coalesce(s.paused_reason, '')), E'\n' ORDER BY s.paused_at)
         FROM conversation_state s WHERE s.bot_paused), 'None')
$$;

-- Error workflow: log it, and find the patient whose message was being processed (if any).
CREATE OR REPLACE FUNCTION fn_log_error(p_workflow text, p_node text, p_message text, p_exec_id text, p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_phone text;
BEGIN
  SELECT phone INTO v_phone FROM inbound_message WHERE exec_id = p_exec_id ORDER BY received_at DESC LIMIT 1;
  PERFORM fn_log(p_workflow, 'error', v_phone, coalesce(p_node, '?') || ': ' || coalesce(p_message, ''), p_payload);
  RETURN jsonb_build_object('phone', v_phone, 'wa_to', substr(v_phone, 2));
END $$;
