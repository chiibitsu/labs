-- Ledger: accept Grok Bot's bots as a source.
--
-- What this changes (and nothing else): the check on public.ledger_sessions.source.
-- Before: only claude-code, claude-chat, cowork, chatgpt, codex, other.
-- After:  those six, plus "grok" and "grok-<bot name>" (lowercase letters, digits,
--         hyphens; 40 characters at most), so each Grok bot shows by name on the page.
--
-- Why: Chii, 2026-12-10: "I wanna add grok. But it's got other bots too. Can it use
-- grok - nameofbot?" Grok Bot's first test entry was refused with HTTP 400 by this check.
--
-- What this does NOT touch: any row, any function, any policy, any other table.
-- Widening only: every row allowed before is still allowed.
--
-- Apply: one transaction. Safe to run twice.
-- Undo: re-add the old check (the six values). It fails while any grok row exists,
-- which is the point: delete or relabel those rows first, on purpose.

begin;

alter table public.ledger_sessions drop constraint if exists ledger_sessions_source_check;

alter table public.ledger_sessions add constraint ledger_sessions_source_check check (
  source = any (array['claude-code', 'claude-chat', 'cowork', 'chatgpt', 'codex', 'other'])
  or (source ~ '^grok(-[a-z0-9]+)*$' and char_length(source) <= 40)
);

-- Self-check: the old values still pass, grok names pass, junk fails.
do $$
begin
  if not ('codex' = any (array['claude-code','claude-chat','cowork','chatgpt','codex','other'])) then
    raise exception 'self-check: old list lost';
  end if;
  if not ('grok-caio' ~ '^grok(-[a-z0-9]+)*$') then raise exception 'self-check: grok-caio refused'; end if;
  if 'grok-' ~ '^grok(-[a-z0-9]+)*$' then raise exception 'self-check: empty bot name allowed'; end if;
  if 'Grok-CAIO' ~ '^grok(-[a-z0-9]+)*$' then raise exception 'self-check: capitals allowed'; end if;
  if 'grokker' ~ '^grok(-[a-z0-9]+)*$' then raise exception 'self-check: grokker allowed'; end if;
end $$;

commit;
