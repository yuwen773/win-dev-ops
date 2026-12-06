export type TriageStatus = "GREEN" | "YELLOW" | "RED" | "UNKNOWN" | "SKIP" | "SKIPPED";
export type Coverage = "measured" | "partial" | "unavailable" | "skipped";

export interface TriagePillar {
  pillar: string;
  specialist: string;
  status: TriageStatus;
  coverage: Coverage;
  reason: string | null;
  summary: string;
}

export interface TriageCoverageSummary {
  measured: number;
  partial: number;
  unavailable: number;
  skipped: number;
  total: number;
}

export interface TriageReport {
  schema_version: 2;
  tool: string;
  version: string;
  timestamp: string;
  elapsed_seconds: number;
  budget_seconds: number;
  read_only: boolean;
  coverage_summary: TriageCoverageSummary;
  pillars: TriagePillar[];
  recommended_specialists: string[];
  details: Record<string, unknown>;
}

export interface StorageVolume {
  drive_letter: string;
  total_bytes: number | null;
  available_bytes: number | null;
  collection_status: "measured" | "unavailable";
}

export type FindingSeverity = "info" | "warning" | "critical";

export interface StorageFinding {
  type: string;
  severity: FindingSeverity;
  parameters: Record<string, unknown>;
}

export interface StorageCoverage {
  volumes: Coverage;
  cache_backflow: Coverage;
  native_config: Coverage;
  git_worktrees: Coverage;
}

export type NativeConfigStatus = "configured" | "missing" | "not_detected" | "unknown";

export interface NativeConfig {
  tool: string;
  env_var: string;
  config_path: string | null;
  status: NativeConfigStatus;
}

export interface StorageWorktree {
  repository: string;
  path: string;
  branch: string;
  status: string;
  is_locked: boolean;
  dirty_files: number | null;
}

export interface StorageAudit {
  schema_version: 1;
  collected_at: string;
  volumes: StorageVolume[];
  findings: StorageFinding[];
  coverage: StorageCoverage;
  native_configs: NativeConfig[];
  worktrees: StorageWorktree[];
}

export interface PreviewBefore {
  state: "present" | "unknown";
  size_bytes?: number;
  modified_ticks?: number;
  sha256?: string;
}

export interface PreviewAfter {
  state: "quarantined" | "deleted" | "unknown";
}

export interface PreviewPrecondition {
  code: string;
  passed: boolean;
}

export interface PreviewAction {
  step_id: string;
  type: string;
  target: string;
  before: PreviewBefore;
  after: PreviewAfter;
  scope: "user" | "admin";
  risk: "reversible" | "permanent" | "unknown";
  reversible: boolean;
  requires_permanent_confirmation: boolean;
  preconditions: PreviewPrecondition[];
  status: "READY" | "BLOCKED";
  reason_code: string;
}

export interface StoragePreview {
  schema_version: 1;
  domain: "storage";
  preview_id: string;
  plan_sha256: string;
  approvable: boolean;
  reason_code: string;
  actions: PreviewAction[];
}

export type RunStatus =
  | "RUNNING"
  | "SUCCEEDED"
  | "REJECTED"
  | "CANCELLED"
  | "PARTIAL"
  | "FAILED"
  | "INTERRUPTED";

export type PhaseStatus =
  | "NOT_RUN"
  | "RUNNING"
  | "SUCCEEDED"
  | "REJECTED"
  | "CANCELLED"
  | "PARTIAL"
  | "FAILED"
  | "INTERRUPTED";

export type StepStatus =
  | "NOT_RUN"
  | "PREPARED"
  | "APPLIED"
  | "FAILED"
  | "IRREVERSIBLE_STARTED"
  | "IRREVERSIBLE"
  | "UNDO_PREPARED"
  | "UNDONE"
  | "UNDO_CONFLICT";

export interface RunPhase {
  scope: "user" | "admin";
  status: PhaseStatus;
}

export interface RunStep {
  step_id: string;
  type: string;
  scope: "user" | "admin";
  status: StepStatus;
  reversible: boolean;
  target?: string;
  undo_ref?: string;
  reason_code?: string;
  undo_reason_code?: string;
}

export type RollbackAvailability = "full" | "partial" | "none" | "unknown";
export type QuarantineState = "prepared" | "held" | "not_applied" | "restored" | "purged";

export interface QuarantineItem {
  id: string;
  step_id: string;
  size_bytes: number;
  eligible_for_purge_at: string;
  state: QuarantineState;
  original_path: string;
  quarantine_path: string;
  sha256: string;
}

export interface RunSummary {
  quarantined_bytes: number;
  purged_item_bytes: number;
}

export interface RunApproval {
  preview_id: string;
  plan_sha256: string;
  permanent_confirmed: boolean;
}

export interface StorageRun {
  schema_version: 1;
  domain: "storage";
  run_id: string;
  preview_id: string;
  plan_sha256: string;
  created_at: string;
  status: RunStatus;
  reason_code: string;
  phases: RunPhase[];
  steps: RunStep[];
  rollback: { availability: RollbackAvailability };
  quarantine_items: QuarantineItem[];
  summary: RunSummary;
  approval?: RunApproval;
  undo_status?: "SUCCEEDED" | "NEEDS_ATTENTION";
}

export interface PlanDraftAction {
  type: "remove_file";
  path: string;
  disposition?: "quarantine" | "permanent";
  scope?: "user";
  description?: string;
}

export interface PlanDraft {
  schema_version: 1;
  name?: string;
  actions: PlanDraftAction[];
}
