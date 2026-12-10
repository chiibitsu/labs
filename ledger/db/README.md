# Ledger database changes

The ledger's tables were first set up straight in Supabase, so their SQL is not in
this repo. From here on, each change to the ledger's database is a file in
`migrations/`, with tests in `test/`. Nothing here runs by itself: Chii applies each
file by hand.

## The read-only door (`20261126_ledger_read_numbers.sql`)

A script can read the ledger's **numbers** without a key that can change anything.

| | |
|---|---|
| Endpoint | `POST https://wguhmblrcfcvbheusizt.supabase.co/rest/v1/rpc/ledger_read_numbers` |
| Headers | `apikey` and `Authorization: Bearer`, both the publishable key in `plugin/scripts/ledger.py`; `Content-Type: application/json` |
| Body | `{"p_token": "<read token>", "p_limit": 1000, "p_offset": 0}` (`p_limit` 1–1000, default 500; `p_offset` default 0) |
| Secret name | `LEDGER_READ_TOKEN` |
| Returns | a JSON array, oldest session first: `started_at`, `ended_at`, `source`, `project`, `ai_minutes`, `you_minutes`, `human_minutes`, `saved_minutes`, `cost_usd`, `cost_basis`, `tokens_input`, `tokens_cache_read`, `tokens_output`, `model_usage` |
| Paging | keep adding `p_limit` to `p_offset` until a page comes back shorter than `p_limit` |
| Bad or revoked token | an error, never an empty list (Postgres code 28000; expected to arrive as HTTP 403, not yet seen on the real ledger) |

`model_usage` is rebuilt: model-id names only (letters, digits and `. _ : / @ -`), each with only
`inputTokens`, `outputTokens`, `cacheReadInputTokens`, `cacheCreationInputTokens`, `costUSD`
(numbers) and `priced` (true/false). Anything else in it is dropped.

Never returned: session titles, estimate notes, the action log, the keep list, any
text inside `model_usage`, or
any column added to sessions later (the list above is fixed in the function).

**Read tokens are separate from intake tokens.** They live in their own table,
`ledger_read_tokens`, which the API cannot see or change. An intake token can't
open this door, and a read token can't write through any door.

**If a read token leaks**, whoever holds it can see, for every session: when it
ran, which tool, the project name, the minutes, the cost and the per-model token
counts. They cannot see what was done or said, and cannot add, change or delete
anything. Revoke it (below) and mint a new one.

### Chii's SQL editor lines

Supabase → `chiibitsu-labs` → SQL Editor:

- **Check first** (read-only, changes nothing): paste
  `migrations/20261126_ledger_read_numbers.precheck.sql` → Run. One row comes back.
  `SAFE TO RUN` with problems `none` means go ahead; `DO NOT RUN YET` lists what differs.
- **Apply:** paste `migrations/20261126_ledger_read_numbers.sql` → Run.
- **Audit (after applying):** paste `checks/20261127_read_tokens_audit.sql` → Run. It lists each
  read token's label, date and status, never the token. Expect only tokens you made.
- **Make a read token** (shows it once; only its fingerprint is kept):
  `select public.ledger_new_read_token('nightly export');`
- **Revoke it:** `select public.ledger_revoke_read_token('nightly export');`
  (returns how many it revoked; intake tokens are not touched)

Neither line works through the API, only in the SQL editor.

## Hire cost (`20261210_ledger_hire_cost.sql`)

Adds `ledger_rates` (one hourly rate per type of work, with its source) and two columns on
`ledger_sessions`: `work_type` and `hire_rate_php`, the rate the entry was valued at. A
trigger copies the rate when a type is first set or changed, so a later rate change never
rewrites an older entry. Owners can read the rates; changing one is an SQL editor job:
`update public.ledger_rates set rate_php = ... , source_url = '...', source_note = '...', data_as_of = '...' where work_type = '...';`
The migration refuses to run if `ledger_record` has changed since it was written.
Undo: put the old page back first, then run `migrations/20261210_ledger_hire_cost.undo.sql`.

**Order:** apply the migration before the page change goes live: the page reads the new
columns and table, and fails to load without them.

## Plans (`20261210_ledger_plans.sql`)

`ledger_plans` holds what was actually paid: one row per invoice or charge (tool, amount,
`PHP` or `USD`, the period it pays for, a note; a one-off charge is a one-day period). The
page's "AI cost: what I paid" spreads each row evenly over its period and counts the days shown.
Owners can read it; rows go in through the SQL editor (examples in the migration's header).
Apply it before the page change goes live. Undo: put the old page back, then
`drop table if exists public.ledger_plans;`.

## Tests

`bash ledger/db/test/run.sh` builds a throwaway local Postgres with a **stand-in**
ledger (`test/standin_schema.sql`: the table and column names the ledger page and
client already use; the column types are guesses), applies the migration twice and
checks the door, then applies the hire-cost migration, compares the old and new
`ledger_record` on the same entries, and checks the rates, the snapshot and the undo. It never
touches the real ledger.
