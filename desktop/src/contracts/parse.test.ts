import { describe, expect, it } from "vitest";
import { parsePlanDraft, parsePreview, parseRun, parseStorageAudit, parseTriage } from "./parse";
import { readFixture } from "../test/fixtures";

function fixture(name: string): unknown {
  return readFixture(name);
}

describe("contract parsers", () => {
  it("accepts the controlled preview fixtures", () => {
    const success = parsePreview(fixture("preview-success"));
    expect(success.ok).toBe(true);
    if (success.ok) {
      expect(success.value.approvable).toBe(true);
      expect(success.value.actions[0].after.state).toBe("quarantined");
    }
    const rejected = parsePreview(fixture("preview-rejected"));
    expect(rejected.ok).toBe(true);
    if (rejected.ok) {
      expect(rejected.value.approvable).toBe(false);
      expect(rejected.value.actions[0].reason_code).toBe("PROTECTED_TARGET");
    }
  });

  it("accepts the controlled run fixture and refuses unknown manifest versions", () => {
    const run = parseRun(fixture("run-uac-cancelled-after-user"));
    expect(run.ok).toBe(true);
    if (run.ok) {
      expect(run.value.status).toBe("PARTIAL");
      expect(run.value.rollback.availability).toBe("full");
    }
    const unknown = parseRun(fixture("run-unknown-version"));
    expect(unknown.ok).toBe(false);
    if (!unknown.ok) expect(unknown.kind).toBe("unsupported_version");
  });

  it("rejects documents that miss required fields", () => {
    const broken = parsePreview({ schema_version: 1, domain: "storage" });
    expect(broken.ok).toBe(false);
    if (!broken.ok) expect(broken.kind).toBe("invalid");
  });

  it("rejects unsupported preview versions", () => {
    const preview = fixture("preview-success") as Record<string, unknown>;
    const result = parsePreview({ ...preview, schema_version: 99 });
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.kind).toBe("unsupported_version");
  });

  it("accepts a minimal triage and storage audit document", () => {
    const triage = parseTriage({
      schema_version: 2,
      tool: "win-dev-triage",
      version: "1.0.0",
      timestamp: "2026-12-06T09:00:00+00:00",
      elapsed_seconds: 8.8,
      budget_seconds: 25,
      read_only: true,
      coverage_summary: { measured: 5, partial: 0, unavailable: 0, skipped: 0, total: 5 },
      pillars: [
        {
          pillar: "Storage",
          specialist: "windows-storage-ops",
          status: "GREEN",
          coverage: "measured",
          reason: null,
          summary: "ok",
        },
      ],
      recommended_specialists: [],
      details: {},
    });
    expect(triage.ok).toBe(true);

    const audit = parseStorageAudit({
      schema_version: 1,
      collected_at: "2026-12-06T09:00:00+00:00",
      volumes: [
        { drive_letter: "C", total_bytes: 100, available_bytes: 40, collection_status: "measured" },
      ],
      findings: [{ type: "backflow", severity: "warning", parameters: { name: "npm" } }],
      coverage: {
        volumes: "measured",
        cache_backflow: "measured",
        native_config: "partial",
        git_worktrees: "unavailable",
      },
      native_configs: [{ tool: "npm", env_var: "npm_config_cache", config_path: null, status: "missing" }],
      worktrees: [],
    });
    expect(audit.ok).toBe(true);
  });

  it("accepts a plan draft and refuses other versions", () => {
    const draft = parsePlanDraft({
      schema_version: 1,
      actions: [{ type: "remove_file", path: "C:\\Users\\Example\\sample.txt" }],
    });
    expect(draft.ok).toBe(true);
    expect(parsePlanDraft({ schema_version: 2, actions: [] }).ok).toBe(false);
  });
});
