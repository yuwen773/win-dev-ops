import type {
  PlanDraft,
  PreviewAction,
  StorageAudit,
  StoragePreview,
  StorageRun,
  TriageReport,
} from "./types";

export type ParseFailureKind = "unsupported_version" | "invalid";

export interface ParseFailure {
  ok: false;
  kind: ParseFailureKind;
  message: string;
}

export type ParseResult<T> = { ok: true; value: T } | ParseFailure;

type FieldKind =
  | "string"
  | "number"
  | "boolean"
  | "array"
  | "object"
  | "nullable-number"
  | "nullable-string";

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function matches(value: unknown, kind: FieldKind): boolean {
  switch (kind) {
    case "string":
      return typeof value === "string";
    case "number":
      return typeof value === "number" && Number.isFinite(value);
    case "boolean":
      return typeof value === "boolean";
    case "array":
      return Array.isArray(value);
    case "object":
      return isRecord(value);
    case "nullable-number":
      return value === null || (typeof value === "number" && Number.isFinite(value));
    case "nullable-string":
      return value === null || typeof value === "string";
  }
}

function checkFields(
  record: Record<string, unknown>,
  spec: Record<string, FieldKind>,
  label: string,
): string | null {
  for (const [name, kind] of Object.entries(spec)) {
    if (!Object.hasOwn(record, name)) return `${label}.${name} is missing`;
    if (!matches(record[name], kind)) return `${label}.${name} is not a ${kind}`;
  }
  return null;
}

function checkItems(
  value: unknown,
  spec: Record<string, FieldKind>,
  label: string,
): string | null {
  if (!Array.isArray(value)) return `${label} is not an array`;
  for (const [index, item] of value.entries()) {
    if (!isRecord(item)) return `${label}[${index}] is not an object`;
    const problem = checkFields(item, spec, `${label}[${index}]`);
    if (problem) return problem;
  }
  return null;
}

function versionFailure(raw: unknown, expected: number, label: string): ParseFailure | null {
  if (!isRecord(raw)) return { ok: false, kind: "invalid", message: `${label} is not an object` };
  const version = raw.schema_version;
  if (typeof version !== "number") {
    return { ok: false, kind: "invalid", message: `${label}.schema_version is missing` };
  }
  if (version !== expected) {
    return {
      ok: false,
      kind: "unsupported_version",
      message: `${label} schema_version ${version} is not supported`,
    };
  }
  return null;
}

function invalid(message: string): ParseFailure {
  return { ok: false, kind: "invalid", message };
}

const pillarSpec: Record<string, FieldKind> = {
  pillar: "string",
  specialist: "string",
  status: "string",
  coverage: "string",
  reason: "nullable-string",
  summary: "string",
};

const coverageSummarySpec: Record<string, FieldKind> = {
  measured: "number",
  partial: "number",
  unavailable: "number",
  skipped: "number",
  total: "number",
};

export function parseTriage(raw: unknown): ParseResult<TriageReport> {
  const version = versionFailure(raw, 2, "triage");
  if (version) return version;
  const record = raw as Record<string, unknown>;
  const problem =
    checkFields(
      record,
      {
        tool: "string",
        version: "string",
        timestamp: "string",
        elapsed_seconds: "number",
        budget_seconds: "number",
        read_only: "boolean",
        coverage_summary: "object",
        pillars: "array",
        recommended_specialists: "array",
        details: "object",
      },
      "triage",
    ) ??
    checkFields(record.coverage_summary as Record<string, unknown>, coverageSummarySpec, "triage.coverage_summary") ??
    checkItems(record.pillars, pillarSpec, "triage.pillars");
  if (problem) return invalid(problem);
  return { ok: true, value: record as unknown as TriageReport };
}

const volumeSpec: Record<string, FieldKind> = {
  drive_letter: "string",
  total_bytes: "nullable-number",
  available_bytes: "nullable-number",
  collection_status: "string",
};

const findingSpec: Record<string, FieldKind> = {
  type: "string",
  severity: "string",
  parameters: "object",
};

const coverageSpec: Record<string, FieldKind> = {
  volumes: "string",
  cache_backflow: "string",
  native_config: "string",
  git_worktrees: "string",
};

const nativeConfigSpec: Record<string, FieldKind> = {
  tool: "string",
  env_var: "string",
  config_path: "nullable-string",
  status: "string",
};

const worktreeSpec: Record<string, FieldKind> = {
  repository: "string",
  path: "string",
  branch: "string",
  status: "string",
  is_locked: "boolean",
  dirty_files: "nullable-number",
};

export function parseStorageAudit(raw: unknown): ParseResult<StorageAudit> {
  const version = versionFailure(raw, 1, "storage audit");
  if (version) return version;
  const record = raw as Record<string, unknown>;
  const problem =
    checkFields(
      record,
      {
        collected_at: "string",
        volumes: "array",
        findings: "array",
        coverage: "object",
        native_configs: "array",
        worktrees: "array",
      },
      "storage audit",
    ) ??
    checkItems(record.volumes, volumeSpec, "storage audit.volumes") ??
    checkItems(record.findings, findingSpec, "storage audit.findings") ??
    checkFields(record.coverage as Record<string, unknown>, coverageSpec, "storage audit.coverage") ??
    checkItems(record.native_configs, nativeConfigSpec, "storage audit.native_configs") ??
    checkItems(record.worktrees, worktreeSpec, "storage audit.worktrees");
  if (problem) return invalid(problem);
  return { ok: true, value: record as unknown as StorageAudit };
}

const preconditionSpec: Record<string, FieldKind> = { code: "string", passed: "boolean" };

const actionSpec: Record<string, FieldKind> = {
  step_id: "string",
  type: "string",
  target: "string",
  before: "object",
  after: "object",
  scope: "string",
  risk: "string",
  reversible: "boolean",
  requires_permanent_confirmation: "boolean",
  preconditions: "array",
  status: "string",
  reason_code: "string",
};

export function parsePreview(raw: unknown): ParseResult<StoragePreview> {
  const version = versionFailure(raw, 1, "preview");
  if (version) return version;
  const record = raw as Record<string, unknown>;
  const problem =
    checkFields(
      record,
      {
        domain: "string",
        preview_id: "string",
        plan_sha256: "string",
        approvable: "boolean",
        reason_code: "string",
        actions: "array",
      },
      "preview",
    ) ?? checkPreviewActions(record.actions);
  if (problem) return invalid(problem);
  return { ok: true, value: record as unknown as StoragePreview };
}

function checkPreviewActions(actions: unknown): string | null {
  const problem = checkItems(actions, actionSpec, "preview.actions");
  if (problem) return problem;
  for (const [index, action] of (actions as PreviewAction[]).entries()) {
    const preconditions = checkItems(
      action.preconditions,
      preconditionSpec,
      `preview.actions[${index}].preconditions`,
    );
    if (preconditions) return preconditions;
    if (!matches(action.before.state, "string")) {
      return `preview.actions[${index}].before.state is not a string`;
    }
    if (!matches(action.after.state, "string")) {
      return `preview.actions[${index}].after.state is not a string`;
    }
  }
  return null;
}

const phaseSpec: Record<string, FieldKind> = { scope: "string", status: "string" };

const stepSpec: Record<string, FieldKind> = {
  step_id: "string",
  type: "string",
  scope: "string",
  status: "string",
  reversible: "boolean",
};

const quarantineSpec: Record<string, FieldKind> = {
  id: "string",
  step_id: "string",
  size_bytes: "number",
  eligible_for_purge_at: "string",
  state: "string",
  original_path: "string",
  quarantine_path: "string",
  sha256: "string",
};

export function parseRun(raw: unknown): ParseResult<StorageRun> {
  const version = versionFailure(raw, 1, "run manifest");
  if (version) return version;
  const record = raw as Record<string, unknown>;
  const problem =
    checkFields(
      record,
      {
        domain: "string",
        run_id: "string",
        preview_id: "string",
        plan_sha256: "string",
        created_at: "string",
        status: "string",
        reason_code: "string",
        phases: "array",
        steps: "array",
        rollback: "object",
        quarantine_items: "array",
        summary: "object",
      },
      "run manifest",
    ) ??
    checkItems(record.phases, phaseSpec, "run manifest.phases") ??
    checkItems(record.steps, stepSpec, "run manifest.steps") ??
    checkFields(
      record.rollback as Record<string, unknown>,
      { availability: "string" },
      "run manifest.rollback",
    ) ??
    checkItems(record.quarantine_items, quarantineSpec, "run manifest.quarantine_items") ??
    checkFields(
      record.summary as Record<string, unknown>,
      { quarantined_bytes: "number", purged_item_bytes: "number" },
      "run manifest.summary",
    );
  if (problem) return invalid(problem);
  return { ok: true, value: record as unknown as StorageRun };
}

const draftActionSpec: Record<string, FieldKind> = { type: "string", path: "string" };

export function parsePlanDraft(raw: unknown): ParseResult<PlanDraft> {
  const version = versionFailure(raw, 1, "plan draft");
  if (version) return version;
  const record = raw as Record<string, unknown>;
  const problem =
    checkFields(record, { actions: "array" }, "plan draft") ??
    checkItems(record.actions, draftActionSpec, "plan draft.actions");
  if (problem) return invalid(problem);
  return { ok: true, value: record as unknown as PlanDraft };
}
