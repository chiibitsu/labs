-- Ledger: what each entry would have cost to hire, next to its AI cost.
--
-- What this changes:
--   1. New table public.ledger_rates: one row per type of work (work_type, label, market,
--      rate_php per hour, source_url, source_note, data_as_of), seeded with the 11 rates
--      Chii approved on 2026-12-10. Owners can read it; signed-in and anonymous API callers
--      cannot change it (the service key still can, as for every table). Rates are updated in the SQL editor (see "Update a rate" below), no code change.
--   2. public.ledger_sessions gets two nullable columns:
--        work_type      the type of work (must be a ledger_rates row, or empty)
--        hire_rate_php  the rate the entry was valued at, copied when its type is set
--   3. A trigger on ledger_sessions keeps hire_rate_php a snapshot: it is copied from
--      ledger_rates when work_type is first set or changed, and otherwise never moves,
--      so a later rate update does not rewrite history. This covers every way a type
--      can be set: ledger_record, an owner writing through the API, and the SQL editor
--      backfill. (The page has no type field yet; types come from the logging tools.)
--   4. public.ledger_record (behind ledger_ingest and ledger_add) also reads
--      p_entry->>'work_type'. A known type is stored; an unknown or missing one is
--      treated as not sent (null on a new entry, the old type kept on a re-send),
--      never an error.
--
-- Why: Chii, 2026-12-10: "Yes approved, build it" (hire cost next to AI cost; rates in
-- the database; each entry keeps the rate it was valued at).
--
-- What this does NOT touch: any existing row's values (the two new columns start empty),
-- ledger_ingest, ledger_add, ledger_read_numbers (its column list is fixed, so the new
-- columns are not exposed there), any token, any other policy or grant, any other table.
-- ledger_record keeps every existing behaviour: its body is the live one with three
-- work_type lines added. Widening only.
--
-- Apply: one transaction. Safe to run twice (a re-run never overwrites a rate already
-- in the table). It refuses to run if the live ledger_record is not the one this was
-- written against (read from the live database on 2026-12-10), so a change made there
-- since is never silently replaced.
--
-- Update a rate (later, SQL editor): update public.ledger_rates set rate_php = 120,
--   source_url = '...', source_note = '...', data_as_of = '...' where work_type = 'admin';
--   Only entries typed after that use the new rate. To re-value one entry on purpose,
--   set its work_type to null, then back.
--
-- Undo: run 20261210_ledger_hire_cost.undo.sql. It restores the old ledger_record and
-- drops the trigger, the two columns and the table, so every entry's type and snapshot
-- rate is lost. Nothing else changes.

begin;

-- 0. Refuse if ledger_record is neither the live body this was written against nor
--    this migration's own body (a re-run).
do $$
declare m text;
begin
  select md5(prosrc) into m from pg_proc where oid = 'public.ledger_record(jsonb)'::regprocedure;
  if m is distinct from '1593818f22dff67fe97d074a7506840b'
     and m is distinct from 'f990880f767ed7950897332325cfacda' then
    raise exception 'ledger_record has changed since this migration was written (md5 %); stop and re-read it', m;
  end if;
end $$;

-- 1. Rates.
create table if not exists public.ledger_rates (
  work_type   text primary key check (work_type ~ '^[a-z]{1,30}$'),
  label       text not null check (btrim(label) <> ''),
  market      text not null check (btrim(market) <> ''),
  rate_php    numeric(10, 2) not null check (rate_php > 0),
  source_url  text not null check (source_url ~ '^https://[^\s"''<>]+$'),
  source_note text,
  data_as_of  text
);
alter table public.ledger_rates enable row level security;
-- Supabase grants new tables to anon and authenticated; take that back, then allow
-- owners to read only. Writes go through the SQL editor.
revoke all on public.ledger_rates from anon, authenticated;
grant select on public.ledger_rates to authenticated;
drop policy if exists ledger_rates_owner_read on public.ledger_rates;
create policy ledger_rates_owner_read on public.ledger_rates for select to authenticated
  using ((select public.ledger_is_owner()));

insert into public.ledger_rates (work_type, label, market, rate_php, source_url, source_note, data_as_of) values
  ('admin', 'Admin & assistant work', 'PH', 100,
   'https://www.payscale.com/research/PH/Job=Virtual_Assistant/Hourly_Rate/268abcd5/Office-Administration',
   'Payscale, Virtual Assistant (office administration), average hourly rate. Figure from the source''s search listing.', null),
  ('writing', 'Writing & editing', 'PH', 86,
   'https://ph.indeed.com/career/freelance-writer/salaries',
   'Indeed, freelance writer, PHP 13,792 a month ÷ 160 hours. Figure from the source''s search listing.', null),
  ('research', 'Research & analysis', 'PH', 195,
   'https://www.payscale.com/research/PH/Job=Market_Research_Analyst/Salary',
   'Payscale, Market Research Analyst, PHP 373,730 a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
  ('dev', 'Web & software building', 'PH', 250,
   'https://www.payscale.com/research/PH/Job=Software_Engineer/Salary',
   'Payscale, Software Engineer, PHP 481k a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
  ('design', 'Design', 'PH (Manila)', 124,
   'https://www.payscale.com/research/PH/Job=Graphic_Designer/Salary/4d056f37/Manila-Graphic-Design',
   'Payscale, Graphic Designer in Manila, PHP 237,287 a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
  ('strategy', 'Strategy & consulting', 'PH', 315,
   'https://www.payscale.com/research/PH/Job=Management_Consultant/Salary',
   'Payscale, Management Consultant, PHP 604,154 a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
  ('qa', 'Code review & testing', 'PH', 111,
   'https://www.payscale.com/research/PH/Job=Quality_Assurance_(QA)_Engineer/Salary/e7c67496/Entry-Level',
   'Payscale, QA Engineer (entry level), PHP 214,052 a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
  ('paralegal', 'Paralegal drafting', 'PH', 143,
   'https://ph.indeed.com/career/paralegal-assistant/salaries',
   'Indeed, paralegal assistant, PHP 22,880 a month ÷ 160 hours. Figure from the source''s search listing.', null),
  ('database', 'Database design', 'US', 1677,
   'https://www.bls.gov/oes/2023/may/oes151242.htm',
   'BLS OEWS, 15-1242 Database Administrators, 10th percentile USD 26.12 an hour × 64.20.', 'May 2023'),
  ('security', 'Security review', 'US', 2137,
   'https://www.bls.gov/oes/2023/may/oes151212.htm',
   'BLS OEWS, 15-1212 Information Security Analysts, 10th percentile USD 33.28 an hour × 64.20.', 'May 2023'),
  ('ai', 'AI engineering', 'US', 2514,
   'https://www.bls.gov/oes/2023/may/oes151221.htm',
   'BLS OEWS, 15-1221 Computer and Information Research Scientists, 10th percentile USD 39.16 an hour × 64.20.', 'May 2023')
on conflict (work_type) do nothing;

-- 2. The two columns. The foreign key keeps a rate row from being deleted while an entry uses it.
alter table public.ledger_sessions
  add column if not exists work_type text references public.ledger_rates (work_type),
  add column if not exists hire_rate_php numeric(10, 2);

-- 3. The snapshot. Runs as the caller (owners can read rates; ledger_record runs as its owner).
create or replace function public.ledger_sessions_snapshot_rate()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.work_type is null then
    new.hire_rate_php := null;
  elsif tg_op = 'INSERT' or new.work_type is distinct from old.work_type then
    select r.rate_php into new.hire_rate_php from public.ledger_rates r where r.work_type = new.work_type;
  else
    new.hire_rate_php := old.hire_rate_php;
  end if;
  return new;
end;
$$;
revoke all on function public.ledger_sessions_snapshot_rate() from public, anon, authenticated;

drop trigger if exists ledger_sessions_snapshot_rate on public.ledger_sessions;
create trigger ledger_sessions_snapshot_rate
  before insert or update on public.ledger_sessions
  for each row execute function public.ledger_sessions_snapshot_rate();

-- 4. ledger_record: the live body, plus v_type and the two work_type lines.
--    CREATE OR REPLACE keeps its owner and grants (postgres and service_role only).
create or replace function public.ledger_record(p_entry jsonb)
 returns uuid
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_id uuid;
  v_source text := coalesce(nullif(p_entry ->> 'source', ''), 'other');
  v_ext text := nullif(p_entry ->> 'external_id', '');
  v_basis text := case when p_entry ->> 'cost_basis' in ('reported','partial','manual','estimate') then p_entry ->> 'cost_basis'
                       when p_entry ? 'cost_usd' then 'manual' end;
  v_type text := (select r.work_type from public.ledger_rates r where r.work_type = p_entry ->> 'work_type');
  a jsonb;
begin
  if v_ext is not null then
    select id into v_id from public.ledger_sessions where source = v_source and external_id = v_ext;
  end if;

  if v_id is null then
    insert into public.ledger_sessions (source, external_id, title, project, started_at, ended_at,
      ai_minutes, you_minutes, human_minutes, human_low, human_high, estimate_basis, receipt_url,
      cost_usd, tokens_input, tokens_cache_read, tokens_output, model_usage, cost_basis, work_type)
    values (v_source, v_ext, coalesce(p_entry ->> 'title', p_entry ->> 'title_if_empty'), p_entry ->> 'project',
      coalesce((p_entry ->> 'started_at')::timestamptz, now()), (p_entry ->> 'ended_at')::timestamptz,
      (p_entry ->> 'ai_minutes')::numeric, (p_entry ->> 'you_minutes')::numeric,
      (p_entry ->> 'human_minutes')::numeric, (p_entry ->> 'human_low')::numeric,
      (p_entry ->> 'human_high')::numeric, p_entry ->> 'estimate_basis', p_entry ->> 'receipt_url',
      (p_entry ->> 'cost_usd')::numeric, (p_entry ->> 'tokens_input')::bigint,
      (p_entry ->> 'tokens_cache_read')::bigint, (p_entry ->> 'tokens_output')::bigint,
      p_entry -> 'model_usage', v_basis, v_type)
    returning id into v_id;
  else
    update public.ledger_sessions s set
      title = coalesce(p_entry ->> 'title', s.title, p_entry ->> 'title_if_empty'),
      project = coalesce(p_entry ->> 'project', s.project),
      started_at = least(s.started_at, coalesce((p_entry ->> 'started_at')::timestamptz, s.started_at)),
      ended_at = greatest(s.ended_at, coalesce((p_entry ->> 'ended_at')::timestamptz, s.ended_at)),
      ai_minutes = coalesce((p_entry ->> 'ai_minutes')::numeric, s.ai_minutes),
      you_minutes = coalesce((p_entry ->> 'you_minutes')::numeric, s.you_minutes),
      human_minutes = coalesce((p_entry ->> 'human_minutes')::numeric, s.human_minutes),
      human_low = coalesce((p_entry ->> 'human_low')::numeric, s.human_low),
      human_high = coalesce((p_entry ->> 'human_high')::numeric, s.human_high),
      estimate_basis = coalesce(p_entry ->> 'estimate_basis', s.estimate_basis),
      receipt_url = coalesce(p_entry ->> 'receipt_url', s.receipt_url),
      cost_usd = coalesce((p_entry ->> 'cost_usd')::numeric, s.cost_usd),
      tokens_input = coalesce((p_entry ->> 'tokens_input')::bigint, s.tokens_input),
      tokens_cache_read = coalesce((p_entry ->> 'tokens_cache_read')::bigint, s.tokens_cache_read),
      tokens_output = coalesce((p_entry ->> 'tokens_output')::bigint, s.tokens_output),
      model_usage = coalesce(p_entry -> 'model_usage', s.model_usage),
      cost_basis = coalesce(v_basis, s.cost_basis),
      work_type = coalesce(v_type, s.work_type),
      updated_at = now()
    where s.id = v_id;
  end if;

  if jsonb_typeof(p_entry -> 'actions') = 'array' then
    for a in select * from jsonb_array_elements(p_entry -> 'actions') loop
      if jsonb_typeof(a) = 'string' then
        if length(trim(a #>> '{}')) > 0 then
          insert into public.ledger_actions (session_id, line) values (v_id, left(trim(a #>> '{}'), 500))
          on conflict (session_id, line_hash) do nothing;
        end if;
      elsif jsonb_typeof(a) = 'object' and length(trim(coalesce(a ->> 'line', ''))) > 0 then
        insert into public.ledger_actions (session_id, line, kind, at)
        values (v_id, left(trim(a ->> 'line'), 500),
          case when a ->> 'kind' in ('did','drafted','handled','handed_back','note') then a ->> 'kind' else 'did' end,
          coalesce((a ->> 'at')::timestamptz, now()))
        on conflict (session_id, line_hash) do nothing;
      end if;
    end loop;
  end if;

  return v_id;
end;
$function$;

-- 5. Self-check against the real objects. Any failure rolls the whole apply back.
--    The behaviour checks run inside a block that is always rolled back, so they
--    leave no entry and no rate change behind.
do $$
declare
  v_id uuid; v_row record; v_dev numeric; v_qa numeric;
  v_ext text := 'hire-cost-selfcheck-' || md5(clock_timestamp()::text);
begin
  -- the 11 approved types are there (their rates may have been updated since a first run)
  if (select count(*) from public.ledger_rates r
      where r.work_type in ('admin','writing','research','dev','design','strategy','qa','paralegal','database','security','ai')) <> 11 then
    raise exception 'self-check: the 11 approved types are not all in ledger_rates';
  end if;

  -- access: RLS on, owners read only, anon nothing, the API can't write rates
  if not (select relrowsecurity from pg_class where oid = 'public.ledger_rates'::regclass) then
    raise exception 'self-check: RLS is off on ledger_rates';
  end if;
  if has_table_privilege('anon', 'public.ledger_rates', 'select,insert,update,delete,truncate,references,trigger') then
    raise exception 'self-check: anon has a privilege on ledger_rates';
  end if;
  if has_table_privilege('authenticated', 'public.ledger_rates', 'insert,update,delete,truncate,references,trigger')
     or not has_table_privilege('authenticated', 'public.ledger_rates', 'select') then
    raise exception 'self-check: authenticated should have select only on ledger_rates';
  end if;
  if (select count(*) from pg_policies where schemaname = 'public' and tablename = 'ledger_rates') <> 1 then
    raise exception 'self-check: ledger_rates should have exactly one policy';
  end if;
  if has_function_privilege('anon', 'public.ledger_record(jsonb)', 'execute')
     or has_function_privilege('authenticated', 'public.ledger_record(jsonb)', 'execute') then
    raise exception 'self-check: ledger_record is callable by anon or authenticated';
  end if;

  -- behaviour, through the real ledger_record and trigger
  begin
    select rate_php into v_dev from public.ledger_rates where work_type = 'dev';
    select rate_php into v_qa from public.ledger_rates where work_type = 'qa';

    v_id := public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext, 'work_type', 'dev'));
    select work_type, hire_rate_php into v_row from public.ledger_sessions where id = v_id;
    if v_row.work_type is distinct from 'dev' or v_row.hire_rate_php is distinct from v_dev then
      raise exception 'self-check: a new dev entry was not valued at the dev rate';
    end if;

    perform public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext, 'work_type', 'not-a-type'));
    perform public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext));
    select work_type, hire_rate_php into v_row from public.ledger_sessions where id = v_id;
    if v_row.work_type is distinct from 'dev' or v_row.hire_rate_php is distinct from v_dev then
      raise exception 'self-check: an unknown or missing type changed an entry''s type';
    end if;

    update public.ledger_rates set rate_php = rate_php + 1 where work_type = 'dev';
    perform public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext, 'work_type', 'dev', 'title', 'x'));
    if (select hire_rate_php from public.ledger_sessions where id = v_id) is distinct from v_dev then
      raise exception 'self-check: a rate update rewrote an existing entry';
    end if;

    perform public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext, 'work_type', 'qa'));
    select work_type, hire_rate_php into v_row from public.ledger_sessions where id = v_id;
    if v_row.work_type is distinct from 'qa' or v_row.hire_rate_php is distinct from v_qa then
      raise exception 'self-check: changing the type did not re-value at the new type''s rate';
    end if;

    update public.ledger_sessions set hire_rate_php = 1 where id = v_id;
    if (select hire_rate_php from public.ledger_sessions where id = v_id) is distinct from v_qa then
      raise exception 'self-check: the snapshot rate could be overwritten directly';
    end if;

    v_id := public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext || '-2', 'work_type', 'bogus'));
    select work_type, hire_rate_php into v_row from public.ledger_sessions where id = v_id;
    if v_row.work_type is not null or v_row.hire_rate_php is not null then
      raise exception 'self-check: an unknown type on a new entry was not left empty';
    end if;

    raise exception using errcode = 'LDGOK', message = 'self-check passed; rolling back its test entries';
  exception when sqlstate 'LDGOK' then
    null;  -- everything inside the block above is undone here
  end;

  if exists (select 1 from public.ledger_sessions where external_id like 'hire-cost-selfcheck-%') then
    raise exception 'self-check: a test entry was left behind';
  end if;
end $$;

commit;
