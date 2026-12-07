import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative, sep } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const srcRoot = join(root, "src");
const allowed = join(srcRoot, "ui", "primitives");
const reference = /(?:from|import)\s*\(?\s*["']glisse(?:\/[^"']*)?["']/;
const offenders = [];

function walk(directory) {
  for (const entry of readdirSync(directory)) {
    const full = join(directory, entry);
    if (statSync(full).isDirectory()) {
      walk(full);
      continue;
    }
    if (!/\.(ts|tsx|js|jsx|css)$/.test(entry)) continue;
    const source = readFileSync(full, "utf8");
    if (!reference.test(source) && !/data-glisse-/.test(source)) continue;
    if (!full.startsWith(allowed + sep)) offenders.push(relative(root, full));
  }
}

walk(srcRoot);

if (offenders.length > 0) {
  console.error("glisse may only be referenced from src/ui/primitives:");
  for (const offender of offenders) console.error(`  ${offender}`);
  process.exit(1);
}

console.log("glisse references confined to src/ui/primitives");
