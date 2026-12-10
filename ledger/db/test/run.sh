#!/usr/bin/env bash
# Runs the read-door and hire-cost tests on a throwaway local Postgres. Never touches the real ledger.
#   bash ledger/db/test/run.sh
# Needs Postgres 13+ server binaries (initdb, pg_ctl). Set PGBIN if they aren't on PATH.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
mig="$here/../migrations/20261126_ledger_read_numbers.sql"
if [ -n "${PGBIN:-}" ]; then export PATH="$PGBIN:$PATH"
elif ! command -v initdb >/dev/null 2>&1; then  # Debian/Ubuntu keep them off PATH
  PGBIN="$(for d in /usr/lib/postgresql/*/bin; do [ -x "$d/initdb" ] && echo "$d"; done | sort -V | tail -1 || true)"
  [ -n "$PGBIN" ] && export PATH="$PGBIN:$PATH"
fi
command -v initdb >/dev/null 2>&1 && command -v pg_ctl >/dev/null 2>&1 \
  || { echo "run.sh: Postgres server tools (initdb, pg_ctl) not found; install Postgres 13+ or set PGBIN"; exit 1; }

work="$(mktemp -d)"
as=""; if [ "$(id -u)" = 0 ]; then as="runuser -u postgres --"; chown postgres "$work"; fi
cleanup() { $as pg_ctl -D "$work/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$work"; }
trap cleanup EXIT

$as initdb -D "$work/db" -U postgres -A trust >/dev/null
$as pg_ctl -D "$work/db" -o "-k $work -c listen_addresses=''" -l "$work/log" -w start >/dev/null
q() { $as psql -h "$work" -U postgres -X -v ON_ERROR_STOP=1 -q "$@"; }

fingerprint() {  # everything about the existing write tokens and write door
  q -d "$1" -At -c "select md5(
      (select coalesce(string_agg(t::text, ',' order by id), '') from public.ledger_tokens t)
   || (select coalesce(relacl::text, '') from pg_class where oid = 'public.ledger_tokens'::regclass)
   || (select relrowsecurity::text from pg_class where oid = 'public.ledger_tokens'::regclass)
   || (select count(*)::text from pg_policies where tablename = 'ledger_tokens')
   || (select prosrc || coalesce(proacl::text, '') from pg_proc where oid = 'public.ledger_ingest(text,jsonb)'::regprocedure))"
}

pre="$here/../migrations/20261126_ledger_read_numbers.precheck.sql"
precheck() {  # run the pre-check in a read-only transaction: any write would error
  $as env PGOPTIONS="-c default_transaction_read_only=on" psql -h "$work" -U postgres -X -v ON_ERROR_STOP=1 -q -At -F ' | ' -d "$1" -f "$pre"
}

echo "0. read-only pre-check"
q -c "create database t"
q -d t -f "$here/standin_schema.sql"
out="$(precheck t)"
case "$out" in "SAFE TO RUN | "*"| none") echo "ok   matching ledger: $out";; *) echo "FAIL: pre-check said: $out"; exit 1;; esac

q -c "create database clash"
q -d clash -f "$here/standin_schema.sql"
q -d clash -c "create table public.ledger_read_tokens (id uuid, label text, token_hash text, revoked boolean, created_at timestamptz, owner text not null)"
out="$(precheck clash)"
case "$out" in "DO NOT RUN YET | "*"ledger_read_tokens already exists"*) echo "ok   pre-check stops on a clashing ledger_read_tokens table";;
  *) echo "FAIL: pre-check said: $out"; exit 1;; esac

q -c "create database foreign_owner"
q -d foreign_owner -f "$here/standin_schema.sql"
q -d foreign_owner -c "create role intruder nologin" -c "create table public.ledger_read_tokens (id uuid primary key default gen_random_uuid(), label text not null, token_hash text not null unique, revoked boolean not null default false, created_at timestamptz not null default now())" -c "alter table public.ledger_read_tokens owner to intruder"
out="$(precheck foreign_owner)"
case "$out" in "DO NOT RUN YET | "*"owned by intruder"*) echo "ok   pre-check stops on a read-token table owned by another role";;
  *) echo "FAIL: pre-check said: $out"; exit 1;; esac
if q -d foreign_owner -f "$mig" >/dev/null 2>&1; then echo "FAIL: migration ran on a foreign-owned token table"; exit 1; fi
q -d foreign_owner -At -c "select to_regproc('public.ledger_read_numbers') is null" | grep -qx t \
  || { echo "FAIL: door was created on a foreign-owned token table"; exit 1; }
echo "ok   migration refuses a foreign-owned token table and creates no door"

q -c "create database foreign_fn"
q -d foreign_fn -f "$here/standin_schema.sql"
q -d foreign_fn -c "create role intruder2 nologin" \
  -c "create function public.ledger_read_numbers(p_token text, p_limit integer default 500, p_offset integer default 0) returns setof integer language sql as 'select 1'" \
  -c "alter function public.ledger_read_numbers(text,integer,integer) owner to intruder2"
out="$(precheck foreign_fn)"
case "$out" in "DO NOT RUN YET | "*"ledger_read_numbers"*"owned by intruder2"*) echo "ok   pre-check stops on a door function owned by another role";;
  *) echo "FAIL: pre-check said: $out"; exit 1;; esac
if q -d foreign_fn -f "$mig" >/dev/null 2>&1; then echo "FAIL: migration ran over a foreign-owned function"; exit 1; fi
q -d foreign_fn -At -c "select pg_get_userbyid(proowner) || ' ' || pg_get_function_result(oid) from pg_proc where proname = 'ledger_read_numbers'" | grep -qx "intruder2 SETOF integer" \
  && q -d foreign_fn -At -c "select to_regclass('public.ledger_read_tokens') is null" | grep -qx t \
  || { echo "FAIL: migration changed something on a foreign-owned function"; exit 1; }
echo "ok   migration refuses a foreign-owned function and changes nothing"
q -d foreign_fn -c "alter function public.ledger_read_numbers(text,integer,integer) owner to postgres"
out="$(precheck foreign_fn)"
case "$out" in "DO NOT RUN YET | "*"ledger_read_numbers"*"different shape"*) echo "ok   pre-check stops on a same-arguments function with a different return";;
  *) echo "FAIL: pre-check said: $out"; exit 1;; esac

for case_ in policy grant; do
  q -c "create database pre_$case_"
  q -d pre_$case_ -f "$here/standin_schema.sql"
  q -d pre_$case_ -c "create table public.ledger_read_tokens (id uuid primary key default gen_random_uuid(), label text not null, token_hash text not null unique, revoked boolean not null default false, created_at timestamptz not null default now())" \
    -c "revoke all on public.ledger_read_tokens from anon, authenticated, service_role"
  if [ $case_ = policy ]; then
    q -d pre_$case_ -c "alter table public.ledger_read_tokens enable row level security" -c "create policy open_door on public.ledger_read_tokens for all using (true) with check (true)"
    want="row-level policies"
  else
    q -d pre_$case_ -c "create role api_custom nologin" -c "grant insert, select on public.ledger_read_tokens to api_custom"
    want="grants to api_custom"
  fi
  out="$(precheck pre_$case_)"
  case "$out" in "DO NOT RUN YET | "*"$want"*) echo "ok   pre-check stops on an existing token table with $want";;
    *) echo "FAIL: pre-check said: $out"; exit 1;; esac
  if q -d pre_$case_ -f "$mig" >/dev/null 2>&1; then echo "FAIL: migration ran over a token table with $want"; exit 1; fi
  q -d pre_$case_ -At -c "select to_regproc('public.ledger_read_numbers') is null" | grep -qx t \
    || { echo "FAIL: door created over a token table with $want"; exit 1; }
  echo "ok   migration refuses an existing token table with $want and creates no door"
done

q -c "create database prepop"
q -d prepop -f "$here/standin_schema.sql"
q -d prepop -c "create table public.ledger_read_tokens (id uuid primary key default gen_random_uuid(), label text not null, token_hash text not null unique, revoked boolean not null default false, created_at timestamptz not null default now())" \
  -c "revoke all on public.ledger_read_tokens from anon, authenticated, service_role" \
  -c "insert into public.ledger_read_tokens (label, token_hash) values ('planted', encode(sha256(convert_to('known', 'UTF8')), 'hex'))"
out="$(precheck prepop)"
case "$out" in "DO NOT RUN YET | "*"already holds 1 token"*) echo "ok   pre-check stops on a token table that already holds a token";;
  *) echo "FAIL: pre-check said: $out"; exit 1;; esac

echo "1. migration applies, twice, and leaves write tokens untouched"
before="$(fingerprint t)"
q -d t -f "$mig"
q -d t -f "$mig"
[ "$before" = "$(fingerprint t)" ] || { echo "FAIL: migration changed ledger_tokens or ledger_ingest"; exit 1; }
echo "ok   ledger_tokens rows, grants, policies and ledger_ingest are byte-for-byte unchanged"
q -d t -At -c "select count(*) from public.ledger_read_tokens" | grep -qx 0 \
  || { echo "FAIL: self-check left a token behind"; exit 1; }
echo "ok   self-check leaves no token behind"
out="$(precheck t)"
case "$out" in "SAFE TO RUN | "*"| none") echo "ok   pre-check still says SAFE after the migration (re-run is fine)";;
  *) echo "FAIL: pre-check after migration said: $out"; exit 1;; esac

echo "2. the door"
q -d t -f "$here/test_read_door.sql" 2>&1 | sed 's/^psql:[^ ]* NOTICE:  /  /; s/^NOTICE:  /  /'
[ "$before" = "$(fingerprint t)" ] || { echo "FAIL: tests changed ledger_tokens or ledger_ingest"; exit 1; }

echo "2b. read-only token audit"
out="$($as env PGOPTIONS="-c default_transaction_read_only=on" psql -h "$work" -U postgres -X -v ON_ERROR_STOP=1 -q -At -F ' | ' -d t -f "$here/../checks/20261127_read_tokens_audit.sql")"
case "$out" in "nightly export | "*"| t | revoked") echo "ok   audit lists labels and status only: $(echo "$out" | sed 's/ | 20[^|]*|/ | <time> |/')";;
  *) echo "FAIL: audit said: $out"; exit 1;; esac
echo "$out" | grep -q '[0-9a-f]\{64\}' && { echo "FAIL: audit shows a fingerprint"; exit 1; }

echo "3. a misnamed ledger column makes the whole migration roll back"
q -c "create database bad"
q -d bad -f "$here/standin_schema.sql"
q -d bad -c "alter table public.ledger_sessions rename column cost_basis to cost_kind"
q -d bad -c "alter table public.ledger_sessions alter column model_usage type text"
q -d bad -c "alter table public.ledger_sessions alter column tokens_output type numeric"
out="$(precheck bad)"
case "$out" in "DO NOT RUN YET | "*"cost_basis is missing"*"model_usage is text"*"tokens_output is numeric"*) echo "ok   pre-check stops on a mismatched ledger: $out";;
  *) echo "FAIL: pre-check said: $out"; exit 1;; esac
if q -d bad -f "$mig" >/dev/null 2>&1; then echo "FAIL: migration applied on a mismatched ledger"; exit 1; fi
q -d bad -At -c "select to_regclass('public.ledger_read_tokens') is null and to_regproc('public.ledger_read_numbers') is null" | grep -qx t \
  || { echo "FAIL: a failed apply left something behind"; exit 1; }
echo "ok   apply refused and nothing was kept"

echo "4. hire cost: migration applies twice, self-checks, and its behaviour holds"
hc="$here/../migrations/20261210_ledger_hire_cost.sql"
hcu="$here/../migrations/20261210_ledger_hire_cost.undo.sql"
calls="select public.ledger_record(e::jsonb) from unnest(array[
  '{\"source\":\"claude-code\",\"external_id\":\"d-1\",\"title\":\"a\",\"human_minutes\":90,\"you_minutes\":10,\"cost_usd\":1.5,\"cost_basis\":\"reported\",\"tokens_output\":5,\"started_at\":\"2026-12-01T00:00:00Z\",\"actions\":[\"x\",{\"kind\":\"note\",\"line\":\"y\"}]}',
  '{\"source\":\"claude-code\",\"external_id\":\"d-1\",\"ended_at\":\"2026-12-01T01:00:00Z\",\"human_low\":60,\"actions\":[\"x\",\"z\"]}',
  '{\"source\":\"chatgpt\",\"title_if_empty\":\"b\",\"cost_usd\":2,\"model_usage\":{\"m\":{\"inputTokens\":1}},\"started_at\":\"2026-12-02T00:00:00Z\"}',
  '{\"source\":\"\",\"external_id\":\"d-3\",\"title\":\"c\",\"receipt_url\":\"https://e.x\",\"started_at\":\"2026-12-03T00:00:00Z\"}'
]) e"
dump="select string_agg(concat_ws('|', source, external_id, title, project, started_at, ended_at, ai_minutes, you_minutes, human_minutes, human_low, human_high, estimate_basis, receipt_url, cost_usd, cost_basis, tokens_input, tokens_cache_read, tokens_output, model_usage,
  (select string_agg(kind || ':' || line, ',' order by line) from public.ledger_actions a where a.session_id = s.id)), E'\n' order by started_at, source)
  from public.ledger_sessions s where title is null or title not like 'FREETEXT%'"
for d in hc_old hc_new; do
  q -c "create database $d"
  q -d $d -f "$here/standin_schema.sql"
  q -d $d -f "$here/standin_hire_cost.sql"
done
qw() { $as env PGOPTIONS="-c client_min_messages=warning" psql -h "$work" -U postgres -X -v ON_ERROR_STOP=1 -q "$@"; }
qw -d hc_new -f "$hc"
qw -d hc_new -f "$hc"
q -d hc_new -At -c "select count(*) from public.ledger_rates" | grep -qx 11 || { echo "FAIL: rates not seeded"; exit 1; }
q -d hc_new -At -c "select count(*) from public.ledger_sessions where work_type is not null or hire_rate_php is not null" | grep -qx 0 \
  || { echo "FAIL: migration gave existing rows a type"; exit 1; }
echo "ok   applies twice; 11 rates; existing rows untouched; self-check passed and left nothing behind"
q -d hc_new -At -c "select md5(prosrc) from pg_proc where oid = 'public.ledger_record(jsonb)'::regprocedure" | grep -qx "$(grep -o "m is distinct from '[0-9a-f]\{32\}'" "$hc" | tail -1 | grep -o '[0-9a-f]\{32\}')" \
  || { echo "FAIL: the migration's re-run md5 does not match its own ledger_record body"; exit 1; }
echo "ok   the re-run guard's md5 is this migration's own ledger_record body"
q -d hc_old -At -c "$calls" >/dev/null; q -d hc_new -At -c "$calls" >/dev/null
[ "$(q -d hc_old -At -c "$dump")" = "$(q -d hc_new -At -c "$dump")" ] || { echo "FAIL: ledger_record behaves differently on an entry with no work_type"; diff <(q -d hc_old -At -c "$dump") <(q -d hc_new -At -c "$dump"); exit 1; }
echo "ok   an entry with no work_type is stored exactly as before (old and new ledger_record compared)"
q -d hc_new -f "$here/test_hire_cost.sql" 2>&1 | sed 's/^psql:[^ ]* NOTICE:  /  /; s/^NOTICE:  /  /' 

q -c "create database hc_moved"
q -d hc_moved -f "$here/standin_schema.sql"
q -d hc_moved -f "$here/standin_hire_cost.sql"
q -d hc_moved -c "create or replace function public.ledger_record(p_entry jsonb) returns uuid language plpgsql security definer set search_path to '' as \$\$ begin return null; end \$\$"
if q -d hc_moved -f "$hc" >/dev/null 2>&1; then echo "FAIL: migration ran over a changed ledger_record"; exit 1; fi
q -d hc_moved -At -c "select to_regclass('public.ledger_rates') is null" | grep -qx t || { echo "FAIL: a refused apply left something behind"; exit 1; }
echo "ok   migration refuses a ledger_record changed since it was written, and keeps nothing"

qw -d hc_new -c "update public.ledger_rates set rate_php = 120 where work_type = 'admin'"
qw -d hc_new -f "$hc"
q -d hc_new -At -c "select rate_php from public.ledger_rates where work_type = 'admin'" | grep -qx 120.00 || { echo "FAIL: a re-run overwrote an updated rate"; exit 1; }
echo "ok   a re-run after a rate update passes and keeps the updated rate"
q -c "create database hc_undo_moved"
q -d hc_undo_moved -f "$here/standin_schema.sql"; q -d hc_undo_moved -f "$here/standin_hire_cost.sql"; qw -d hc_undo_moved -f "$hc"
q -d hc_undo_moved -c "create or replace function public.ledger_record(p_entry jsonb) returns uuid language plpgsql security definer set search_path to '' as \$\$ begin return null; end \$\$"
if q -d hc_undo_moved -f "$hcu" >/dev/null 2>&1; then echo "FAIL: undo ran over a changed ledger_record"; exit 1; fi
echo "ok   undo refuses a ledger_record changed since the migration"
qw -d hc_new -f "$hcu"; qw -d hc_new -f "$hcu"
q -d hc_new -At -c "select to_regclass('public.ledger_rates') is null
  and not exists (select 1 from information_schema.columns where table_name = 'ledger_sessions' and column_name in ('work_type','hire_rate_php'))
  and to_regproc('public.ledger_sessions_snapshot_rate') is null" | grep -qx t || { echo "FAIL: undo left something"; exit 1; }
qw -d hc_new -f "$hc"
echo "ok   undo runs twice, restores ledger_record byte-for-byte (its own check), and the migration re-applies after it"

echo "5. plans: migration applies twice, self-checks, and access holds"
pl="$here/../migrations/20261210_ledger_plans.sql"
q -c "create database pl"
q -d pl -f "$here/standin_schema.sql"; q -d pl -f "$here/standin_hire_cost.sql"
before="$(q -d pl -At -c "select md5(string_agg(t::text, ',' order by id)) from public.ledger_sessions t")"
qw -d pl -f "$pl"; qw -d pl -f "$pl"
q -d pl -At -c "select count(*) from public.ledger_plans" | grep -qx 0 || { echo "FAIL: plans self-check left a row"; exit 1; }
[ "$before" = "$(q -d pl -At -c "select md5(string_agg(t::text, ',' order by id)) from public.ledger_sessions t")" ] || { echo "FAIL: plans migration changed sessions"; exit 1; }
echo "ok   applies twice; no rows added; self-check left nothing; sessions untouched"
q -d pl -c "insert into public.ledger_plans (tool, amount, currency, period_start, period_end) values ('claude', 100, 'USD', '2026-11-01', '2026-11-30')"
qw -d pl -f "$pl"
q -d pl -At -c "select count(*) from public.ledger_plans" | grep -qx 1 || { echo "FAIL: a re-run touched an existing plan row"; exit 1; }
echo "ok   a re-run keeps existing plan rows"
q -d pl -v ON_ERROR_STOP=1 <<'SQL' 2>&1 | sed 's/^psql:[^ ]* NOTICE:  /  /; s/^NOTICE:  /  /'
set role authenticated;
set request.jwt.claims = '{"email":"owner@example.com"}';
do $$ begin
  if (select count(*) from public.ledger_plans) <> 1 then raise exception 'FAIL: owner does not see the plan'; end if;
  raise notice 'ok   an owner reads plans';
  begin update public.ledger_plans set amount = 1; raise exception 'FAIL: owner updated a plan via the API';
  exception when insufficient_privilege then raise notice 'ok   an owner cannot change a plan through the API'; end;
  begin insert into public.ledger_plans (tool, amount, currency, period_start, period_end) values ('x',1,'USD',current_date,current_date); raise exception 'FAIL: owner added a plan via the API';
  exception when insufficient_privilege then raise notice 'ok   an owner cannot add a plan through the API'; end;
end $$;
set request.jwt.claims = '{"email":"stranger@example.com"}';
do $$ begin
  if (select count(*) from public.ledger_plans) <> 0 then raise exception 'FAIL: a non-owner sees plans'; end if;
  raise notice 'ok   a signed-in non-owner sees no plans';
end $$;
reset role;
set role anon;
do $$ begin
  perform 1 from public.ledger_plans; raise exception 'FAIL: anon can read plans';
exception when insufficient_privilege then raise notice 'ok   anon cannot read plans'; end $$;
SQL
q -d pl -c "drop table if exists public.ledger_plans;"
q -d pl -At -c "select to_regclass('public.ledger_plans') is null" | grep -qx t || { echo "FAIL: undo left the table"; exit 1; }
qw -d pl -f "$pl"
echo "ok   the header's undo drops it, and the migration re-applies"

echo "all passed"
