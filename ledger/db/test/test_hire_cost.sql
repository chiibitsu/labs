-- Hire-cost tests: run after 20261210_ledger_hire_cost.sql on the stand-in.
\set ON_ERROR_STOP on

-- 1. Owners read the rates; nobody writes them through the API; anon sees nothing.
set role authenticated;
set request.jwt.claims = '{"email":"OWNER@example.com"}';
do $$ begin
  if (select count(*) from public.ledger_rates) <> 11 then raise exception 'FAIL: owner does not see 11 rates'; end if;
  raise notice 'ok   an owner reads all 11 rates';
  begin
    update public.ledger_rates set rate_php = 1 where work_type = 'admin';
    raise exception 'FAIL: owner could update a rate through the API';
  exception when insufficient_privilege then raise notice 'ok   an owner cannot change a rate through the API';
  end;
  begin
    insert into public.ledger_rates values ('evil', 'x', 'x', 1, 'https://example.com', null, null);
    raise exception 'FAIL: owner could add a rate through the API';
  exception when insufficient_privilege then raise notice 'ok   an owner cannot add a rate through the API';
  end;
end $$;
set request.jwt.claims = '{"email":"stranger@example.com"}';
do $$ begin
  if (select count(*) from public.ledger_rates) <> 0 then raise exception 'FAIL: a signed-in non-owner sees rates'; end if;
  raise notice 'ok   a signed-in non-owner sees no rates';
end $$;
reset role;
set role anon;
do $$ begin
  perform 1 from public.ledger_rates;
  raise exception 'FAIL: anon can read ledger_rates';
exception when insufficient_privilege then raise notice 'ok   anon cannot read ledger_rates';
end $$;
reset role;

-- 2. The snapshot, on every path a type gets set.
do $$
declare v_id uuid; v_dev numeric; v_writing numeric;
begin
  select rate_php into v_dev from public.ledger_rates where work_type = 'dev';
  select rate_php into v_writing from public.ledger_rates where work_type = 'writing';

  -- through the write door: ledger_ingest -> ledger_record (stand-in ingest inserts directly, so call record)
  v_id := public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":"dev","human_minutes":120,"you_minutes":30}');
  if (select hire_rate_php from public.ledger_sessions where id = v_id) is distinct from v_dev then
    raise exception 'FAIL: new entry not valued at the dev rate';
  end if;
  raise notice 'ok   a new entry with work_type dev is valued at %', v_dev;

  -- rate changes later: the old entry keeps its rate; a new entry gets the new one
  update public.ledger_rates set rate_php = 300 where work_type = 'dev';
  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":"dev","ai_minutes":5}');
  if (select hire_rate_php from public.ledger_sessions where id = v_id) is distinct from v_dev then
    raise exception 'FAIL: a re-send after a rate change rewrote the snapshot';
  end if;
  if (select hire_rate_php from public.ledger_sessions where id = public.ledger_record('{"source":"claude-code","external_id":"t-2","work_type":"dev"}')) <> 300 then
    raise exception 'FAIL: a new entry did not use the updated rate';
  end if;
  raise notice 'ok   a rate update leaves old entries alone and values new ones at the new rate';

  -- unknown, empty, wrong-case, non-string: never an error, never changes a type
  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":"DEV"}');
  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":""}');
  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":{"x":1}}');
  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":null}');
  if (select work_type from public.ledger_sessions where id = v_id) is distinct from 'dev' then
    raise exception 'FAIL: an unknown work_type changed a stored type';
  end if;
  if (select work_type from public.ledger_sessions where id = public.ledger_record('{"source":"claude-code","external_id":"t-3","work_type":"nope"}')) is not null then
    raise exception 'FAIL: an unknown work_type on a new entry was stored';
  end if;
  raise notice 'ok   unknown, empty, wrong-case and non-text work_type are ignored, never an error';

  -- the SQL editor backfill: a plain UPDATE of work_type copies the rate
  update public.ledger_sessions set work_type = 'writing' where external_id = 't-3';
  if (select hire_rate_php from public.ledger_sessions where external_id = 't-3') is distinct from v_writing then
    raise exception 'FAIL: a backfill UPDATE did not copy the rate';
  end if;
  raise notice 'ok   a backfill UPDATE of work_type copies the current rate';

  -- an existing session with no type: the migration left both new columns empty
  if exists (select 1 from public.ledger_sessions where external_id is null and (work_type is not null or hire_rate_php is not null)) then
    raise exception 'FAIL: existing rows got a type or a rate';
  end if;
  raise notice 'ok   existing rows were left with no type and no rate';

  -- a rate in use cannot be deleted
  begin
    delete from public.ledger_rates where work_type = 'writing';
    raise exception 'FAIL: a rate in use was deleted';
  exception when foreign_key_violation then raise notice 'ok   a rate in use cannot be deleted';
  end;

  -- a type that is not a rate row cannot be written directly either
  begin
    update public.ledger_sessions set work_type = 'nope' where external_id = 't-3';
    raise exception 'FAIL: a direct write of an unknown type was accepted';
  exception when foreign_key_violation then raise notice 'ok   a direct write of an unknown type is refused';
  end;

  update public.ledger_rates set rate_php = 250 where work_type = 'dev';
end $$;

-- 3. The page's own path: an owner edits a session through the API (RLS + invoker trigger).
set role authenticated;
set request.jwt.claims = '{"email":"owner@example.com"}';
update public.ledger_sessions set work_type = 'research' where external_id = 't-2';
update public.ledger_sessions set title = 'edited', hire_rate_php = 1 where external_id = 't-2';
reset role;
do $$ begin
  if (select hire_rate_php from public.ledger_sessions where external_id = 't-2')
     is distinct from (select rate_php from public.ledger_rates where work_type = 'research') then
    raise exception 'FAIL: an owner edit did not snapshot the rate, or let it be overwritten';
  end if;
  raise notice 'ok   an owner edit through the API snapshots the rate and cannot overwrite it';
end $$;

-- 4. Actions still work through the new ledger_record (dedupe by line).
do $$ declare v_id uuid; begin
  v_id := public.ledger_record('{"source":"claude-code","external_id":"t-4","work_type":"qa","actions":["one",{"kind":"drafted","line":"two"},"one"]}');
  if (select count(*) from public.ledger_actions where session_id = v_id) <> 2 then
    raise exception 'FAIL: actions were not recorded or not de-duplicated';
  end if;
  raise notice 'ok   action lines are still recorded and de-duplicated';
end $$;
