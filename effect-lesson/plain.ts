import { type Application, inputs, missingFields } from "./shared";

// A step's answer is one of two shapes: it worked, or it failed with a reason.
type Result<T, E> = { ok: true; value: T } | { ok: false; error: E };

function validate(app: Application): Result<string, string> {
  console.log("  step: validate");
  const missing = missingFields(app);
  if (missing.length > 0) {
    return { ok: false, error: `Application incomplete. Missing: ${missing.join(", ")}` };
  }
  return { ok: true, value: "Application complete" };
}

function save(app: Application): string {
  console.log("  step: save");
  return `saved ${app.name}`;
}

function loadCalendar(calendarUp: boolean): Result<string, string> {
  console.log("  step: load calendar");
  if (!calendarUp) {
    return { ok: false, error: "Calendar unavailable" };
  }
  return { ok: true, value: "Tue 10:00" };
}

function flow(app: Application, calendarUp: boolean): string {
  const checked = validate(app);
  if (!checked.ok) {
    return `NOT SAVED. ${checked.error}`;
  }
  save(app);
  const slot = loadCalendar(calendarUp);
  if (!slot.ok) {
    return `SAVED. ${slot.error}: retry booking`;
  }
  return `SAVED and BOOKED for ${slot.value}`;
}

for (const { label, app, calendarUp } of inputs) {
  console.log(label);
  console.log(`  result: ${flow(app, calendarUp)}`);
}
