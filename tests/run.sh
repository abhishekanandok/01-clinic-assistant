#!/usr/bin/env bash
# Automated acceptance checks. Sends sample webhooks to the router's test entry point
# (POST /webhook/clinic-test-inbound, header X-Test-Secret) and asserts n8n output + Postgres state.
#
#   bash tests/run.sh
#
# Needs: python3, ssh access to the n8n box (for DB assertions), and ../.env with N8N_HOST, N8N_API_KEY,
# TEST_WEBHOOK_SECRET, TEST_PATIENT_NUMBER, STAFF_NUMBERS (first entry is used).
# Replies really are sent on WhatsApp to TEST_PATIENT_NUMBER / the staff number.
# Not automated (need a real phone or an approved template): voice note (2), reminders (9).
set -uo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8      # Git Bash on Windows: keep "/today" as-is

PY=python3; command -v python3 >/dev/null && python3 -c "" 2>/dev/null || PY=python
SSH_TARGET="${SSH_TARGET:-ec2-user@54.163.193.44}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/anand-n8n.pem}"
STAFF=$(grep -E '^STAFF_NUMBERS=' ../.env | cut -d= -f2 | cut -d, -f1)
PATIENT=$(grep -E '^TEST_PATIENT_NUMBER=' ../.env | cut -d= -f2)

sql() { ssh -i "$SSH_KEY" -o LogLevel=ERROR "$SSH_TARGET" \
          'cd ~/n8n && sudo docker compose exec -T postgres psql -U n8n -d app -At' <<<"$1" 2>/dev/null; }
send() { $PY tests/send.py "$@" >/dev/null; }
now() { $PY -c 'import time; print(time.time())'; }
pass=0; fail=0
check() { if $PY tests/check.py "$@"; then pass=$((pass+1)); else fail=$((fail+1)); fi; }
expect_sql() { # $1 description, $2 query, $3 expected
  local got; got=$(sql "$2")
  if [[ "$got" == "$3" ]]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1: got '$got', expected '$3'"; fail=$((fail+1)); fi; }

echo "== 1. FAQ in Hinglish"
t=$(now); send text --text "Hi, timings kya hai?"
check router --since "$t" --node "Format Reply" --match "10(:00)? ?AM.*(2|14)(:00)? ?PM|10.*2.*5.*8"

echo "== 7. Sunday / holiday → closed + next working day"
t=$(now); send text --text "25 December ko appointment mil sakta hai?"
check router --since "$t" --node "Format Reply" --match "Christmas|closed|band"

echo "== 8. Duplicate webhook processed once"
id="wamid.RUN$(date +%s)"
t=$(now); send text --text "Address kya hai?" --msg-id "$id"
check router --since "$t" --node "Prepare" --items 1
t=$(now); send text --text "Address kya hai?" --msg-id "$id"
check router --since "$t" --node "Prepare" --items 0
expect_sql "one inbound_message row for $id" "select count(*) from inbound_message where wa_message_id='$id'" "1"

echo "== Status update (failed) is logged, not answered"
t=$(now); send status-update
check router --since "$t" --node "Log Failed Status" --items 1

echo "== 4. Two bookings for the same slot at once → exactly one wins"
SLOT=$(sql "select to_char(starts_at,'YYYY-MM-DD\"T\"HH24:MI') from fn_free_slots(2, now()::date + 2, now()::date + 9) order by starts_at desc limit 1")
ssh -i "$SSH_KEY" -o LogLevel=ERROR "$SSH_TARGET" "cd ~/n8n; for p in 919000000001 919000000002; do
  (sudo docker compose exec -T postgres psql -U n8n -d app -At -c \"select tool_book_appointment('\$p','Race \$p','2','$SLOT','race test')->>'ok'\" &); done; wait; sleep 3" 2>/dev/null
expect_sql "only one active booking at $SLOT" \
  "select count(*) from appointment where doctor_id=2 and starts_at='$SLOT'::timestamp at time zone 'Asia/Kolkata' and status in ('booked','confirmed')" "1"
sql "update appointment set status='cancelled' where reason='race test'" >/dev/null

echo "== 6. Emergency → emergency text + paused + no reply to follow-up + /resume"
t=$(now); send text --text "Mere daant se bahut khoon aa raha hai"
check router --since "$t" --node "Format Reply" --match "108|112"
expect_sql "bot paused for patient" "select bot_paused from conversation_state where phone='+$PATIENT'" "t"
t=$(now); send text --text "hello?"
check router --since "$t" --node "Forward To Staff" --items 1
t=$(now); send text --from "$STAFF" --text "/resume $PATIENT"
check staff --since "$t" --node "Run Command" --match "resumed"
expect_sql "bot resumed" "select bot_paused from conversation_state where phone='+$PATIENT'" "f"

echo "== Staff /today"
t=$(now); send text --from "$STAFF" --text "/today"
check staff --since "$t" --node "Run Command" --match "Today"

echo "== Staff /reply relays to the patient from the clinic number"
t=$(now); send text --from "$STAFF" --text "/reply $PATIENT Automated test: staff reply relay."
check staff --since "$t" --node "Send WhatsApp" --match "\"wa_id\": \"$PATIENT\""

echo
echo "Passed: $pass   Failed: $fail"
[[ $fail -eq 0 ]]
