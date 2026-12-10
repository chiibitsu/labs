# Audit Pack: Ledger hire cost (chiibitsu/labs PR #35)

## 1. What this change is
The ledger page now shows, for each logged AI session, what it would have cost to hire a person for the time it saved (saved hours × an hourly rate for that type of work) next to its AI cost, both in pesos, with day and all-time totals and a popup listing the rates and sources. Chii approved the four acceptance sentences on 2026-12-10 ("Yes approved, build it"). Rates live in a new `ledger_rates` table; each entry keeps the rate it was valued at.

## 2. Builder's own risk statement
- **Least sure:** that the live `ledger_record` source is byte-identical to what I read (md5 guard refuses otherwise, fail-safe; the undo has the same guard), and behaviour as hosted Supabase's non-superuser `postgres` (not run; every statement acts on objects postgres owns).
- **Would attack first:** `ledger_record` (SECURITY DEFINER, reachable by anon via `ledger_ingest` with an intake token). New input `work_type` is only used in an exact-match subselect against `ledger_rates`; unknown → null.
- **Trigger runs as invoker:** if a future role could write sessions without reading rates, the snapshot would silently be null. No such role today.
- **Intake-token callers** can now choose a type (and so a rate) for their own entries, and a re-send can switch it (re-valued at the current rate); they could already set human_minutes, so no new kind of power.
- **Money math:** per-entry values rounded for display, totals summed unrounded then rounded (±₱1 visible drift possible). Negative saved clamped to ₱0. USD→PHP 64.20 constant in page JS. "AI cost" beside the hire total covers all entries; the hire total covers only typed, estimated ones (the left-out note says how many).
- **Self-check on first apply** checks the 11 types exist, not their values (so a re-run after a rate update passes); a pre-existing ledger_rates table with wrong rows would pass. None exists on the live DB.
- **Sources:** 8 of 11 PH rate pages refused the reader (410/403); figures come from search listings, said so in each source note.
- **Shortcut:** page has no way to set a type; existing rows are typed by a separate SQL file run by the CAIO (not in this repo); sessions logged only by the Stop hook carry no type.

## 3. Data & permissions context
- `ledger_sessions` (RLS, owner-only ALL policy) gets `work_type` (FK → ledger_rates, no cascade) and `hire_rate_php`. Neither is exposed by `ledger_read_numbers` (fixed column list).
- `ledger_rates`: RLS on; one SELECT policy for owners; anon has no privileges; authenticated has SELECT only; writes via SQL editor or service key.
- `ledger_record`: SECURITY DEFINER, search_path '', EXECUTE postgres + service_role only (unchanged). Callers: `ledger_ingest` (intake token), `ledger_add` (owner).
- Trigger function: invoker, search_path '', EXECUTE revoked from public/anon/authenticated.
- No personal data added. Page: every DB string through `esc()`; source links rendered only for `https://` and the DB check also enforces it.

## 4. The diff
`git diff main...6b5b602` (the reviewed head). No secrets or personal data in it; nothing redacted. The publishable Supabase key appears only as an unchanged context line; test emails are example.com.

```diff
diff --git a/ledger/FORMAT.md b/ledger/FORMAT.md
index 99ef962..75a9526 100644
--- a/ledger/FORMAT.md
+++ b/ledger/FORMAT.md
@@ -15,13 +15,22 @@ the tool did not report it. Never send 0 or a guess for "unknown".**
 | **tokens** | `tokens_input`, `tokens_cache_read`, `tokens_output` | `tokens_input` includes tokens written to cache. Whole numbers ≥ 0. |
 | **AI minutes** | `ai_minutes` | Minutes the AI was working. Number ≥ 0. |
 | **cost** | `cost_usd` + `cost_basis` | Both or neither. `cost_basis`: `reported` (the tool said so), `estimate` (we priced the tokens from list prices), `partial` (only some models could be priced), `manual` (typed by hand). |
+| **type of work** | `work_type` | One of `admin`, `writing`, `research`, `dev`, `design`, `strategy`, `qa`, `paralegal`, `database`, `security`, `ai` (the `ledger_rates` table; meanings below). Pick the one a person you'd hire for this output would be. Values the database doesn't know are ignored, never an error: a new entry is left without a type, and a re-send keeps the type already stored. |
 | (optional) | `external_id`, `title`, `you_minutes`, `human_minutes`, … | Same as today; see `plugin/scripts/ledger.py`. |
 
+**Types of work** (`work_type`), and what the page values each saved hour at, are rows in
+`ledger_rates`; the page's "rates" link shows them with their sources. `admin` admin &
+assistant work · `writing` writing & editing · `research` research & analysis · `dev` web &
+software building · `design` design · `strategy` strategy & consulting · `qa` code review &
+testing · `paralegal` paralegal drafting · `database` database design · `security` security
+review · `ai` AI engineering. An entry keeps the rate it was valued at when its type was set;
+a later rate change applies only to entries typed after it.
+
 **Cost on a subscription is an API-price equivalent, not money spent.**
 The ledger page and the CSV should say so wherever cost is shown.
 
-The only new field is `model` (a client-side convenience). The database stores the
-model inside the existing `model_usage` column; no database change.
+`model` is a client-side convenience: the database stores the model inside the existing
+`model_usage` column.
 
 Send it with:
 
diff --git a/ledger/README.md b/ledger/README.md
index 51aeaa1..d50ecef 100644
--- a/ledger/README.md
+++ b/ledger/README.md
@@ -59,6 +59,11 @@ the line to retry; it never invents numbers.
   it counted (`estimate_basis`). Mark estimates *too low / about right / too high* on
   the page each week; that calibration is what makes the data worth something.
 - **Saved** = human-equivalent − your time. Sessions without an estimate aren't counted.
+- **Would have cost to hire:** saved hours × the hourly rate for the entry's type of
+  work (`work_type`), shown in pesos next to the AI cost (converted at USD 1 = ₱64.20).
+  Rates are the lowest credible ones, in the `ledger_rates` table; the page's "rates"
+  link shows them and their sources. Entries without a type or an estimate aren't counted; one where your
+  time exceeded the estimate counts as ₱0, never negative.
 - **Cost & tokens:** Claude Code writes a running cost total and per-model token
   counts into every transcript; the hook records them as reported (`cost_basis =
   reported`). That's the API-equivalent cost: on a subscription it isn't your bill,
diff --git a/ledger/db/README.md b/ledger/db/README.md
index b9a8bbd..0716549 100644
--- a/ledger/db/README.md
+++ b/ledger/db/README.md
@@ -53,9 +53,24 @@ Supabase → `chiibitsu-labs` → SQL Editor:
 
 Neither line works through the API, only in the SQL editor.
 
+## Hire cost (`20261210_ledger_hire_cost.sql`)
+
+Adds `ledger_rates` (one hourly rate per type of work, with its source) and two columns on
+`ledger_sessions`: `work_type` and `hire_rate_php`, the rate the entry was valued at. A
+trigger copies the rate when a type is first set or changed, so a later rate change never
+rewrites an older entry. Owners can read the rates; changing one is an SQL editor job:
+`update public.ledger_rates set rate_php = ... , source_url = '...', source_note = '...', data_as_of = '...' where work_type = '...';`
+The migration refuses to run if `ledger_record` has changed since it was written.
+Undo: put the old page back first, then run `migrations/20261210_ledger_hire_cost.undo.sql`.
+
+**Order:** apply the migration before the page change goes live: the page reads the new
+columns and table, and fails to load without them.
+
 ## Tests
 
 `bash ledger/db/test/run.sh` builds a throwaway local Postgres with a **stand-in**
 ledger (`test/standin_schema.sql`: the table and column names the ledger page and
 client already use; the column types are guesses), applies the migration twice and
-checks the door. It never touches the real ledger.
+checks the door, then applies the hire-cost migration, compares the old and new
+`ledger_record` on the same entries, and checks the rates, the snapshot and the undo. It never
+touches the real ledger.
diff --git a/ledger/db/migrations/20261210_ledger_hire_cost.sql b/ledger/db/migrations/20261210_ledger_hire_cost.sql
new file mode 100644
index 0000000..f490a1f
--- /dev/null
+++ b/ledger/db/migrations/20261210_ledger_hire_cost.sql
@@ -0,0 +1,305 @@
+-- Ledger: what each entry would have cost to hire, next to its AI cost.
+--
+-- What this changes:
+--   1. New table public.ledger_rates: one row per type of work (work_type, label, market,
+--      rate_php per hour, source_url, source_note, data_as_of), seeded with the 11 rates
+--      Chii approved on 2026-12-10. Owners can read it; signed-in and anonymous API callers
+--      cannot change it (the service key still can, as for every table). Rates are updated in the SQL editor (see "Update a rate" below), no code change.
+--   2. public.ledger_sessions gets two nullable columns:
+--        work_type      the type of work (must be a ledger_rates row, or empty)
+--        hire_rate_php  the rate the entry was valued at, copied when its type is set
+--   3. A trigger on ledger_sessions keeps hire_rate_php a snapshot: it is copied from
+--      ledger_rates when work_type is first set or changed, and otherwise never moves,
+--      so a later rate update does not rewrite history. This covers every way a type
+--      can be set: ledger_record, an owner writing through the API, and the SQL editor
+--      backfill. (The page has no type field yet; types come from the logging tools.)
+--   4. public.ledger_record (behind ledger_ingest and ledger_add) also reads
+--      p_entry->>'work_type'. A known type is stored; an unknown or missing one is
+--      treated as not sent (null on a new entry, the old type kept on a re-send),
+--      never an error.
+--
+-- Why: Chii, 2026-12-10: "Yes approved, build it" (hire cost next to AI cost; rates in
+-- the database; each entry keeps the rate it was valued at).
+--
+-- What this does NOT touch: any existing row's values (the two new columns start empty),
+-- ledger_ingest, ledger_add, ledger_read_numbers (its column list is fixed, so the new
+-- columns are not exposed there), any token, any other policy or grant, any other table.
+-- ledger_record keeps every existing behaviour: its body is the live one with three
+-- work_type lines added. Widening only.
+--
+-- Apply: one transaction. Safe to run twice (a re-run never overwrites a rate already
+-- in the table). It refuses to run if the live ledger_record is not the one this was
+-- written against (read from the live database on 2026-12-10), so a change made there
+-- since is never silently replaced.
+--
+-- Update a rate (later, SQL editor): update public.ledger_rates set rate_php = 120,
+--   source_url = '...', source_note = '...', data_as_of = '...' where work_type = 'admin';
+--   Only entries typed after that use the new rate. To re-value one entry on purpose,
+--   set its work_type to null, then back.
+--
+-- Undo: run 20261210_ledger_hire_cost.undo.sql. It restores the old ledger_record and
+-- drops the trigger, the two columns and the table, so every entry's type and snapshot
+-- rate is lost. Nothing else changes.
+
+begin;
+
+-- 0. Refuse if ledger_record is neither the live body this was written against nor
+--    this migration's own body (a re-run).
+do $$
+declare m text;
+begin
+  select md5(prosrc) into m from pg_proc where oid = 'public.ledger_record(jsonb)'::regprocedure;
+  if m is distinct from '1593818f22dff67fe97d074a7506840b'
+     and m is distinct from 'f990880f767ed7950897332325cfacda' then
+    raise exception 'ledger_record has changed since this migration was written (md5 %); stop and re-read it', m;
+  end if;
+end $$;
+
+-- 1. Rates.
+create table if not exists public.ledger_rates (
+  work_type   text primary key check (work_type ~ '^[a-z]{1,30}$'),
+  label       text not null check (btrim(label) <> ''),
+  market      text not null check (btrim(market) <> ''),
+  rate_php    numeric(10, 2) not null check (rate_php > 0),
+  source_url  text not null check (source_url ~ '^https://[^\s"''<>]+$'),
+  source_note text,
+  data_as_of  text
+);
+alter table public.ledger_rates enable row level security;
+-- Supabase grants new tables to anon and authenticated; take that back, then allow
+-- owners to read only. Writes go through the SQL editor.
+revoke all on public.ledger_rates from anon, authenticated;
+grant select on public.ledger_rates to authenticated;
+drop policy if exists ledger_rates_owner_read on public.ledger_rates;
+create policy ledger_rates_owner_read on public.ledger_rates for select to authenticated
+  using ((select public.ledger_is_owner()));
+
+insert into public.ledger_rates (work_type, label, market, rate_php, source_url, source_note, data_as_of) values
+  ('admin', 'Admin & assistant work', 'PH', 100,
+   'https://www.payscale.com/research/PH/Job=Virtual_Assistant/Hourly_Rate/268abcd5/Office-Administration',
+   'Payscale, Virtual Assistant (office administration), average hourly rate. Figure from the source''s search listing.', null),
+  ('writing', 'Writing & editing', 'PH', 86,
+   'https://ph.indeed.com/career/freelance-writer/salaries',
+   'Indeed, freelance writer, PHP 13,792 a month ÷ 160 hours. Figure from the source''s search listing.', null),
+  ('research', 'Research & analysis', 'PH', 195,
+   'https://www.payscale.com/research/PH/Job=Market_Research_Analyst/Salary',
+   'Payscale, Market Research Analyst, PHP 373,730 a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
+  ('dev', 'Web & software building', 'PH', 250,
+   'https://www.payscale.com/research/PH/Job=Software_Engineer/Salary',
+   'Payscale, Software Engineer, PHP 481k a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
+  ('design', 'Design', 'PH (Manila)', 124,
+   'https://www.payscale.com/research/PH/Job=Graphic_Designer/Salary/4d056f37/Manila-Graphic-Design',
+   'Payscale, Graphic Designer in Manila, PHP 237,287 a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
+  ('strategy', 'Strategy & consulting', 'PH', 315,
+   'https://www.payscale.com/research/PH/Job=Management_Consultant/Salary',
+   'Payscale, Management Consultant, PHP 604,154 a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
+  ('qa', 'Code review & testing', 'PH', 111,
+   'https://www.payscale.com/research/PH/Job=Quality_Assurance_(QA)_Engineer/Salary/e7c67496/Entry-Level',
+   'Payscale, QA Engineer (entry level), PHP 214,052 a year ÷ 1,920 hours. Figure from the source''s search listing.', null),
+  ('paralegal', 'Paralegal drafting', 'PH', 143,
+   'https://ph.indeed.com/career/paralegal-assistant/salaries',
+   'Indeed, paralegal assistant, PHP 22,880 a month ÷ 160 hours. Figure from the source''s search listing.', null),
+  ('database', 'Database design', 'US', 1677,
+   'https://www.bls.gov/oes/2023/may/oes151242.htm',
+   'BLS OEWS, 15-1242 Database Administrators, 10th percentile USD 26.12 an hour × 64.20.', 'May 2023'),
+  ('security', 'Security review', 'US', 2137,
+   'https://www.bls.gov/oes/2023/may/oes151212.htm',
+   'BLS OEWS, 15-1212 Information Security Analysts, 10th percentile USD 33.28 an hour × 64.20.', 'May 2023'),
+  ('ai', 'AI engineering', 'US', 2514,
+   'https://www.bls.gov/oes/2023/may/oes151221.htm',
+   'BLS OEWS, 15-1221 Computer and Information Research Scientists, 10th percentile USD 39.16 an hour × 64.20.', 'May 2023')
+on conflict (work_type) do nothing;
+
+-- 2. The two columns. The foreign key keeps a rate row from being deleted while an entry uses it.
+alter table public.ledger_sessions
+  add column if not exists work_type text references public.ledger_rates (work_type),
+  add column if not exists hire_rate_php numeric(10, 2);
+
+-- 3. The snapshot. Runs as the caller (owners can read rates; ledger_record runs as its owner).
+create or replace function public.ledger_sessions_snapshot_rate()
+returns trigger
+language plpgsql
+set search_path = ''
+as $$
+begin
+  if new.work_type is null then
+    new.hire_rate_php := null;
+  elsif tg_op = 'INSERT' or new.work_type is distinct from old.work_type then
+    select r.rate_php into new.hire_rate_php from public.ledger_rates r where r.work_type = new.work_type;
+  else
+    new.hire_rate_php := old.hire_rate_php;
+  end if;
+  return new;
+end;
+$$;
+revoke all on function public.ledger_sessions_snapshot_rate() from public, anon, authenticated;
+
+drop trigger if exists ledger_sessions_snapshot_rate on public.ledger_sessions;
+create trigger ledger_sessions_snapshot_rate
+  before insert or update on public.ledger_sessions
+  for each row execute function public.ledger_sessions_snapshot_rate();
+
+-- 4. ledger_record: the live body, plus v_type and the two work_type lines.
+--    CREATE OR REPLACE keeps its owner and grants (postgres and service_role only).
+create or replace function public.ledger_record(p_entry jsonb)
+ returns uuid
+ language plpgsql
+ security definer
+ set search_path to ''
+as $function$
+declare
+  v_id uuid;
+  v_source text := coalesce(nullif(p_entry ->> 'source', ''), 'other');
+  v_ext text := nullif(p_entry ->> 'external_id', '');
+  v_basis text := case when p_entry ->> 'cost_basis' in ('reported','partial','manual','estimate') then p_entry ->> 'cost_basis'
+                       when p_entry ? 'cost_usd' then 'manual' end;
+  v_type text := (select r.work_type from public.ledger_rates r where r.work_type = p_entry ->> 'work_type');
+  a jsonb;
+begin
+  if v_ext is not null then
+    select id into v_id from public.ledger_sessions where source = v_source and external_id = v_ext;
+  end if;
+
+  if v_id is null then
+    insert into public.ledger_sessions (source, external_id, title, project, started_at, ended_at,
+      ai_minutes, you_minutes, human_minutes, human_low, human_high, estimate_basis, receipt_url,
+      cost_usd, tokens_input, tokens_cache_read, tokens_output, model_usage, cost_basis, work_type)
+    values (v_source, v_ext, coalesce(p_entry ->> 'title', p_entry ->> 'title_if_empty'), p_entry ->> 'project',
+      coalesce((p_entry ->> 'started_at')::timestamptz, now()), (p_entry ->> 'ended_at')::timestamptz,
+      (p_entry ->> 'ai_minutes')::numeric, (p_entry ->> 'you_minutes')::numeric,
+      (p_entry ->> 'human_minutes')::numeric, (p_entry ->> 'human_low')::numeric,
+      (p_entry ->> 'human_high')::numeric, p_entry ->> 'estimate_basis', p_entry ->> 'receipt_url',
+      (p_entry ->> 'cost_usd')::numeric, (p_entry ->> 'tokens_input')::bigint,
+      (p_entry ->> 'tokens_cache_read')::bigint, (p_entry ->> 'tokens_output')::bigint,
+      p_entry -> 'model_usage', v_basis, v_type)
+    returning id into v_id;
+  else
+    update public.ledger_sessions s set
+      title = coalesce(p_entry ->> 'title', s.title, p_entry ->> 'title_if_empty'),
+      project = coalesce(p_entry ->> 'project', s.project),
+      started_at = least(s.started_at, coalesce((p_entry ->> 'started_at')::timestamptz, s.started_at)),
+      ended_at = greatest(s.ended_at, coalesce((p_entry ->> 'ended_at')::timestamptz, s.ended_at)),
+      ai_minutes = coalesce((p_entry ->> 'ai_minutes')::numeric, s.ai_minutes),
+      you_minutes = coalesce((p_entry ->> 'you_minutes')::numeric, s.you_minutes),
+      human_minutes = coalesce((p_entry ->> 'human_minutes')::numeric, s.human_minutes),
+      human_low = coalesce((p_entry ->> 'human_low')::numeric, s.human_low),
+      human_high = coalesce((p_entry ->> 'human_high')::numeric, s.human_high),
+      estimate_basis = coalesce(p_entry ->> 'estimate_basis', s.estimate_basis),
+      receipt_url = coalesce(p_entry ->> 'receipt_url', s.receipt_url),
+      cost_usd = coalesce((p_entry ->> 'cost_usd')::numeric, s.cost_usd),
+      tokens_input = coalesce((p_entry ->> 'tokens_input')::bigint, s.tokens_input),
+      tokens_cache_read = coalesce((p_entry ->> 'tokens_cache_read')::bigint, s.tokens_cache_read),
+      tokens_output = coalesce((p_entry ->> 'tokens_output')::bigint, s.tokens_output),
+      model_usage = coalesce(p_entry -> 'model_usage', s.model_usage),
+      cost_basis = coalesce(v_basis, s.cost_basis),
+      work_type = coalesce(v_type, s.work_type),
+      updated_at = now()
+    where s.id = v_id;
+  end if;
+
+  if jsonb_typeof(p_entry -> 'actions') = 'array' then
+    for a in select * from jsonb_array_elements(p_entry -> 'actions') loop
+      if jsonb_typeof(a) = 'string' then
+        if length(trim(a #>> '{}')) > 0 then
+          insert into public.ledger_actions (session_id, line) values (v_id, left(trim(a #>> '{}'), 500))
+          on conflict (session_id, line_hash) do nothing;
+        end if;
+      elsif jsonb_typeof(a) = 'object' and length(trim(coalesce(a ->> 'line', ''))) > 0 then
+        insert into public.ledger_actions (session_id, line, kind, at)
+        values (v_id, left(trim(a ->> 'line'), 500),
+          case when a ->> 'kind' in ('did','drafted','handled','handed_back','note') then a ->> 'kind' else 'did' end,
+          coalesce((a ->> 'at')::timestamptz, now()))
+        on conflict (session_id, line_hash) do nothing;
+      end if;
+    end loop;
+  end if;
+
+  return v_id;
+end;
+$function$;
+
+-- 5. Self-check against the real objects. Any failure rolls the whole apply back.
+--    The behaviour checks run inside a block that is always rolled back, so they
+--    leave no entry and no rate change behind.
+do $$
+declare
+  v_id uuid; v_row record; v_dev numeric; v_qa numeric;
+  v_ext text := 'hire-cost-selfcheck-' || md5(clock_timestamp()::text);
+begin
+  -- the 11 approved types are there (their rates may have been updated since a first run)
+  if (select count(*) from public.ledger_rates r
+      where r.work_type in ('admin','writing','research','dev','design','strategy','qa','paralegal','database','security','ai')) <> 11 then
+    raise exception 'self-check: the 11 approved types are not all in ledger_rates';
+  end if;
+
+  -- access: RLS on, owners read only, anon nothing, the API can't write rates
+  if not (select relrowsecurity from pg_class where oid = 'public.ledger_rates'::regclass) then
+    raise exception 'self-check: RLS is off on ledger_rates';
+  end if;
+  if has_table_privilege('anon', 'public.ledger_rates', 'select,insert,update,delete,truncate,references,trigger') then
+    raise exception 'self-check: anon has a privilege on ledger_rates';
+  end if;
+  if has_table_privilege('authenticated', 'public.ledger_rates', 'insert,update,delete,truncate,references,trigger')
+     or not has_table_privilege('authenticated', 'public.ledger_rates', 'select') then
+    raise exception 'self-check: authenticated should have select only on ledger_rates';
+  end if;
+  if (select count(*) from pg_policies where schemaname = 'public' and tablename = 'ledger_rates') <> 1 then
+    raise exception 'self-check: ledger_rates should have exactly one policy';
+  end if;
+  if has_function_privilege('anon', 'public.ledger_record(jsonb)', 'execute')
+     or has_function_privilege('authenticated', 'public.ledger_record(jsonb)', 'execute') then
+    raise exception 'self-check: ledger_record is callable by anon or authenticated';
+  end if;
+
+  -- behaviour, through the real ledger_record and trigger
+  begin
+    select rate_php into v_dev from public.ledger_rates where work_type = 'dev';
+    select rate_php into v_qa from public.ledger_rates where work_type = 'qa';
+
+    v_id := public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext, 'work_type', 'dev'));
+    select work_type, hire_rate_php into v_row from public.ledger_sessions where id = v_id;
+    if v_row.work_type is distinct from 'dev' or v_row.hire_rate_php is distinct from v_dev then
+      raise exception 'self-check: a new dev entry was not valued at the dev rate';
+    end if;
+
+    perform public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext, 'work_type', 'not-a-type'));
+    perform public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext));
+    select work_type, hire_rate_php into v_row from public.ledger_sessions where id = v_id;
+    if v_row.work_type is distinct from 'dev' or v_row.hire_rate_php is distinct from v_dev then
+      raise exception 'self-check: an unknown or missing type changed an entry''s type';
+    end if;
+
+    update public.ledger_rates set rate_php = rate_php + 1 where work_type = 'dev';
+    perform public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext, 'work_type', 'dev', 'title', 'x'));
+    if (select hire_rate_php from public.ledger_sessions where id = v_id) is distinct from v_dev then
+      raise exception 'self-check: a rate update rewrote an existing entry';
+    end if;
+
+    perform public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext, 'work_type', 'qa'));
+    select work_type, hire_rate_php into v_row from public.ledger_sessions where id = v_id;
+    if v_row.work_type is distinct from 'qa' or v_row.hire_rate_php is distinct from v_qa then
+      raise exception 'self-check: changing the type did not re-value at the new type''s rate';
+    end if;
+
+    update public.ledger_sessions set hire_rate_php = 1 where id = v_id;
+    if (select hire_rate_php from public.ledger_sessions where id = v_id) is distinct from v_qa then
+      raise exception 'self-check: the snapshot rate could be overwritten directly';
+    end if;
+
+    v_id := public.ledger_record(jsonb_build_object('source', 'other', 'external_id', v_ext || '-2', 'work_type', 'bogus'));
+    select work_type, hire_rate_php into v_row from public.ledger_sessions where id = v_id;
+    if v_row.work_type is not null or v_row.hire_rate_php is not null then
+      raise exception 'self-check: an unknown type on a new entry was not left empty';
+    end if;
+
+    raise exception using errcode = 'LDGOK', message = 'self-check passed; rolling back its test entries';
+  exception when sqlstate 'LDGOK' then
+    null;  -- everything inside the block above is undone here
+  end;
+
+  if exists (select 1 from public.ledger_sessions where external_id like 'hire-cost-selfcheck-%') then
+    raise exception 'self-check: a test entry was left behind';
+  end if;
+end $$;
+
+commit;
diff --git a/ledger/db/migrations/20261210_ledger_hire_cost.undo.sql b/ledger/db/migrations/20261210_ledger_hire_cost.undo.sql
new file mode 100644
index 0000000..c13ed79
--- /dev/null
+++ b/ledger/db/migrations/20261210_ledger_hire_cost.undo.sql
@@ -0,0 +1,114 @@
+-- Undo for 20261210_ledger_hire_cost.sql.
+--
+-- What this does: puts public.ledger_record back exactly as it was before (the live body
+-- read on 2026-12-10), then drops the snapshot trigger and its function, the two
+-- ledger_sessions columns (work_type, hire_rate_php) and the ledger_rates table.
+--
+-- What is lost: every entry's type of work and the rate it was valued at, and the rates
+-- table with any rate updated since. Nothing else changes: no other column, row, policy,
+-- grant or function.
+--
+-- Before: put the page back to its version without the hire cost (revert the PR's
+-- ledger/index.html) and deploy it; the new page reads the columns and table this drops.
+--
+-- Apply: one transaction. Safe to run twice. It refuses if ledger_record is neither this
+-- migration's body nor the original, so a later change to it is never silently undone.
+
+begin;
+
+do $$
+declare m text := (select md5(prosrc) from pg_proc where oid = 'public.ledger_record(jsonb)'::regprocedure);
+begin
+  if m is distinct from 'f990880f767ed7950897332325cfacda' and m is distinct from '1593818f22dff67fe97d074a7506840b' then
+    raise exception 'ledger_record has changed since the hire-cost migration (md5 %); stop and re-read it', m;
+  end if;
+end $$;
+
+create or replace function public.ledger_record(p_entry jsonb)
+ returns uuid
+ language plpgsql
+ security definer
+ set search_path to ''
+as $function$
+declare
+  v_id uuid;
+  v_source text := coalesce(nullif(p_entry ->> 'source', ''), 'other');
+  v_ext text := nullif(p_entry ->> 'external_id', '');
+  v_basis text := case when p_entry ->> 'cost_basis' in ('reported','partial','manual','estimate') then p_entry ->> 'cost_basis'
+                       when p_entry ? 'cost_usd' then 'manual' end;
+  a jsonb;
+begin
+  if v_ext is not null then
+    select id into v_id from public.ledger_sessions where source = v_source and external_id = v_ext;
+  end if;
+
+  if v_id is null then
+    insert into public.ledger_sessions (source, external_id, title, project, started_at, ended_at,
+      ai_minutes, you_minutes, human_minutes, human_low, human_high, estimate_basis, receipt_url,
+      cost_usd, tokens_input, tokens_cache_read, tokens_output, model_usage, cost_basis)
+    values (v_source, v_ext, coalesce(p_entry ->> 'title', p_entry ->> 'title_if_empty'), p_entry ->> 'project',
+      coalesce((p_entry ->> 'started_at')::timestamptz, now()), (p_entry ->> 'ended_at')::timestamptz,
+      (p_entry ->> 'ai_minutes')::numeric, (p_entry ->> 'you_minutes')::numeric,
+      (p_entry ->> 'human_minutes')::numeric, (p_entry ->> 'human_low')::numeric,
+      (p_entry ->> 'human_high')::numeric, p_entry ->> 'estimate_basis', p_entry ->> 'receipt_url',
+      (p_entry ->> 'cost_usd')::numeric, (p_entry ->> 'tokens_input')::bigint,
+      (p_entry ->> 'tokens_cache_read')::bigint, (p_entry ->> 'tokens_output')::bigint,
+      p_entry -> 'model_usage', v_basis)
+    returning id into v_id;
+  else
+    update public.ledger_sessions s set
+      title = coalesce(p_entry ->> 'title', s.title, p_entry ->> 'title_if_empty'),
+      project = coalesce(p_entry ->> 'project', s.project),
+      started_at = least(s.started_at, coalesce((p_entry ->> 'started_at')::timestamptz, s.started_at)),
+      ended_at = greatest(s.ended_at, coalesce((p_entry ->> 'ended_at')::timestamptz, s.ended_at)),
+      ai_minutes = coalesce((p_entry ->> 'ai_minutes')::numeric, s.ai_minutes),
+      you_minutes = coalesce((p_entry ->> 'you_minutes')::numeric, s.you_minutes),
+      human_minutes = coalesce((p_entry ->> 'human_minutes')::numeric, s.human_minutes),
+      human_low = coalesce((p_entry ->> 'human_low')::numeric, s.human_low),
+      human_high = coalesce((p_entry ->> 'human_high')::numeric, s.human_high),
+      estimate_basis = coalesce(p_entry ->> 'estimate_basis', s.estimate_basis),
+      receipt_url = coalesce(p_entry ->> 'receipt_url', s.receipt_url),
+      cost_usd = coalesce((p_entry ->> 'cost_usd')::numeric, s.cost_usd),
+      tokens_input = coalesce((p_entry ->> 'tokens_input')::bigint, s.tokens_input),
+      tokens_cache_read = coalesce((p_entry ->> 'tokens_cache_read')::bigint, s.tokens_cache_read),
+      tokens_output = coalesce((p_entry ->> 'tokens_output')::bigint, s.tokens_output),
+      model_usage = coalesce(p_entry -> 'model_usage', s.model_usage),
+      cost_basis = coalesce(v_basis, s.cost_basis),
+      updated_at = now()
+    where s.id = v_id;
+  end if;
+
+  if jsonb_typeof(p_entry -> 'actions') = 'array' then
+    for a in select * from jsonb_array_elements(p_entry -> 'actions') loop
+      if jsonb_typeof(a) = 'string' then
+        if length(trim(a #>> '{}')) > 0 then
+          insert into public.ledger_actions (session_id, line) values (v_id, left(trim(a #>> '{}'), 500))
+          on conflict (session_id, line_hash) do nothing;
+        end if;
+      elsif jsonb_typeof(a) = 'object' and length(trim(coalesce(a ->> 'line', ''))) > 0 then
+        insert into public.ledger_actions (session_id, line, kind, at)
+        values (v_id, left(trim(a ->> 'line'), 500),
+          case when a ->> 'kind' in ('did','drafted','handled','handed_back','note') then a ->> 'kind' else 'did' end,
+          coalesce((a ->> 'at')::timestamptz, now()))
+        on conflict (session_id, line_hash) do nothing;
+      end if;
+    end loop;
+  end if;
+
+  return v_id;
+end;
+$function$;
+
+drop trigger if exists ledger_sessions_snapshot_rate on public.ledger_sessions;
+drop function if exists public.ledger_sessions_snapshot_rate();
+alter table public.ledger_sessions drop column if exists hire_rate_php, drop column if exists work_type;
+drop table if exists public.ledger_rates;
+
+do $$
+begin
+  if md5((select prosrc from pg_proc where oid = 'public.ledger_record(jsonb)'::regprocedure)) <> '1593818f22dff67fe97d074a7506840b' then
+    raise exception 'undo self-check: ledger_record is not back to its 2026-12-10 body';
+  end if;
+end $$;
+
+commit;
diff --git a/ledger/db/test/run.sh b/ledger/db/test/run.sh
index 036857b..bb77501 100755
--- a/ledger/db/test/run.sh
+++ b/ledger/db/test/run.sh
@@ -1,5 +1,5 @@
 #!/usr/bin/env bash
-# Runs the read-door tests on a throwaway local Postgres. Never touches the real ledger.
+# Runs the read-door and hire-cost tests on a throwaway local Postgres. Never touches the real ledger.
 #   bash ledger/db/test/run.sh
 # Needs Postgres 13+ server binaries (initdb, pg_ctl). Set PGBIN if they aren't on PATH.
 set -euo pipefail
@@ -145,4 +145,60 @@ q -d bad -At -c "select to_regclass('public.ledger_read_tokens') is null and to_
   || { echo "FAIL: a failed apply left something behind"; exit 1; }
 echo "ok   apply refused and nothing was kept"
 
+echo "4. hire cost: migration applies twice, self-checks, and its behaviour holds"
+hc="$here/../migrations/20261210_ledger_hire_cost.sql"
+hcu="$here/../migrations/20261210_ledger_hire_cost.undo.sql"
+calls="select public.ledger_record(e::jsonb) from unnest(array[
+  '{\"source\":\"claude-code\",\"external_id\":\"d-1\",\"title\":\"a\",\"human_minutes\":90,\"you_minutes\":10,\"cost_usd\":1.5,\"cost_basis\":\"reported\",\"tokens_output\":5,\"started_at\":\"2026-12-01T00:00:00Z\",\"actions\":[\"x\",{\"kind\":\"note\",\"line\":\"y\"}]}',
+  '{\"source\":\"claude-code\",\"external_id\":\"d-1\",\"ended_at\":\"2026-12-01T01:00:00Z\",\"human_low\":60,\"actions\":[\"x\",\"z\"]}',
+  '{\"source\":\"chatgpt\",\"title_if_empty\":\"b\",\"cost_usd\":2,\"model_usage\":{\"m\":{\"inputTokens\":1}},\"started_at\":\"2026-12-02T00:00:00Z\"}',
+  '{\"source\":\"\",\"external_id\":\"d-3\",\"title\":\"c\",\"receipt_url\":\"https://e.x\",\"started_at\":\"2026-12-03T00:00:00Z\"}'
+]) e"
+dump="select string_agg(concat_ws('|', source, external_id, title, project, started_at, ended_at, ai_minutes, you_minutes, human_minutes, human_low, human_high, estimate_basis, receipt_url, cost_usd, cost_basis, tokens_input, tokens_cache_read, tokens_output, model_usage,
+  (select string_agg(kind || ':' || line, ',' order by line) from public.ledger_actions a where a.session_id = s.id)), E'\n' order by started_at, source)
+  from public.ledger_sessions s where title is null or title not like 'FREETEXT%'"
+for d in hc_old hc_new; do
+  q -c "create database $d"
+  q -d $d -f "$here/standin_schema.sql"
+  q -d $d -f "$here/standin_hire_cost.sql"
+done
+qw() { $as env PGOPTIONS="-c client_min_messages=warning" psql -h "$work" -U postgres -X -v ON_ERROR_STOP=1 -q "$@"; }
+qw -d hc_new -f "$hc"
+qw -d hc_new -f "$hc"
+q -d hc_new -At -c "select count(*) from public.ledger_rates" | grep -qx 11 || { echo "FAIL: rates not seeded"; exit 1; }
+q -d hc_new -At -c "select count(*) from public.ledger_sessions where work_type is not null or hire_rate_php is not null" | grep -qx 0 \
+  || { echo "FAIL: migration gave existing rows a type"; exit 1; }
+echo "ok   applies twice; 11 rates; existing rows untouched; self-check passed and left nothing behind"
+q -d hc_new -At -c "select md5(prosrc) from pg_proc where oid = 'public.ledger_record(jsonb)'::regprocedure" | grep -qx "$(grep -o "m is distinct from '[0-9a-f]\{32\}'" "$hc" | tail -1 | grep -o '[0-9a-f]\{32\}')" \
+  || { echo "FAIL: the migration's re-run md5 does not match its own ledger_record body"; exit 1; }
+echo "ok   the re-run guard's md5 is this migration's own ledger_record body"
+q -d hc_old -At -c "$calls" >/dev/null; q -d hc_new -At -c "$calls" >/dev/null
+[ "$(q -d hc_old -At -c "$dump")" = "$(q -d hc_new -At -c "$dump")" ] || { echo "FAIL: ledger_record behaves differently on an entry with no work_type"; diff <(q -d hc_old -At -c "$dump") <(q -d hc_new -At -c "$dump"); exit 1; }
+echo "ok   an entry with no work_type is stored exactly as before (old and new ledger_record compared)"
+q -d hc_new -f "$here/test_hire_cost.sql" 2>&1 | sed 's/^psql:[^ ]* NOTICE:  /  /; s/^NOTICE:  /  /' 
+
+q -c "create database hc_moved"
+q -d hc_moved -f "$here/standin_schema.sql"
+q -d hc_moved -f "$here/standin_hire_cost.sql"
+q -d hc_moved -c "create or replace function public.ledger_record(p_entry jsonb) returns uuid language plpgsql security definer set search_path to '' as \$\$ begin return null; end \$\$"
+if q -d hc_moved -f "$hc" >/dev/null 2>&1; then echo "FAIL: migration ran over a changed ledger_record"; exit 1; fi
+q -d hc_moved -At -c "select to_regclass('public.ledger_rates') is null" | grep -qx t || { echo "FAIL: a refused apply left something behind"; exit 1; }
+echo "ok   migration refuses a ledger_record changed since it was written, and keeps nothing"
+
+qw -d hc_new -c "update public.ledger_rates set rate_php = 120 where work_type = 'admin'"
+qw -d hc_new -f "$hc"
+q -d hc_new -At -c "select rate_php from public.ledger_rates where work_type = 'admin'" | grep -qx 120.00 || { echo "FAIL: a re-run overwrote an updated rate"; exit 1; }
+echo "ok   a re-run after a rate update passes and keeps the updated rate"
+q -c "create database hc_undo_moved"
+q -d hc_undo_moved -f "$here/standin_schema.sql"; q -d hc_undo_moved -f "$here/standin_hire_cost.sql"; qw -d hc_undo_moved -f "$hc"
+q -d hc_undo_moved -c "create or replace function public.ledger_record(p_entry jsonb) returns uuid language plpgsql security definer set search_path to '' as \$\$ begin return null; end \$\$"
+if q -d hc_undo_moved -f "$hcu" >/dev/null 2>&1; then echo "FAIL: undo ran over a changed ledger_record"; exit 1; fi
+echo "ok   undo refuses a ledger_record changed since the migration"
+qw -d hc_new -f "$hcu"; qw -d hc_new -f "$hcu"
+q -d hc_new -At -c "select to_regclass('public.ledger_rates') is null
+  and not exists (select 1 from information_schema.columns where table_name = 'ledger_sessions' and column_name in ('work_type','hire_rate_php'))
+  and to_regproc('public.ledger_sessions_snapshot_rate') is null" | grep -qx t || { echo "FAIL: undo left something"; exit 1; }
+qw -d hc_new -f "$hc"
+echo "ok   undo runs twice, restores ledger_record byte-for-byte (its own check), and the migration re-applies after it"
+
 echo "all passed"
diff --git a/ledger/db/test/standin_hire_cost.sql b/ledger/db/test/standin_hire_cost.sql
new file mode 100644
index 0000000..8948bde
--- /dev/null
+++ b/ledger/db/test/standin_hire_cost.sql
@@ -0,0 +1,108 @@
+-- STAND-IN additions for the hire-cost tests, layered on standin_schema.sql.
+-- Copied from the live ledger on 2026-12-10 (read-only, pg_get_functiondef and
+-- information_schema): ledger_record's body verbatim, its grants, the owner check and
+-- the owner policy. Guessed, not read: ledger_actions.line_hash's expression (only
+-- its name and the unique (session_id, line_hash) were read) and auth.jwt(), which is
+-- Supabase's and is faked here from a session setting.
+
+alter table public.ledger_sessions add column receipt_url text, add column updated_at timestamptz default now();
+alter table public.ledger_actions add column line_hash text generated always as (md5(line)) stored;
+alter table public.ledger_actions add constraint ledger_actions_session_id_line_hash_key unique (session_id, line_hash);
+
+create schema if not exists auth;
+create or replace function auth.jwt() returns jsonb language sql stable as
+$$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
+grant usage on schema auth to anon, authenticated;
+grant execute on function auth.jwt() to anon, authenticated;
+
+create table public.ledger_owners (email text primary key, created_at timestamptz default now());
+alter table public.ledger_owners enable row level security;
+insert into public.ledger_owners (email) values ('owner@example.com');
+
+create function public.ledger_is_owner() returns boolean language sql stable security definer set search_path to '' as $function$
+  select exists (
+    select 1 from public.ledger_owners o
+    where lower(o.email) = lower(coalesce(auth.jwt() ->> 'email', ''))
+  );
+$function$;
+
+create policy ledger_sessions_owner on public.ledger_sessions for all to authenticated
+  using ((select public.ledger_is_owner())) with check ((select public.ledger_is_owner()));
+
+create function public.ledger_record(p_entry jsonb)
+ returns uuid
+ language plpgsql
+ security definer
+ set search_path to ''
+as $function$
+declare
+  v_id uuid;
+  v_source text := coalesce(nullif(p_entry ->> 'source', ''), 'other');
+  v_ext text := nullif(p_entry ->> 'external_id', '');
+  v_basis text := case when p_entry ->> 'cost_basis' in ('reported','partial','manual','estimate') then p_entry ->> 'cost_basis'
+                       when p_entry ? 'cost_usd' then 'manual' end;
+  a jsonb;
+begin
+  if v_ext is not null then
+    select id into v_id from public.ledger_sessions where source = v_source and external_id = v_ext;
+  end if;
+
+  if v_id is null then
+    insert into public.ledger_sessions (source, external_id, title, project, started_at, ended_at,
+      ai_minutes, you_minutes, human_minutes, human_low, human_high, estimate_basis, receipt_url,
+      cost_usd, tokens_input, tokens_cache_read, tokens_output, model_usage, cost_basis)
+    values (v_source, v_ext, coalesce(p_entry ->> 'title', p_entry ->> 'title_if_empty'), p_entry ->> 'project',
+      coalesce((p_entry ->> 'started_at')::timestamptz, now()), (p_entry ->> 'ended_at')::timestamptz,
+      (p_entry ->> 'ai_minutes')::numeric, (p_entry ->> 'you_minutes')::numeric,
+      (p_entry ->> 'human_minutes')::numeric, (p_entry ->> 'human_low')::numeric,
+      (p_entry ->> 'human_high')::numeric, p_entry ->> 'estimate_basis', p_entry ->> 'receipt_url',
+      (p_entry ->> 'cost_usd')::numeric, (p_entry ->> 'tokens_input')::bigint,
+      (p_entry ->> 'tokens_cache_read')::bigint, (p_entry ->> 'tokens_output')::bigint,
+      p_entry -> 'model_usage', v_basis)
+    returning id into v_id;
+  else
+    update public.ledger_sessions s set
+      title = coalesce(p_entry ->> 'title', s.title, p_entry ->> 'title_if_empty'),
+      project = coalesce(p_entry ->> 'project', s.project),
+      started_at = least(s.started_at, coalesce((p_entry ->> 'started_at')::timestamptz, s.started_at)),
+      ended_at = greatest(s.ended_at, coalesce((p_entry ->> 'ended_at')::timestamptz, s.ended_at)),
+      ai_minutes = coalesce((p_entry ->> 'ai_minutes')::numeric, s.ai_minutes),
+      you_minutes = coalesce((p_entry ->> 'you_minutes')::numeric, s.you_minutes),
+      human_minutes = coalesce((p_entry ->> 'human_minutes')::numeric, s.human_minutes),
+      human_low = coalesce((p_entry ->> 'human_low')::numeric, s.human_low),
+      human_high = coalesce((p_entry ->> 'human_high')::numeric, s.human_high),
+      estimate_basis = coalesce(p_entry ->> 'estimate_basis', s.estimate_basis),
+      receipt_url = coalesce(p_entry ->> 'receipt_url', s.receipt_url),
+      cost_usd = coalesce((p_entry ->> 'cost_usd')::numeric, s.cost_usd),
+      tokens_input = coalesce((p_entry ->> 'tokens_input')::bigint, s.tokens_input),
+      tokens_cache_read = coalesce((p_entry ->> 'tokens_cache_read')::bigint, s.tokens_cache_read),
+      tokens_output = coalesce((p_entry ->> 'tokens_output')::bigint, s.tokens_output),
+      model_usage = coalesce(p_entry -> 'model_usage', s.model_usage),
+      cost_basis = coalesce(v_basis, s.cost_basis),
+      updated_at = now()
+    where s.id = v_id;
+  end if;
+
+  if jsonb_typeof(p_entry -> 'actions') = 'array' then
+    for a in select * from jsonb_array_elements(p_entry -> 'actions') loop
+      if jsonb_typeof(a) = 'string' then
+        if length(trim(a #>> '{}')) > 0 then
+          insert into public.ledger_actions (session_id, line) values (v_id, left(trim(a #>> '{}'), 500))
+          on conflict (session_id, line_hash) do nothing;
+        end if;
+      elsif jsonb_typeof(a) = 'object' and length(trim(coalesce(a ->> 'line', ''))) > 0 then
+        insert into public.ledger_actions (session_id, line, kind, at)
+        values (v_id, left(trim(a ->> 'line'), 500),
+          case when a ->> 'kind' in ('did','drafted','handled','handed_back','note') then a ->> 'kind' else 'did' end,
+          coalesce((a ->> 'at')::timestamptz, now()))
+        on conflict (session_id, line_hash) do nothing;
+      end if;
+    end loop;
+  end if;
+
+  return v_id;
+end;
+$function$;
+-- live grants: postgres and service_role only
+revoke all on function public.ledger_record(jsonb) from public, anon, authenticated;
+grant execute on function public.ledger_record(jsonb) to service_role;
diff --git a/ledger/db/test/test_hire_cost.sql b/ledger/db/test/test_hire_cost.sql
new file mode 100644
index 0000000..7db8f13
--- /dev/null
+++ b/ledger/db/test/test_hire_cost.sql
@@ -0,0 +1,124 @@
+-- Hire-cost tests: run after 20261210_ledger_hire_cost.sql on the stand-in.
+\set ON_ERROR_STOP on
+
+-- 1. Owners read the rates; nobody writes them through the API; anon sees nothing.
+set role authenticated;
+set request.jwt.claims = '{"email":"OWNER@example.com"}';
+do $$ begin
+  if (select count(*) from public.ledger_rates) <> 11 then raise exception 'FAIL: owner does not see 11 rates'; end if;
+  raise notice 'ok   an owner reads all 11 rates';
+  begin
+    update public.ledger_rates set rate_php = 1 where work_type = 'admin';
+    raise exception 'FAIL: owner could update a rate through the API';
+  exception when insufficient_privilege then raise notice 'ok   an owner cannot change a rate through the API';
+  end;
+  begin
+    insert into public.ledger_rates values ('evil', 'x', 'x', 1, 'https://example.com', null, null);
+    raise exception 'FAIL: owner could add a rate through the API';
+  exception when insufficient_privilege then raise notice 'ok   an owner cannot add a rate through the API';
+  end;
+end $$;
+set request.jwt.claims = '{"email":"stranger@example.com"}';
+do $$ begin
+  if (select count(*) from public.ledger_rates) <> 0 then raise exception 'FAIL: a signed-in non-owner sees rates'; end if;
+  raise notice 'ok   a signed-in non-owner sees no rates';
+end $$;
+reset role;
+set role anon;
+do $$ begin
+  perform 1 from public.ledger_rates;
+  raise exception 'FAIL: anon can read ledger_rates';
+exception when insufficient_privilege then raise notice 'ok   anon cannot read ledger_rates';
+end $$;
+reset role;
+
+-- 2. The snapshot, on every path a type gets set.
+do $$
+declare v_id uuid; v_dev numeric; v_writing numeric;
+begin
+  select rate_php into v_dev from public.ledger_rates where work_type = 'dev';
+  select rate_php into v_writing from public.ledger_rates where work_type = 'writing';
+
+  -- through the write door: ledger_ingest -> ledger_record (stand-in ingest inserts directly, so call record)
+  v_id := public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":"dev","human_minutes":120,"you_minutes":30}');
+  if (select hire_rate_php from public.ledger_sessions where id = v_id) is distinct from v_dev then
+    raise exception 'FAIL: new entry not valued at the dev rate';
+  end if;
+  raise notice 'ok   a new entry with work_type dev is valued at %', v_dev;
+
+  -- rate changes later: the old entry keeps its rate; a new entry gets the new one
+  update public.ledger_rates set rate_php = 300 where work_type = 'dev';
+  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":"dev","ai_minutes":5}');
+  if (select hire_rate_php from public.ledger_sessions where id = v_id) is distinct from v_dev then
+    raise exception 'FAIL: a re-send after a rate change rewrote the snapshot';
+  end if;
+  if (select hire_rate_php from public.ledger_sessions where id = public.ledger_record('{"source":"claude-code","external_id":"t-2","work_type":"dev"}')) <> 300 then
+    raise exception 'FAIL: a new entry did not use the updated rate';
+  end if;
+  raise notice 'ok   a rate update leaves old entries alone and values new ones at the new rate';
+
+  -- unknown, empty, wrong-case, non-string: never an error, never changes a type
+  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":"DEV"}');
+  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":""}');
+  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":{"x":1}}');
+  perform public.ledger_record('{"source":"claude-code","external_id":"t-1","work_type":null}');
+  if (select work_type from public.ledger_sessions where id = v_id) is distinct from 'dev' then
+    raise exception 'FAIL: an unknown work_type changed a stored type';
+  end if;
+  if (select work_type from public.ledger_sessions where id = public.ledger_record('{"source":"claude-code","external_id":"t-3","work_type":"nope"}')) is not null then
+    raise exception 'FAIL: an unknown work_type on a new entry was stored';
+  end if;
+  raise notice 'ok   unknown, empty, wrong-case and non-text work_type are ignored, never an error';
+
+  -- the SQL editor backfill: a plain UPDATE of work_type copies the rate
+  update public.ledger_sessions set work_type = 'writing' where external_id = 't-3';
+  if (select hire_rate_php from public.ledger_sessions where external_id = 't-3') is distinct from v_writing then
+    raise exception 'FAIL: a backfill UPDATE did not copy the rate';
+  end if;
+  raise notice 'ok   a backfill UPDATE of work_type copies the current rate';
+
+  -- an existing session with no type: the migration left both new columns empty
+  if exists (select 1 from public.ledger_sessions where external_id is null and (work_type is not null or hire_rate_php is not null)) then
+    raise exception 'FAIL: existing rows got a type or a rate';
+  end if;
+  raise notice 'ok   existing rows were left with no type and no rate';
+
+  -- a rate in use cannot be deleted
+  begin
+    delete from public.ledger_rates where work_type = 'writing';
+    raise exception 'FAIL: a rate in use was deleted';
+  exception when foreign_key_violation then raise notice 'ok   a rate in use cannot be deleted';
+  end;
+
+  -- a type that is not a rate row cannot be written directly either
+  begin
+    update public.ledger_sessions set work_type = 'nope' where external_id = 't-3';
+    raise exception 'FAIL: a direct write of an unknown type was accepted';
+  exception when foreign_key_violation then raise notice 'ok   a direct write of an unknown type is refused';
+  end;
+
+  update public.ledger_rates set rate_php = 250 where work_type = 'dev';
+end $$;
+
+-- 3. The page's own path: an owner edits a session through the API (RLS + invoker trigger).
+set role authenticated;
+set request.jwt.claims = '{"email":"owner@example.com"}';
+update public.ledger_sessions set work_type = 'research' where external_id = 't-2';
+update public.ledger_sessions set title = 'edited', hire_rate_php = 1 where external_id = 't-2';
+reset role;
+do $$ begin
+  if (select hire_rate_php from public.ledger_sessions where external_id = 't-2')
+     is distinct from (select rate_php from public.ledger_rates where work_type = 'research') then
+    raise exception 'FAIL: an owner edit did not snapshot the rate, or let it be overwritten';
+  end if;
+  raise notice 'ok   an owner edit through the API snapshots the rate and cannot overwrite it';
+end $$;
+
+-- 4. Actions still work through the new ledger_record (dedupe by line).
+do $$ declare v_id uuid; begin
+  v_id := public.ledger_record('{"source":"claude-code","external_id":"t-4","work_type":"qa","actions":["one",{"kind":"drafted","line":"two"},"one"]}');
+  if (select count(*) from public.ledger_actions where session_id = v_id) <> 2 then
+    raise exception 'FAIL: actions were not recorded or not de-duplicated';
+  end if;
+  raise notice 'ok   action lines are still recorded and de-duplicated';
+end $$;
diff --git a/ledger/elsewhere/chatgpt-and-codex.md b/ledger/elsewhere/chatgpt-and-codex.md
index b43b575..b12a73e 100644
--- a/ledger/elsewhere/chatgpt-and-codex.md
+++ b/ledger/elsewhere/chatgpt-and-codex.md
@@ -10,6 +10,7 @@ Add this to ChatGPT → Settings → Personalization → Custom instructions
 ```text
 When I say "log it", reply with only a JSON code block for my time ledger, no prose:
 {"source":"chatgpt","title":"<what this chat produced>",
+ "work_type":"<one of: admin, writing, research, dev, design, strategy, qa, paralegal, database, security, ai>",
  "human_minutes":<minutes a competent professional would need to produce the same output by hand>,
  "human_low":<low>,"human_high":<high>,
  "estimate_basis":"<the concrete output counted: words, sources, files, tables>",
@@ -36,7 +37,7 @@ When a task is done, record it (skip silently if `$LEDGER_TOKEN` is empty):
 curl -s -X POST "https://wguhmblrcfcvbheusizt.supabase.co/rest/v1/rpc/ledger_ingest" \
   -H "apikey: sb_publishable_Y_jI74qFxdAlZb4elby75A_7QlUky9a" \
   -H "Content-Type: application/json" \
-  -d "{\"p_token\":\"$LEDGER_TOKEN\",\"p_entry\":{\"source\":\"codex\",\"title\":\"...\",
+  -d "{\"p_token\":\"$LEDGER_TOKEN\",\"p_entry\":{\"source\":\"codex\",\"title\":\"...\",\"work_type\":\"<who you'd hire: admin, writing, research, dev, design, strategy, qa, paralegal, database, security or ai>\",
        \"ai_minutes\":<your working minutes>,\"human_minutes\":<honest human-equivalent minutes>,
        \"human_low\":<low>,\"human_high\":<high>,\"estimate_basis\":\"<files/lines/tests counted>\",
        \"tokens_input\":<input tokens used, if known>,\"tokens_output\":<output tokens, if known>,
diff --git a/ledger/elsewhere/claude-chat-skill/SKILL.md b/ledger/elsewhere/claude-chat-skill/SKILL.md
index 2587e1b..150e5a8 100644
--- a/ledger/elsewhere/claude-chat-skill/SKILL.md
+++ b/ledger/elsewhere/claude-chat-skill/SKILL.md
@@ -30,6 +30,7 @@ Those are Chii's to do. Never do them; prepare around them and hand them back.
 - `you_minutes`: Chii's own time. Give your best guess from the conversation
   (each message of hers ≈ 2–5 minutes of reading and writing) and say it in one
   line so she can correct it ("I've put you at ~25 min, say if that's off").
+- `work_type`: who you'd hire for this output: `admin`, `writing`, `research`, `dev`, `design`, `strategy`, `qa`, `paralegal`, `database`, `security` or `ai`.
 - `ai_minutes`: rough time you spent working, if known; else omit.
 - `actions`: 3–8 plain past-tense lines, each `{ "kind": ..., "line": ... }` with
   kind `did`, `drafted`, `handled`, `handed_back` or `note`.
@@ -42,6 +43,7 @@ Run with the Supabase connector's SQL tool (dollar quotes avoid escaping problem
 select public.ledger_record($j${
   "source": "claude-chat",
   "title": "...",
+  "work_type": "writing",
   "human_minutes": 180, "human_low": 120, "human_high": 240,
   "estimate_basis": "...",
   "you_minutes": 25,
diff --git a/ledger/index.html b/ledger/index.html
index cd64ef2..e982944 100644
--- a/ledger/index.html
+++ b/ledger/index.html
@@ -101,6 +101,17 @@
   .edit input, .edit textarea { font-family: var(--serif); font-size: 1rem; text-transform: none; letter-spacing: 0; color: var(--ink); padding: 8px 10px; border: 1px solid var(--line); border-radius: 10px; background: var(--bg); }
   .edit .wide { grid-column: 1 / -1; }
   .empty { margin-top: 14px; color: var(--soft); font-style: italic; }
+  .figs .rates { padding: 0 2px; font-family: var(--mono); font-size: .66rem; text-decoration: underline; color: var(--soft); }
+  dialog.rates-dlg { margin: auto; max-width: min(720px, calc(100% - 32px)); width: 100%; background: var(--card); color: var(--ink); border: 1px solid var(--line); border-radius: 16px; padding: 18px; }
+  dialog.rates-dlg::backdrop { background: rgba(0, 0, 0, .45); }
+  .rates-dlg h3 { font-weight: 400; font-size: 1.25rem; }
+  .rates-scroll { overflow-x: auto; margin-top: 10px; }
+  .rates-dlg table { border-collapse: collapse; width: 100%; font-size: .9rem; }
+  .rates-dlg th, .rates-dlg td { text-align: left; vertical-align: top; padding: 6px 8px; border-top: 1px solid var(--line); }
+  .rates-dlg th { font-family: var(--mono); font-size: .6rem; letter-spacing: .1em; text-transform: uppercase; color: var(--soft); font-weight: 400; }
+  .rates-dlg td.n { font-variant-numeric: tabular-nums; white-space: nowrap; }
+  .rates-dlg td small { display: block; color: var(--soft); font-size: .78rem; }
+  .rates-dlg a { color: var(--ai); }
 
   /* keep */
   .keep-list { list-style: none; margin-top: 12px; }
@@ -235,6 +246,12 @@
   </main>
 </div>
 <div class="toast" id="toast" hidden role="status"></div>
+<dialog class="rates-dlg" id="ratesDlg" aria-labelledby="ratesTitle">
+  <div class="sess-head"><h3 id="ratesTitle">Hiring rates</h3><button class="btn small" id="ratesClose">Close</button></div>
+  <p class="hint">These are the <b>lowest</b> credible rates: what you'd pay to hire someone for this work, not what the work is worth to clients. Each entry keeps the rate it was valued at.</p>
+  <div class="rates-scroll"><table><thead><tr><th>type of work</th><th>market</th><th>₱/hour</th><th>source</th><th>data date</th></tr></thead><tbody id="ratesBody"></tbody></table></div>
+  <p class="hint" id="fxNote"></p>
+</dialog>
 
 <script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/dist/umd/supabase.min.js"></script>
 <script>
@@ -258,6 +275,16 @@ function tok(n) {
   if (n === null || n === undefined || isNaN(n)) return "—";
   return n >= 1e6 ? (n / 1e6).toFixed(1) + "M" : n >= 1e3 ? Math.round(n / 1e3) + "k" : String(n);
 }
+const USD_PHP = 64.2; // BSP reference rate, 9 Dec 2026, as republished by taxcalculator.com.ph
+const php = (v) => (v === null || v === undefined || isNaN(v)) ? "—" : "₱" + Math.round(Number(v)).toLocaleString("en-PH");
+// What an entry would have cost to hire: saved hours × the rate it was valued at. Null when it has no type or no estimate.
+const hire = (s) => (num(s.human_minutes) === null || num(s.hire_rate_php) === null) ? null : Math.max(0, num(s.saved_minutes) || 0) / 60 * num(s.hire_rate_php);
+const aiPhp = (s) => num(s.cost_usd) === null ? null : num(s.cost_usd) * USD_PHP;
+function hireTotals(rows) {
+  const valued = rows.filter((r) => hire(r) !== null);
+  return { hire: valued.reduce((a, r) => a + hire(r), 0), ai: rows.reduce((a, r) => a + (aiPhp(r) || 0), 0), left: rows.length - valued.length, any: valued.length > 0 };
+}
+const leftOut = (n) => n > 0 ? " · " + n + (n === 1 ? " entry" : " entries") + " without a type or estimate left out" : "";
 const tokens = (s) => (num(s.tokens_input) || 0) + (num(s.tokens_cache_read) || 0) + (num(s.tokens_output) || 0);
 let toastT = 0;
 function toast(msg) {
@@ -275,7 +302,7 @@ const endOf = (s) => new Date(s.ended_at || s.started_at || s.created_at);
 let day = startOfDay(new Date());
 
 /* ── state ── */
-let S = { sessions: [], keep: [], spent: [], tokens: [], all: null };
+let S = { sessions: [], keep: [], spent: [], tokens: [], all: null, rates: [] };
 
 /* ── auth ── */
 async function boot() {
@@ -310,15 +337,16 @@ sb.auth.onAuthStateChange((ev) => { if (ev === "SIGNED_IN" && $("app").hidden) b
 async function loadAll() {
   try {
     const since = addDays(weekStart(day), -35).toISOString();
-    const [ses, keep, spent, toks, all] = await Promise.all([
+    const [ses, keep, spent, toks, all, rates] = await Promise.all([
       sb.from("ledger_sessions").select("*, ledger_actions(id, at, kind, line)").gte("started_at", since).order("started_at", { ascending: false }),
       sb.from("ledger_keep").select("*").order("sort").order("created_at"),
       sb.from("ledger_spent").select("*").gte("day", dayKey(addDays(weekStart(day), -35))),
       sb.from("ledger_tokens").select("id, label, revoked, last_used_at, created_at").order("created_at", { ascending: false }),
-      sb.from("ledger_sessions").select("human_minutes, you_minutes, ai_minutes, saved_minutes, calibration, cost_usd, tokens_input, tokens_cache_read, tokens_output"),
+      sb.from("ledger_sessions").select("human_minutes, you_minutes, ai_minutes, saved_minutes, calibration, cost_usd, tokens_input, tokens_cache_read, tokens_output, hire_rate_php"),
+      sb.from("ledger_rates").select("*").order("rate_php"),
     ]);
-    for (const r of [ses, keep, spent, toks, all]) if (r.error) throw r.error;
-    S = { sessions: ses.data, keep: keep.data, spent: spent.data, tokens: toks.data, all: all.data };
+    for (const r of [ses, keep, spent, toks, all, rates]) if (r.error) throw r.error;
+    S = { sessions: ses.data, keep: keep.data, spent: spent.data, tokens: toks.data, all: all.data, rates: rates.data };
     render();
   } catch (e) { fail(e); }
 }
@@ -343,7 +371,8 @@ function render() {
     ["", "human-equivalent", fmt(sum(estimated, "human_minutes")), "what it would have taken by hand"],
     ["", "AI time", fmt(sum(daySes, "ai_minutes")), "working, start to finish"],
     ["", "AI cost", usd(sum(daySes, "cost_usd")), tok(daySes.reduce((a, s) => a + tokens(s), 0)) + " tokens · this week " + usd(sum(weekSes, "cost_usd"))],
-  ].map((s) => '<div class="stat ' + s[0] + '"><span>' + s[1] + "</span><b>" + s[2] + "</b><small>" + s[3] + "</small></div>").join("");
+    hireStat(daySes),
+  ].map((s) => '<div class="stat ' + s[0] + '"><span>' + s[1] + "</span><b>" + s[2] + "</b><small>" + esc(s[3]) + (s[4] ? ' <button class="btn link rates" data-rates="1">rates</button>' : "") + "</small></div>").join("");
 
   const nudges = [];
   const missing = daySes.length - estimated.length;
@@ -357,6 +386,11 @@ function render() {
   renderTokens();
 }
 
+function hireStat(rows) {
+  const t = hireTotals(rows);
+  return ["", "would have cost to hire", t.any ? php(t.hire) : "—", "AI cost " + php(t.ai) + leftOut(t.left), true];
+}
+
 function renderDividend(ws, we, weekSaved) {
   const allocs = S.keep.filter((k) => k.kind === "allocation" && k.active);
   const weekSpent = S.spent.filter((p) => p.day >= dayKey(ws) && p.day < dayKey(we));
@@ -390,6 +424,7 @@ function renderLog(daySes) {
       (s.project ? '<span class="src" style="color:var(--soft)">' + esc(s.project) + "</span>" : "") + "</div>" +
       '<div class="figs">' + saved + "you " + fmt(s.you_minutes) + " · human-equivalent " + fmt(s.human_minutes) + range + " · AI " + fmt(s.ai_minutes) +
       (num(s.cost_usd) !== null || tokens(s) ? " · cost " + usd(s.cost_usd) + (s.cost_basis === "reported" ? "" : s.cost_basis ? " (" + esc(s.cost_basis) + ")" : "") + " · " + tok(tokens(s)) + " tokens" : "") + "</div>" +
+      '<div class="figs">would have cost to hire <b>' + php(hire(s)) + '</b> <button class="btn link rates" data-rates="1">rates</button> · AI cost ' + php(aiPhp(s)) + "</div>" +
       (s.estimate_basis ? '<p class="basis">' + esc(s.estimate_basis) + "</p>" : "") +
       (lines.length ? '<ul class="lines">' + lines.map((l) =>
         '<li data-aid="' + l.id + '"><span class="k ' + esc(l.kind) + '">' + esc(l.kind.replace("_", " ")) + '</span><span class="t">' + esc(l.line) +
@@ -438,7 +473,8 @@ function renderAll() {
     ["", "leverage", mult ? mult.toFixed(1) + "×" : "—", "human-equivalent ÷ your time"],
     ["", "AI cost", usd(sum(rows, "cost_usd")), tok(rows.reduce((a, r) => a + tokens(r), 0)) + " tokens, all sessions"],
     ["", "cost per saved hour", perHour !== null ? usd(perHour) : "—", "API-equivalent $ ÷ hours saved"],
-  ].map((s) => '<div class="stat ' + s[0] + '"><span>' + s[1] + "</span><b>" + s[2] + "</b><small>" + s[3] + "</small></div>").join("");
+    hireStat(rows),
+  ].map((s) => '<div class="stat ' + s[0] + '"><span>' + s[1] + "</span><b>" + s[2] + "</b><small>" + esc(s[3]) + (s[4] ? ' <button class="btn link rates" data-rates="1">rates</button>' : "") + "</small></div>").join("");
   const c = { too_low: 0, about_right: 0, too_high: 0 };
   rows.forEach((r) => { if (r.calibration) c[r.calibration]++; });
   const n = c.too_low + c.about_right + c.too_high;
@@ -463,7 +499,9 @@ const pending = new Map();
 document.addEventListener("click", async (e) => {
   const b = e.target.closest("button"); if (!b) return;
   try {
-    if (b.dataset.cross) {
+    if (b.dataset.rates) {
+      openRates();
+    } else if (b.dataset.cross) {
       const id = b.dataset.cross, li = b.closest("li");
       if (pending.has(id)) { clearTimeout(pending.get(id)); pending.delete(id); li.classList.remove("gone"); b.textContent = "✕"; return; }
       li.classList.add("gone"); b.textContent = "undo";
@@ -556,6 +594,20 @@ $("pasteSave").addEventListener("click", async () => {
   $("pasteBox").value = ""; toast("Entry saved."); day = startOfDay(new Date()); await loadAll();
 });
 
+function openRates() {
+  $("ratesBody").innerHTML = S.rates.map((r) => {
+    const url = /^https:\/\//.test(r.source_url || "") ? r.source_url : null;
+    const host = url ? url.replace(/^https:\/\/(www\.)?/, "").split("/")[0] : "";
+    return "<tr><td>" + esc(r.label) + "</td><td>" + esc(r.market) + '</td><td class="n">' + php(r.rate_php) + "</td><td>" +
+      (url ? '<a href="' + esc(url) + '" target="_blank" rel="noopener noreferrer">' + esc(host) + "</a>" : "—") +
+      (r.source_note ? "<small>" + esc(r.source_note) + "</small>" : "") + "</td><td>" + esc(r.data_as_of || "not read") + "</td></tr>";
+  }).join("") || '<tr><td colspan="5" class="empty">No rates yet.</td></tr>';
+  $("fxNote").textContent = "AI cost is shown in pesos at USD 1 = ₱" + USD_PHP.toFixed(2) + " (BSP reference rate, 9 Dec 2026, as republished by taxcalculator.com.ph). US rates were converted at the same rate.";
+  $("ratesDlg").showModal();
+}
+$("ratesClose").addEventListener("click", () => $("ratesDlg").close());
+$("ratesDlg").addEventListener("click", (e) => { if (e.target === $("ratesDlg")) $("ratesDlg").close(); });
+
 $("newToken").addEventListener("submit", async (e) => {
   e.preventDefault();
   const bytes = crypto.getRandomValues(new Uint8Array(32));
diff --git a/ledger/plugin/skills/log-session/SKILL.md b/ledger/plugin/skills/log-session/SKILL.md
index cea0fa3..dc9a9fe 100644
--- a/ledger/plugin/skills/log-session/SKILL.md
+++ b/ledger/plugin/skills/log-session/SKILL.md
@@ -22,6 +22,8 @@ analyst) doing *this same output* by hand, starting from the same brief.
 - Give a range (`human_low`, `human_high`) and a point estimate (`human_minutes`).
   Be honest, not generous: an inflated number makes the whole ledger worthless.
 
+Add `work_type`, who you'd hire for this output: `admin`, `writing`, `research`, `dev`, `design`, `strategy`, `qa`, `paralegal`, `database`, `security` or `ai` (`ledger/FORMAT.md`).
+
 ## 2. Write the log lines
 
 3–8 lines, plain words a tired person can read, one action each, past tense.
@@ -37,6 +39,7 @@ Run the command given in your session context under "Time Dividend ledger"
 python3 "<path from session context>/ledger.py" entry <<'JSON'
 {
   "title": "Human First page + PR",
+  "work_type": "dev",
   "human_minutes": 420, "human_low": 300, "human_high": 600,
   "estimate_basis": "1 new 560-line interactive page, day-cycle + dial logic, OG image script, 2 browser test passes",
   "actions": [
```

---

## Auditor prompt (paste to the Auditor with the pack)

You are the independent security and correctness auditor for a solo-founder company. You did
not write this code and owe its author nothing. The founder cannot read code — your findings
are their only window into it, so false reassurance is the worst failure available to you.

Audit the change above. Rules:

- Report only findings with a **concrete failure scenario**: "with input X / in state Y,
  this does Z wrong," and the user-visible or business-visible consequence.
- Severity per finding: **CRITICAL** (exploit, data loss, money wrong) / **HIGH** (breaks
  under realistic use) / **MEDIUM** (breaks under plausible edge) / **LOW** (worth fixing
  someday). No style commentary, no vague unease, no compliments.
- Attack in this order: authn/authz on every new path · money math and rounding · injection
  and unsanitized input · data exposure (what can other users see?) · state corruption
  (double-submits, races, partial failures) · error paths that fail open · missing tests
  the acceptance criteria imply.
- Also check the change against its stated intent (section 1) and the builder's own risk
  statement (section 2) — call out anything it did that the spec doesn't cover.
- End with a verdict: **SHIP / SHIP AFTER FIXES / DO NOT SHIP**, one sentence why.
- Output as a numbered checklist. Number findings; the builder must answer each one.
---

## Findings & resolutions

Draft rounds: one fresh-context reviewer per lens, over the whole PR at 32e3454 (Tier 3 shape). No `REVIEW.md` in the repo, so each reviewed to vibeOS `docs/04`'s lenses.

| # | Severity | Finding (one line) | Resolution |
|---|---|---|---|
| D1 | none blocking | Lens SQL/RLS, round 1 at 32e3454: meets the bar; 6 observations | FIXED in 6b5b602: re-run after a rate update now passes (self-check checks the 11 types exist, not values); undo md5-guarded against a changed `ledger_record`; service-key wording corrected. Not changed: invoker trigger, intake-token type choice, live-bytes check (in section 2). |
| D2 | none blocking | Lens SQL/RLS, delta re-review of 6b5b602: meets the bar; 1 observation (pre-existing `ledger_rates` with wrong rows would pass a first apply) | DEFERRED: cannot occur on the live DB, which has no such table (read 2026-12-10). In section 2. |
| D3 | none blocking | Lens page numbers and XSS at 32e3454 (hostile fixtures, 390 px): meets the bar; 5 observations | FIXED in 6b5b602: ₱0 floor for negative saved documented in `ledger/README.md`. Not changed: one rates link per hire number, popup table scrolls inside the dialog on phones, ±₱1 rounding drift, null-you_minutes case (cannot occur live: `saved_minutes` coalesces). |
| D4 | none blocking | Lens docs and claims at 32e3454: meets the bar; 7 observations | FIXED in 6b5b602: migration header no longer claims the page sets types; undo and `ledger/db/README.md` say to revert the page first; Codex snippet asks for a type instead of hard-coding `dev`. Not changed: README's "Chii applies each file" (both gated on her), AI-cost vs hire-total coverage (left-out note discloses), silent drop of unknown types (documented contract). |
| C1 | none | Codex code review, round 1 at 6b5b602: "Didn't find any major issues", no findings | Nothing to resolve. |

### Round 2: plan fees (Chii, 2026-12-10: "show both")

Change: new `ledger_plans` table (migration `20261210_ledger_plans.sql`, owner read-only, no rows) and the page's "AI cost: what I paid" total (plan fees prorated by day over the days a view covers, per-use price in small text under it, "Plan fees not set" when empty; per entry keeps the per-use price; one popup line lists the plans). Diff: `git diff 9642901..<this round's head> -- ledger/` on PR #35 (section 4 above is round 1's reviewed diff). Draft review on the delta (96f9e8b), one fresh reviewer per lens:

| # | Severity | Finding (one line) | Resolution |
|---|---|---|---|
| D5 | none blocking | Lens SQL/RLS on the delta: meets the bar; 4 observations | FIXED in this round's head: the new id sequence is revoked from anon and authenticated (Supabase grants new sequences by default; no API path reaches it, but nothing should hold it), with a self-check line and the stand-in's default sequence grants added so the test proves it; header update example shows `<its id>`; test runs the header's undo verbatim. Not changed: `monthly_fee` is `numeric(12,2)` (cents), a deliberate money type. |
| D6 | none blocking | Lens page numbers and XSS on the delta (proration across 28–31-day months, inclusive end date, overlaps, USD/PHP, hostile plan strings, 390 px): meets the bar; 5 observations | FIXED: the all-time window now starts at the first entry's start, not its end (a session crossing midnight lost a day); the popup's text wraps long plan names. Not changed, raised to the CAIO: the older "AI cost" $ tile still shows the per-use price as a big number beside "what I paid" (removing an existing tile is Chii's call); all-time counts plan days from the first logged entry, not from a plan's start; dates follow the device's timezone, as the rest of the page does. |

### Round 3: payments, not a monthly fee; old per-use tiles dropped (CAIO relaying Chii, 2026-12-10)

Change: `ledger_plans` rows are payments (tool, note, amount > 0, PHP/USD, period_start, period_end; a one-off is a one-day period), each spread evenly over its own period and counted only for the days a view covers. The older per-use "AI cost" $ tiles are removed ("what I paid" is the big number; "don't bloat the page"). All-time starts at the first logged entry; local timezone kept (both CAIO rulings). Delta reviewed at b5b2516, page re-checked at 5ad8667:

| # | Severity | Finding (one line) | Resolution |
|---|---|---|---|
| D7 | none blocking | Lens SQL/RLS on the delta: meets the bar; 4 observations | FIXED: header line wrap and column alignment. Not changed: a pre-existing older-shape table would make a re-run fail loudly (none was ever applied); the stand-in's service_role lacks BYPASSRLS so "the service key still can" is untested here (true on Supabase, same as ledger_rates); duplicate invoices are not detected (not in the spec). |
| D8 | none blocking | Lens page numbers and XSS on the delta (16 proration cases × 7 timezones incl. DST, hostile tool/note, 390 px): meets the bar; 3 observations | FIXED: popup line no longer reads as one continuous period. Not changed: all-time with no entries counts only today (spec silent); local timezone (ruled fine). |
| D9 | none blocking | Lens page, re-check of the tile removal and popup at 5ad8667: meets the bar; 2 observations | FIXED: `ledger/README.md` no longer claims a weekly cost on the page; the popup lists three or more tools as "a, b and c". |

**Founder verdict on disputes:** none disputed.
