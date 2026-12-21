import { Data, Effect } from "effect";
import { type Application, inputs, missingFields } from "./shared";

// Two named kinds of failure. Each carries its own message.
class Incomplete extends Data.TaggedError("Incomplete")<{ message: string }> {}
class CalendarDown extends Data.TaggedError("CalendarDown")<{ message: string }> {}

const validate = (app: Application) =>
  Effect.gen(function* () {
    console.log("  step: validate");
    const missing = missingFields(app);
    if (missing.length > 0) {
      return yield* Effect.fail(new Incomplete({ message: `Application incomplete. Missing: ${missing.join(", ")}` }));
    }
    return "Application complete";
  });

const save = (app: Application) =>
  Effect.sync(() => {
    console.log("  step: save");
    return `saved ${app.name}`;
  });

const loadCalendar = (calendarUp: boolean) =>
  Effect.gen(function* () {
    console.log("  step: load calendar");
    if (!calendarUp) {
      return yield* Effect.fail(new CalendarDown({ message: "Calendar unavailable" }));
    }
    return "Tue 10:00";
  });

const flow = (app: Application, calendarUp: boolean) =>
  Effect.gen(function* () {
    yield* validate(app);
    yield* save(app);
    const slot = yield* loadCalendar(calendarUp);
    return `SAVED and BOOKED for ${slot}`;
  }).pipe(
    Effect.catchTags({
      Incomplete: (failure) => Effect.succeed(`NOT SAVED. ${failure.message}`),
      CalendarDown: (failure) => Effect.succeed(`SAVED. ${failure.message}: retry booking`),
    }),
  );

for (const { label, app, calendarUp } of inputs) {
  console.log(label);
  console.log(`  result: ${Effect.runSync(flow(app, calendarUp))}`);
}
