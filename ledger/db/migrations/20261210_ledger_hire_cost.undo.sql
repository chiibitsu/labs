-- Undo for 20261210_ledger_hire_cost.sql.
--
-- What this does: puts public.ledger_record back exactly as it was before (the live body
-- read on 2026-12-10), then drops the snapshot trigger and its function, the two
-- ledger_sessions columns (work_type, hire_rate_php) and the ledger_rates table.
--
-- What is lost: every entry's type of work and the rate it was valued at, and the rates
-- table with any rate updated since. Nothing else changes: no other column, row, policy,
-- grant or function.
--
-- Before: put the page back to its version without the hire cost (revert the PR's
-- ledger/index.html) and deploy it; the new page reads the columns and table this drops.
--
-- Apply: one transaction. Safe to run twice. It refuses if ledger_record is neither this
-- migration's body nor the original, so a later change to it is never silently undone.

begin;

do $$
declare m text := (select md5(prosrc) from pg_proc where oid = 'public.ledger_record(jsonb)'::regprocedure);
begin
  if m is distinct from 'f990880f767ed7950897332325cfacda' and m is distinct from '1593818f22dff67fe97d074a7506840b' then
    raise exception 'ledger_record has changed since the hire-cost migration (md5 %); stop and re-read it', m;
  end if;
end $$;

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

drop trigger if exists ledger_sessions_snapshot_rate on public.ledger_sessions;
drop function if exists public.ledger_sessions_snapshot_rate();
alter table public.ledger_sessions drop column if exists hire_rate_php, drop column if exists work_type;
drop table if exists public.ledger_rates;

do $$
begin
  if md5((select prosrc from pg_proc where oid = 'public.ledger_record(jsonb)'::regprocedure)) <> '1593818f22dff67fe97d074a7506840b' then
    raise exception 'undo self-check: ledger_record is not back to its 2026-12-10 body';
  end if;
end $$;

commit;
