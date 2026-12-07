import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

const fixtureRoot = resolve(process.cwd(), "..", "tests", "contracts", "fixtures");

export function readFixture(name: string): Record<string, unknown> {
  const path = resolve(fixtureRoot, `${name}.json`);
  if (!existsSync(path)) throw new Error(`contract fixture not found: ${path}`);
  return JSON.parse(readFileSync(path, "utf8")) as Record<string, unknown>;
}
