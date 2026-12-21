// Runs both versions and prints their output in two columns.
import { execFileSync } from "node:child_process";

const run = (file) => execFileSync("npx", ["tsx", file], { encoding: "utf8" }).trimEnd().split("\n");
const left = run("page-today.ts");
const right = run("with-effect.ts");
const width = 62;

console.log("THE PAGE TODAY".padEnd(width) + "| WITH EFFECT");
console.log("-".repeat(width) + "+" + "-".repeat(width));
for (let i = 0; i < Math.max(left.length, right.length); i++) {
  console.log((left[i] ?? "").padEnd(width) + "| " + (right[i] ?? ""));
}
