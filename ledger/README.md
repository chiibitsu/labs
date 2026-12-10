# The Ledger: time dividend

Private. For every AI job session it records **how long it would have taken a
competent human by hand** next to **how much of your own time it took** and **what the AI cost**. It also
keeps a daily plain-language log of what was done, and a **keep list**: tasks the
AI hands back to you, plus pre-set shares for where saved time goes, so
Parkinson's law can't quietly fill it with more work.

- **Daily page:** [labs.chiibitsu.com/ledger](https://labs.chiibitsu.com/ledger/) (magic-link login, owners only)
- **Data:** Supabase project `chiibitsu-labs`, tables `ledger_*`, row-level security on all of them
- **Later:** public human sign-off receipts in aikiri-network, linked per session via `receipt_url`

## How each tool gets logged

| Where you work | How it's recorded | What you do |
|---|---|---|
| Claude Code (cloud, CLI, desktop) | `time-dividend` plugin. Hooks record AI time and your time automatically; the `log-session` skill adds the human-equivalent estimate and the log lines | One-time setup below |
| Claude chat & Cowork | [`elsewhere/claude-chat-skill`](./elsewhere/claude-chat-skill/SKILL.md) writes through the Supabase connector | Upload the skill once, say "log it" |
| ChatGPT | Custom instruction makes it reply with a JSON block | Say "log it", paste the block on the page |
| Codex | `AGENTS.md` snippet posts with your token | One-time setup |

Details for ChatGPT and Codex: [`elsewhere/chatgpt-and-codex.md`](./elsewhere/chatgpt-and-codex.md).

One line format for every tool, and how to add a new one: [`FORMAT.md`](./FORMAT.md).
If a session can't reach the ledger, it says so at the next session start and keeps
the line to retry; it never invents numbers.

## One-time setup (about 10 minutes)

1. **Allow the login link.** Supabase → `chiibitsu-labs` → Authentication → URL
   Configuration → Redirect URLs: add `https://labs.chiibitsu.com/ledger/`.
2. **Sign in** at labs.chiibitsu.com/ledger and create a token under
   *Intake tokens* (one per tool, e.g. "Claude Code cloud").
3. **Claude Code on the web:** add the token to your cloud environment as an
   environment variable named `LEDGER_TOKEN` (environment menu → Edit). Any repo
   that should log sessions needs this in `.claude/settings.json` (this repo
   already has it):

   ```json
   {
     "extraKnownMarketplaces": { "chiibitsu-labs": { "source": { "source": "github", "repo": "chiibitsu/labs" } } },
     "enabledPlugins": { "time-dividend@chiibitsu-labs": true }
   }
   ```

4. **Claude Code on your Mac:** `/plugin marketplace add chiibitsu/labs`, then
   `/plugin install time-dividend@chiibitsu-labs`. It asks for the token
   (stored securely), or set `LEDGER_TOKEN` in your shell.
5. **Claude chat / Cowork:** upload `elsewhere/claude-chat-skill/SKILL.md` as a
   skill. It uses your Supabase connector.

## How the numbers work

- **AI time:** sum of gaps between AI events in the transcript, ignoring gaps over 10 min.
- **Your time:** for each of your prompts, the time since the AI last finished (reading
  and typing), capped at 5 min so time away doesn't count, plus 2 min for the first
  prompt and the final read.
- **Human-equivalent:** the AI's honest estimate, with a range and the concrete output
  it counted (`estimate_basis`). Mark estimates *too low / about right / too high* on
  the page each week; that calibration is what makes the data worth something.
- **Saved** = human-equivalent − your time. Sessions without an estimate aren't counted.
- **Would have cost to hire:** saved hours × the hourly rate for the entry's type of
  work (`work_type`), shown in pesos next to the AI cost (converted at USD 1 = ₱64.20).
  Rates are the lowest credible ones, in the `ledger_rates` table; the page's "rates"
  link shows them and their sources. Entries without a type or an estimate aren't counted; one where your
  time exceeded the estimate counts as ₱0, never negative.
- **AI cost: what I paid:** the payments for each tool (`ledger_plans`: each invoice or
  charge with the period it pays for), each spread evenly over its period, counting only the
  days a view covers, in pesos. The standard per-use price sits under it in small text.
  No plan rows yet: the page says "Plan fees not set".
- **Cost & tokens:** Claude Code writes a running cost total and per-model token
  counts into every transcript; the hook records them as reported (`cost_basis =
  reported`). That's the API-equivalent cost: on a subscription it isn't your bill,
  but it's the honest number to set against a human's hours. Cloud transcripts
  carry no cost total, so there the client adds up each message's tokens and prices
  them from list prices (`cost_basis = estimate`; `partial` if a model has no listed
  price). See [`FORMAT.md`](./FORMAT.md). The page shows this
  per-use price per entry, in small text under "what I paid" in the day and all-time
  totals, and as **cost per saved hour** overall. ChatGPT and Codex
  don't report cost, so fill it in by hand if you want it (`manual`).

## Files

- `index.html`: the private daily page
- `FORMAT.md`: the ledger line format and the adapter guide
- `adapters/`: worked adapter example (local model)
- `plugin/`: Claude Code plugin (`hooks/`, `scripts/ledger.py`, `skills/log-session/`)
- `elsewhere/`: Claude chat/Cowork skill, ChatGPT and Codex instructions
- `../.claude-plugin/marketplace.json`: makes this repo a plugin marketplace
