// The same button, written with Effect.
import { Data, Effect } from "effect";
import { type Entry, type FakeSupabase, fakeSupabase, inputs } from "./fakes";

// Three named kinds of failure. Each carries its own message.
class NotValid extends Data.TaggedError("NotValid")<{ message: string }> {}
class SaveFailed extends Data.TaggedError("SaveFailed")<{ message: string }> {}
class ReloadFailed extends Data.TaggedError("ReloadFailed")<{ message: string }> {}

const readJson = (pasted: string): { entry?: Entry; problem?: string } => {
  try { return { entry: JSON.parse(pasted) }; } catch (err: any) { return { problem: err.message }; }
};

const parse = (pasted: string) =>
  Effect.gen(function* () {
    console.log("  step: parse");
    const { entry, problem } = readJson(pasted);
    if (!entry) {
      return yield* Effect.fail(new NotValid({ message: `That isn't valid JSON: ${problem}` }));
    }
    if (!entry.source) entry.source = "chatgpt";
    return entry;
  });

const save = (entry: Entry, sb: FakeSupabase) =>
  Effect.gen(function* () {
    const { error } = yield* Effect.promise(() => sb.rpc("ledger_add", { p_entry: entry }));
    if (error) return yield* Effect.fail(new SaveFailed({ message: error.message }));
  });

const reload = (sb: FakeSupabase) =>
  Effect.gen(function* () {
    const { error } = yield* Effect.promise(() => sb.loadRows());
    if (error) return yield* Effect.fail(new ReloadFailed({ message: error.message }));
  });

const pasteSave = (pasted: string, sb: FakeSupabase) =>
  Effect.gen(function* () {
    const entry = yield* parse(pasted);
    yield* save(entry, sb);
    yield* reload(sb);
    return "Entry saved.";
  }).pipe(
    Effect.catchTags({
      NotValid: (failure) => Effect.succeed(`NOT SAVED. ${failure.message}`),
      SaveFailed: (failure) => Effect.succeed(`NOT SAVED. Something went wrong: ${failure.message}`),
      ReloadFailed: (failure) => Effect.succeed(`Entry SAVED. The page could not refresh (${failure.message}): reload it, do not paste again`),
    }),
  );

for (const { label, pasted, reloadWorks } of inputs) {
  console.log(label);
  console.log(`  screen: ${await Effect.runPromise(pasteSave(pasted, fakeSupabase(reloadWorks)))}`);
}
