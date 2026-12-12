-- 004_admin.sql — backend for the /dashboard admin page. Idempotent.
-- One entry point: admin_api(request jsonb, default_prompt text) -> jsonb.
-- Only tables listed in admin_tables() are reachable; identifiers are always quoted with format(%I),
-- values are always bound parameters, and every write is recorded in event_log (workflow 'dashboard').

SET client_min_messages = warning;

-- Make sure the chat-memory table exists even before the first conversation.
CREATE TABLE IF NOT EXISTS n8n_chat_histories (
  id         serial PRIMARY KEY,
  session_id varchar(255) NOT NULL,
  message    jsonb NOT NULL
);

-- table -> config. readonly: list of columns, or "*" for a read-only table.
CREATE OR REPLACE FUNCTION admin_tables() RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
SELECT '{
  "appointment":        {"label": "Appointments",     "pk": "id",            "order": "starts_at DESC",                  "date_col": "starts_at",   "readonly": ["id", "created_at", "updated_at"]},
  "patient":            {"label": "Patients",         "pk": "id",            "order": "created_at DESC",                 "date_col": "created_at",  "readonly": ["id", "created_at"]},
  "conversation_state": {"label": "Conversations",    "pk": "phone",         "order": "last_inbound_at DESC NULLS LAST", "date_col": "last_inbound_at", "readonly": ["last_inbound_at"]},
  "doctor":             {"label": "Doctors",          "pk": "id",            "order": "id",                              "readonly": ["id"]},
  "working_hours":      {"label": "Working hours",    "pk": "id",            "order": "doctor_id, weekday, start_time",  "readonly": ["id"]},
  "holiday":            {"label": "Holidays",         "pk": "id",            "order": "date DESC",                       "date_col": "date",        "readonly": ["id"]},
  "staff_member":       {"label": "Staff",            "pk": "phone",         "order": "name",                            "readonly": ["created_at"]},
  "clinic":             {"label": "Clinic",           "pk": "id",            "order": "id",                              "readonly": ["id"]},
  "event_log":          {"label": "Activity log",     "pk": "id",            "order": "id DESC",                         "date_col": "ts",          "readonly": "*", "no_delete": true},
  "inbound_message":    {"label": "Inbound messages", "pk": "wa_message_id", "order": "received_at DESC",                "date_col": "received_at", "readonly": "*"},
  "n8n_chat_histories": {"label": "Chat memory",      "pk": "id",            "order": "id DESC",                         "readonly": "*"}
}'::jsonb
$$;

-- Read-only display columns (prefixed with _) added to list results.
CREATE OR REPLACE FUNCTION admin_extra_sql(p_table text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE p_table
    WHEN 'appointment' THEN
      'jsonb_build_object(''_patient'', (SELECT coalesce(p.name, ''(no name)'') || '' · '' || p.phone FROM patient p WHERE p.id = t.patient_id),'
      ' ''_doctor'', (SELECT d.name FROM doctor d WHERE d.id = t.doctor_id))'
    WHEN 'working_hours' THEN
      'jsonb_build_object(''_doctor'', (SELECT d.name FROM doctor d WHERE d.id = t.doctor_id),'
      ' ''_day'', (ARRAY[''Sunday'',''Monday'',''Tuesday'',''Wednesday'',''Thursday'',''Friday'',''Saturday''])[t.weekday + 1])'
    WHEN 'conversation_state' THEN
      'jsonb_build_object(''_patient'', (SELECT p.name FROM patient p WHERE p.phone = t.phone),'
      ' ''_messages'', (SELECT count(*) FROM n8n_chat_histories h WHERE h.session_id = t.phone))'
    WHEN 'patient' THEN
      'jsonb_build_object(''_upcoming'', (SELECT count(*) FROM appointment a WHERE a.patient_id = t.id AND a.status IN (''booked'',''confirmed'') AND a.starts_at > now()))'
    ELSE '''{}''::jsonb'
  END
$$;

CREATE OR REPLACE FUNCTION admin_columns(p_table text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'name', c.column_name,
           'type', CASE WHEN c.data_type = 'USER-DEFINED' THEN 'enum' ELSE c.data_type END,
           'nullable', c.is_nullable = 'YES',
           'has_default', c.column_default IS NOT NULL,
           'enum', CASE WHEN c.data_type = 'USER-DEFINED' THEN
                     (SELECT jsonb_agg(e.enumlabel ORDER BY e.enumsortorder)
                      FROM pg_type ty JOIN pg_enum e ON e.enumtypid = ty.oid WHERE ty.typname = c.udt_name) END,
           'fk', CASE c.column_name WHEN 'doctor_id' THEN 'doctor' WHEN 'clinic_id' THEN 'clinic'
                                    WHEN 'patient_id' THEN 'patient' END
         ) ORDER BY c.ordinal_position), '[]')
  FROM information_schema.columns c
  WHERE c.table_schema = 'public' AND c.table_name = p_table
$$;

CREATE OR REPLACE FUNCTION admin_writable_cols(p_table text, p_keys text[], p_include_pk boolean)
RETURNS text[] LANGUAGE plpgsql STABLE AS $$
DECLARE
  cfg jsonb := admin_tables() -> p_table;
  ro  jsonb := cfg -> 'readonly';
  r   text[];
BEGIN
  IF jsonb_typeof(ro) = 'string' THEN
    RETURN ARRAY[]::text[];
  END IF;
  SELECT array_agg(k) INTO r
  FROM unnest(p_keys) k
  WHERE EXISTS (SELECT 1 FROM information_schema.columns c
                WHERE c.table_schema = 'public' AND c.table_name = p_table AND c.column_name = k)
    AND NOT (ro ? k AND NOT (p_include_pk AND k = cfg->>'pk' AND k <> 'id'))
    AND (p_include_pk OR k <> cfg->>'pk');
  RETURN coalesce(r, ARRAY[]::text[]);
END $$;

CREATE OR REPLACE FUNCTION admin_api(p jsonb, p_default_prompt text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SET timezone TO 'Asia/Kolkata' AS $$
DECLARE
  v_action text := p->>'action';
  v_table  text := p->>'table';
  cfg      jsonb;
  v_pk     text;
  v_sql    text;
  v_rows   jsonb;
  v_total  bigint;
  v_row    jsonb;
  v_cols   text[];
  v_order  text;
  v_limit  int := least(greatest(coalesce((p->>'limit')::int, 50), 1), 500);
  v_offset int := greatest(coalesce((p->>'offset')::int, 0), 0);
  v_datec  text;
  v_n      int;
BEGIN
  -- ------------------------------------------------ actions that don't need a table
  IF v_action = 'meta' THEN
    RETURN jsonb_build_object('ok', true,
      'tables', (SELECT jsonb_object_agg(k, admin_tables()->k || jsonb_build_object('columns', admin_columns(k)))
                 FROM jsonb_object_keys(admin_tables()) k),
      'lookups', jsonb_build_object(
        'doctor',  (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'label', name) ORDER BY id), '[]') FROM doctor),
        'clinic',  (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'label', name) ORDER BY id), '[]') FROM clinic)));

  ELSIF v_action = 'stats' THEN
    RETURN jsonb_build_object('ok', true,
      'now', to_char(now(), 'Dy DD Mon YYYY, FMHH12:MI AM'),
      'today_count',    (SELECT count(*) FROM appointment WHERE starts_at::date = now()::date AND status IN ('booked','confirmed','completed')),
      'week_count',     (SELECT count(*) FROM appointment WHERE starts_at >= now() AND starts_at < now()::date + 8 AND status IN ('booked','confirmed')),
      'patients',       (SELECT count(*) FROM patient),
      'paused',         (SELECT count(*) FROM conversation_state WHERE bot_paused),
      'handoffs_7d',    (SELECT count(*) FROM event_log WHERE message = 'handoff to human' AND ts > now() - interval '7 days'),
      'errors_24h',     (SELECT count(*) FROM event_log WHERE level = 'error' AND ts > now() - interval '24 hours'),
      'messages_24h',   (SELECT count(*) FROM inbound_message WHERE received_at > now() - interval '24 hours'),
      'cancelled_7d',   (SELECT count(*) FROM appointment WHERE status = 'cancelled' AND updated_at > now() - interval '7 days'),
      'upcoming', (SELECT coalesce(jsonb_agg(x ORDER BY x->>'starts_at'), '[]') FROM (
          SELECT jsonb_build_object('id', a.id, 'starts_at', a.starts_at, 'label', fn_slot_label(a.starts_at),
                                    'patient', coalesce(p.name, '(no name)'), 'phone', p.phone, 'doctor', d.name,
                                    'reason', a.reason, 'status', a.status) x
          FROM appointment a JOIN patient p ON p.id = a.patient_id JOIN doctor d ON d.id = a.doctor_id
          WHERE a.starts_at >= now()::date AND a.starts_at < now()::date + 8 AND a.status IN ('booked','confirmed')
          ORDER BY a.starts_at LIMIT 40) s),
      'paused_list', (SELECT coalesce(jsonb_agg(jsonb_build_object('phone', s.phone, 'reason', s.paused_reason,
                                    'paused_at', s.paused_at, 'patient', p.name) ORDER BY s.paused_at DESC), '[]')
                      FROM conversation_state s LEFT JOIN patient p ON p.phone = s.phone WHERE s.bot_paused),
      'recent', (SELECT coalesce(jsonb_agg(to_jsonb(e.*) ORDER BY e.id DESC), '[]')
                 FROM (SELECT * FROM event_log ORDER BY id DESC LIMIT 12) e));

  ELSIF v_action = 'chat' THEN
    RETURN jsonb_build_object('ok', true, 'messages',
      (SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'message', message) ORDER BY id), '[]')
       FROM n8n_chat_histories WHERE session_id = p->>'session_id'));

  ELSIF v_action = 'clear_chat' THEN
    DELETE FROM n8n_chat_histories WHERE session_id = p->>'session_id';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    PERFORM fn_log('dashboard', 'info', p->>'session_id', 'chat memory cleared', jsonb_build_object('deleted', v_n));
    RETURN jsonb_build_object('ok', true, 'deleted', v_n);

  ELSIF v_action = 'get_prompt' THEN
    RETURN jsonb_build_object('ok', true, 'override', fn_prompt_override(), 'default', p_default_prompt,
      'updated_at', (SELECT updated_at FROM app_setting WHERE key = 'receptionist_prompt'));

  ELSIF v_action = 'save_prompt' THEN
    IF coalesce(btrim(p->>'value'), '') = '' THEN
      RETURN jsonb_build_object('ok', false, 'error', 'Prompt is empty.');
    END IF;
    INSERT INTO app_setting (key, value) VALUES ('receptionist_prompt', p->>'value')
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();
    PERFORM fn_log('dashboard', 'info', NULL, 'receptionist prompt updated', jsonb_build_object('length', length(p->>'value')));
    RETURN jsonb_build_object('ok', true);

  ELSIF v_action = 'reset_prompt' THEN
    DELETE FROM app_setting WHERE key = 'receptionist_prompt';
    PERFORM fn_log('dashboard', 'info', NULL, 'receptionist prompt reset to default');
    RETURN jsonb_build_object('ok', true);
  END IF;

  -- ------------------------------------------------ table actions
  cfg := admin_tables() -> v_table;
  IF cfg IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Unknown table');
  END IF;
  v_pk := cfg->>'pk';

  IF v_action = 'list' THEN
    v_order := cfg->>'order';
    IF p->>'sort' IS NOT NULL AND EXISTS (
         SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = v_table AND column_name = p->>'sort') THEN
      v_order := format('%I %s NULLS LAST', p->>'sort', CASE WHEN lower(p->>'dir') = 'asc' THEN 'ASC' ELSE 'DESC' END);
    END IF;
    v_datec := CASE WHEN cfg ? 'date_col'
                    THEN format('AND ($3::date IS NULL OR t.%1$I::date >= $3::date) AND ($4::date IS NULL OR t.%1$I::date <= $4::date)', cfg->>'date_col')
                    ELSE '' END;
    v_sql := format(
      'SELECT coalesce(jsonb_agg(r ORDER BY rn), ''[]''), coalesce(max(total), 0) FROM ('
      ' SELECT to_jsonb(t.*) || %s AS r, row_number() OVER (ORDER BY %s) AS rn, count(*) OVER () AS total'
      ' FROM %I t'
      ' WHERE ($1::text IS NULL OR to_jsonb(t.*)::text ILIKE ''%%'' || $1 || ''%%'')'
      '   AND ($2::jsonb IS NULL OR to_jsonb(t.*) @> $2) %s'
      ' ORDER BY %s LIMIT %s OFFSET %s) s',
      admin_extra_sql(v_table), v_order, v_table, v_datec, v_order, v_limit, v_offset);
    EXECUTE v_sql INTO v_rows, v_total
      USING nullif(btrim(p->>'q'), ''), CASE WHEN jsonb_typeof(p->'filter') = 'object' THEN p->'filter' END,
            nullif(p->>'date_from', ''), nullif(p->>'date_to', '');
    RETURN jsonb_build_object('ok', true, 'rows', v_rows, 'total', v_total, 'limit', v_limit, 'offset', v_offset);

  ELSIF v_action = 'update' THEN
    SELECT admin_writable_cols(v_table, array_agg(k), false) INTO v_cols FROM jsonb_object_keys(p->'changes') k;
    IF cardinality(v_cols) = 0 THEN
      RETURN jsonb_build_object('ok', false, 'error', 'Nothing editable to save.');
    END IF;
    v_sql := format('UPDATE %I t SET %s FROM jsonb_populate_record(NULL::%I, $1) r WHERE t.%I::text = $2 RETURNING to_jsonb(t.*)',
                    v_table, (SELECT string_agg(format('%I = r.%I', c, c), ', ') FROM unnest(v_cols) c), v_table, v_pk);
    BEGIN
      EXECUTE v_sql INTO v_row USING p->'changes', p->>'id';
    EXCEPTION WHEN others THEN
      RETURN jsonb_build_object('ok', false, 'error', SQLERRM);
    END;
    IF v_row IS NULL THEN
      RETURN jsonb_build_object('ok', false, 'error', 'Row not found');
    END IF;
    PERFORM fn_log('dashboard', 'info', NULL, format('updated %s %s', v_table, p->>'id'), p->'changes');
    RETURN jsonb_build_object('ok', true, 'row', v_row);

  ELSIF v_action = 'insert' THEN
    SELECT admin_writable_cols(v_table, array_agg(k), true) INTO v_cols FROM jsonb_object_keys(p->'values') k;
    IF cardinality(v_cols) = 0 THEN
      RETURN jsonb_build_object('ok', false, 'error', 'This table cannot be added to here.');
    END IF;
    v_sql := format('INSERT INTO %I (%s) SELECT %s FROM jsonb_populate_record(NULL::%I, $1) RETURNING to_jsonb(%I.*)',
                    v_table,
                    (SELECT string_agg(format('%I', c), ', ') FROM unnest(v_cols) c),
                    (SELECT string_agg(format('%I', c), ', ') FROM unnest(v_cols) c),
                    v_table, v_table);
    BEGIN
      EXECUTE v_sql INTO v_row USING p->'values';
    EXCEPTION WHEN others THEN
      RETURN jsonb_build_object('ok', false, 'error', SQLERRM);
    END;
    PERFORM fn_log('dashboard', 'info', NULL, format('inserted %s %s', v_table, v_row->>v_pk), p->'values');
    RETURN jsonb_build_object('ok', true, 'row', v_row);

  ELSIF v_action = 'delete' THEN
    IF coalesce((cfg->>'no_delete')::boolean, false) THEN
      RETURN jsonb_build_object('ok', false, 'error', 'Rows in this table cannot be deleted.');
    END IF;
    BEGIN
      EXECUTE format('DELETE FROM %I t WHERE t.%I::text = $1', v_table, v_pk) USING p->>'id';
      GET DIAGNOSTICS v_n = ROW_COUNT;
    EXCEPTION WHEN foreign_key_violation THEN
      RETURN jsonb_build_object('ok', false, 'error', 'Other records still point to this row (e.g. appointments). Remove or change those first, or mark it inactive instead.');
    WHEN others THEN
      RETURN jsonb_build_object('ok', false, 'error', SQLERRM);
    END;
    PERFORM fn_log('dashboard', 'warn', NULL, format('deleted %s %s', v_table, p->>'id'));
    RETURN jsonb_build_object('ok', true, 'deleted', v_n);
  END IF;

  RETURN jsonb_build_object('ok', false, 'error', 'Unknown action');
END $$;
