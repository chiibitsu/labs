// The "paste an entry" button of the ledger page, as it is written today:
// ledger/index.html, lines 607-615, with toast, fail and loadAll from
// lines 308-312 and 355-372. Only the database and the screen are swapped
// for stand-ins. The logic is unchanged.
import { type FakeSupabase, fakeSupabase, inputs } from "./fakes";

const toast = (msg: string) => console.log(`  screen: ${msg}`);
const fail = (e: any) => toast("Something went wrong: " + (e?.message || e));

async function loadAll(sb: FakeSupabase) {
  try {
    const r = await sb.loadRows();
    if (r.error) throw r.error;
  } catch (e) { fail(e); }
}

async function pasteSave(pasted: string, sb: FakeSupabase) {
  console.log("  step: parse");
  let entry;
  try { entry = JSON.parse(pasted); } catch (err: any) { return toast("That isn't valid JSON: " + err.message); }
  if (!entry.source) entry.source = "chatgpt";
  const { error } = await sb.rpc("ledger_add", { p_entry: entry });
  if (error) return fail(error);
  toast("Entry saved."); await loadAll(sb);
}

for (const { label, pasted, reloadWorks } of inputs) {
  console.log(label);
  await pasteSave(pasted, fakeSupabase(reloadWorks));
}
