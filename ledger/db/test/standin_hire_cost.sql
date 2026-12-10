-- STAND-IN additions for the hire-cost tests, layered on standin_schema.sql.
-- Copied from the live ledger on 2026-12-10 (read-only, pg_get_functiondef and
-- information_schema): ledger_record's body verbatim, its grants, the owner check and
-- the owner policy. Guessed, not read: ledger_actions.line_hash's expression (only
-- its name and the unique (session_id, line_hash) were read) and auth.jwt(), which is
-- Supabase's and is faked here from a session setting.

alter table public.ledger_sessions add column receipt_url text, add column updated_at timestamptz default now();
alter table public.ledger_actions add column line_hash text generated always as (md5(line)) stored;
alter table public.ledger_actions add constraint ledger_actions_session_id_line_hash_key unique (session_id, line_hash);

create schema if not exists auth;
create or replace function auth.jwt() returns jsonb language sql stable as
$$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
grant usage on schema auth to anon, authenticated;
grant execute on function auth.jwt() to anon, authenticated;

create table public.ledger_owners (email text primary key, created_at timestamptz default now());
alter table public.ledger_owners enable row level security;
insert into public.ledger_owners (email) values ('owner@example.com');

create function public.ledger_is_owner() returns boolean language sql stable security definer set search_path to '' as $function$
  select exists (
    select 1 from public.ledger_owners o
    where lower(o.email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  );
$function$;

create policy ledger_sessions_owner on public.ledger_sessions for all to authenticated
  using ((select public.ledger_is_owner())) with check ((select public.ledger_is_owner()));

create function public.ledger_record(p_entry jsonb)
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
  a jsonb;
begin
  if v_ext is not null then
    select id into v_id from public.ledger_sessions where source = v_source and external_id = v_ext;
  end if;

  if v_id is null then
    insert into public.ledger_sessions (source, external_id, title, project, started_at, ended_at,
      ai_minutes, you_minutes, human_minutes, human_low, human_high, estimate_basis, receipt_url,
      cost_usd, tokens_input, tokens_cache_read, tokens_output, model_usage, cost_basis)
    values (v_source, v_ext, coalesce(p_entry ->> 'title', p_entry ->> 'title_if_empty'), p_entry ->> 'project',
      coalesce((p_entry ->> 'started_at')::timestamptz, now()), (p_entry ->> 'ended_at')::timestamptz,
      (p_entry ->> 'ai_minutes')::numeric, (p_entry ->> 'you_minutes')::numeric,
      (p_entry ->> 'human_minutes')::numeric, (p_entry ->> 'human_low')::numeric,
      (p_entry ->> 'human_high')::numeric, p_entry ->> 'estimate_basis', p_entry ->> 'receipt_url',
      (p_entry ->> 'cost_usd')::numeric, (p_entry ->> 'tokens_input')::bigint,
      (p_entry ->> 'tokens_cache_read')::bigint, (p_entry ->> 'tokens_output')::bigint,
      p_entry -> 'model_usage', v_basis)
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
-- live grants: postgres and service_role only
revoke all on function public.ledger_record(jsonb) from public, anon, authenticated;
grant execute on function public.ledger_record(jsonb) to service_role;
