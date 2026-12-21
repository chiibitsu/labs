// The same three inputs go to both versions.
export type Application = { name: string; email: string };

export const inputs = [
  { label: "1. incomplete", app: { name: "Ana", email: "" }, calendarUp: true },
  { label: "2. calendar unavailable", app: { name: "Ben", email: "ben@example.com" }, calendarUp: false },
  { label: "3. success", app: { name: "Cara", email: "cara@example.com" }, calendarUp: true },
];

export const missingFields = (app: Application) =>
  (["name", "email"] as const).filter((field) => app[field] === "");
