import fs from "node:fs";
import path from "node:path";

const MAX_JS_CHUNK_BYTES = 500 * 1024;
const MAX_INSTALLER_BYTES = 10 * 1024 * 1024;

const distAssets = path.resolve("dist/assets");
if (!fs.existsSync(distAssets)) {
  console.error("dist/assets not found; run npm run build first.");
  process.exit(1);
}

const violations = [];
for (const entry of fs.readdirSync(distAssets)) {
  if (!entry.endsWith(".js")) continue;
  const full = path.join(distAssets, entry);
  const size = fs.statSync(full).size;
  if (size > MAX_JS_CHUNK_BYTES) {
    violations.push(`${entry}: ${(size / 1024).toFixed(2)} kB exceeds 500 kB chunk budget`);
  }
}

const installerFlagIndex = process.argv.indexOf("--installer");
if (installerFlagIndex !== -1 && process.argv[installerFlagIndex + 1]) {
  const installerPath = path.resolve(process.argv[installerFlagIndex + 1]);
  if (!fs.existsSync(installerPath)) {
    violations.push(`installer not found: ${installerPath}`);
  } else {
    const size = fs.statSync(installerPath).size;
    const mb = (size / (1024 * 1024)).toFixed(2);
    console.log(`Installer size: ${mb} MB (budget < 10 MB, target 6-8 MB)`);
    if (size >= MAX_INSTALLER_BYTES) {
      violations.push(`installer ${path.basename(installerPath)} (${mb} MB) exceeds 10 MB release gate`);
    }
  }
}

if (violations.length > 0) {
  for (const v of violations) console.error(`BUNDLE SIZE GATE FAILED: ${v}`);
  process.exit(1);
}

console.log("bundle size gate passed (all JS chunks <= 500 kB)");
