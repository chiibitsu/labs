-- Ledger: what Chii actually pays for her AI tools.
--
-- What this changes (and nothing else): one new table, public.ledger_plans, one row per
-- payment (an invoice or a charge): the tool, the amount, its currency, and the period it
-- pays for. The ledger page shows "AI cost: what I paid" by spreading each payment evenly
-- over the days of its period and counting only the days a view covers, next to the
-- standard per-use price it already shows. A one-off charge is a row whose period is a
-- single day. Owners can read it;
-- signed-in and anonymous API callers cannot change it (the service key still can, as for
-- every table). Rows are added in the SQL editor:
--   insert into public.ledger_plans (tool, amount, currency, period_start, period_end, note)
--   values ('claude', 100, 'USD', '2026-11-01', '2026-11-30', 'Max, invoice ...');
--   A one-off charge: the same, with period_start = period_end = the day it was charged.
--
-- Why: Chii, 2026-12-10, after the hire-cost totals came out: "show both." Per-use prices
-- made AI look dearer than hiring, but she pays flat plans. Rows are payments, not a
-- monthly fee, because her real data is invoices (CAIO, relaying her, the same day).
--
-- What this does NOT touch: any other table, function, policy, grant or row. No rows are
-- added; the page says "Plan fees not set" until there are some.
--
-- Apply: one transaction. Safe to run twice (never touches rows already there).
-- Undo: put the old page back first (it reads this table), then:
--   drop table if exists public.ledger_plans;
-- Every payment row is lost with it.

begin;

create table if not exists public.ledger_plans (
  id          bigint generated always as identity primary key,
  tool         text not null check (tool ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(tool) <= 40),
  amount       numeric(12, 2) not null check (amount > 0),
  currency     text not null check (currency in ('PHP', 'USD')),
  period_start date not null,
  period_end   date not null check (period_end >= period_start),
  note         text
);
alter table public.ledger_plans enable row level security;
-- Supabase grants new tables to anon and authenticated; take that back, then allow
-- owners to read only. Writes go through the SQL editor.
revoke all on public.ledger_plans from anon, authenticated;
revoke all on sequence public.ledger_plans_id_seq from anon, authenticated;
grant select on public.ledger_plans to authenticated;
drop policy if exists ledger_plans_owner_read on public.ledger_plans;
create policy ledger_plans_owner_read on public.ledger_plans for select to authenticated
  using ((select public.ledger_is_owner()));

-- Self-check against the real table. The row checks run inside a block that is always
-- rolled back, so they leave no row behind (they do use up a few id numbers; harmless).
do $$
declare v_bad int := 0; v_before bigint := (select count(*) from public.ledger_plans);
begin
  if not (select relrowsecurity from pg_class where oid = 'public.ledger_plans'::regclass) then
    raise exception 'self-check: RLS is off on ledger_plans';
  end if;
  if has_table_privilege('anon', 'public.ledger_plans', 'select,insert,update,delete,truncate,references,trigger') then
    raise exception 'self-check: anon has a privilege on ledger_plans';
  end if;
  if has_table_privilege('authenticated', 'public.ledger_plans', 'insert,update,delete,truncate,references,trigger')
     or not has_table_privilege('authenticated', 'public.ledger_plans', 'select') then
    raise exception 'self-check: authenticated should have select only on ledger_plans';
  end if;
  if has_sequence_privilege('anon', 'public.ledger_plans_id_seq', 'usage,select,update')
     or has_sequence_privilege('authenticated', 'public.ledger_plans_id_seq', 'usage,select,update') then
    raise exception 'self-check: anon or authenticated has a privilege on the plans id sequence';
  end if;
  if (select count(*) from pg_policies where schemaname = 'public' and tablename = 'ledger_plans') <> 1 then
    raise exception 'self-check: ledger_plans should have exactly one policy';
  end if;

  begin
    insert into public.ledger_plans (tool, amount, currency, period_start, period_end)
    values ('claude', 100, 'USD', date '2026-11-01', date '2026-11-30'),
           ('grok-caio', 1500, 'PHP', date '2026-12-05', date '2026-12-05');
    begin insert into public.ledger_plans (tool, amount, currency, period_start, period_end) values ('claude', 1, 'EUR', current_date, current_date);
      exception when check_violation then v_bad := v_bad + 1; end;
    begin insert into public.ledger_plans (tool, amount, currency, period_start, period_end) values ('claude', 0, 'USD', current_date, current_date);
      exception when check_violation then v_bad := v_bad + 1; end;
    begin insert into public.ledger_plans (tool, amount, currency, period_start, period_end) values ('claude', 1, 'USD', date '2026-12-02', date '2026-12-01');
      exception when check_violation then v_bad := v_bad + 1; end;
    begin insert into public.ledger_plans (tool, amount, currency, period_start, period_end) values ('Claude <b>', 1, 'USD', current_date, current_date);
      exception when check_violation then v_bad := v_bad + 1; end;
    begin insert into public.ledger_plans (tool, amount, currency, period_start) values ('claude', 1, 'USD', current_date);
      exception when not_null_violation then v_bad := v_bad + 1; end;
    if v_bad <> 5 then
      raise exception 'self-check: % of 5 bad payment rows were refused', v_bad;
    end if;
    raise exception using errcode = 'LDGOK', message = 'self-check passed; rolling back its test rows';
  exception when sqlstate 'LDGOK' then
    null;
  end;
  if (select count(*) from public.ledger_plans) <> v_before then
    raise exception 'self-check: a test plan row was left behind';
  end if;
end $$;

commit;
