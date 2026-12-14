#!/usr/bin/env bash
# Parallel reservations cannot exceed the daily allowance.
# Usage: PSQL="psql -h HOST -p PORT -U postgres -d DB" supabase/tests/voice_parallel.sh
# Run only on a disposable local database: it creates and removes a test user.
set -euo pipefail
: "${PSQL:?set PSQL to a psql command for the disposable database}"
user=33333333-3333-4333-8333-333333333333
$PSQL -v ON_ERROR_STOP=1 -q <<SQL
insert into auth.users (id, email, email_confirmed_at) values ('$user', 'voice-parallel@example.test', now());
update app_private.profiles set status = 'active', language = 'en' where user_id = '$user';
SQL
for i in $(seq 1 20); do
  $PSQL -v ON_ERROR_STOP=1 -qtA -c "set role service_role; select api.voice_finish((r->>'reservation_id')::uuid, 300, 60) from (select api.voice_reserve('$user', 300, 12000, 60, 60, 0, 50) r) s where (r->>'ok')::boolean;" > /dev/null &
done
wait
result=$($PSQL -qtA -c "select seconds_used || ' ' || seconds_reserved || ' ' || request_count from app_private.voice_usage_daily where user_id = '$user'")
$PSQL -q -c "delete from app_private.voice_usage_daily where user_id = '$user'; delete from app_private.user_roles where user_id = '$user'; delete from app_private.profiles where user_id = '$user'; delete from auth.users where id = '$user';"
read -r used reserved requests <<<"$result"
echo "used=$used reserved=$reserved granted_requests=$requests"
[ "$used" -le 300 ] && [ "$reserved" -eq 0 ] && [ "$used" -eq 300 ] || { echo "FAILED"; exit 1; }
echo "voice_parallel passed"
