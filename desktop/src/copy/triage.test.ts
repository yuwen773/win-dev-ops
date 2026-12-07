import { describe, expect, it } from "vitest";
import { summarizePillar } from "./triage";
import type { TriageDetails } from "../studios/triageDetails";

const sampleDetails: TriageDetails = {
  disks: [{ drive: "C:", totalGb: 300, freeGb: 100, freePct: 33.3 }],
  pagefileGb: 28,
  pagefileBloated: true,
  memory: { totalGb: 15.18, availGb: 1.99, usedPct: 86.9, commitGb: 28.13, nonpagedGb: 1.42 },
  power: { overlay: "Balanced", acSleepSec: 0 },
  env: { findings_p0: 0, findings_p1: 6, findings_p2: 1, machine_shadows_user_count: 3, store_stub_total_count: 0 },
  tunAdapters: ["Mihomo"],
  scatteredRoots: [],
};

describe("human-first triage summaries", () => {
  it("formats Chinese plain-language headline and structured chips without raw CLI pipe strings", () => {
    const storage = summarizePillar(
      { pillar: "Storage", specialist: "windows-storage-ops", status: "YELLOW", coverage: "measured", reason: null, summary: "System pagefile.sys bloated to 28GB" },
      sampleDetails,
      "zh-CN",
    );
    expect(storage.view).toBe("storage");
    expect(storage.headline).toContain("28 GB");
    expect(storage.chips).toContain("C: 可用 100 GB");

    const env = summarizePillar(
      { pillar: "Environment", specialist: "windows-env-ops", status: "YELLOW", coverage: "measured", reason: null, summary: "Findings P0=0/P1=6/P2=1" },
      sampleDetails,
      "zh-CN",
    );
    expect(env.view).toBe("environment");
    expect(env.headline).toContain("6 项");
    expect(env.chips).toContain("PATH 覆盖 3 项");
  });
});
