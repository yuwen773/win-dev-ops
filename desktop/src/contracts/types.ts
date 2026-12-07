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

export type Domain = "storage" | "perf" | "env" | "network" | "apps";

export interface PreviewBefore {
  state: string;
  size_bytes?: number;
  modified_ticks?: number;
  sha256?: string;
  pagefile?: { automatic: boolean; settings: { path: string; initial_mb: number; maximum_mb: number }[] };
  [key: string]: unknown;
}

export interface PreviewAfter {
  state: string;
  initial_mb?: number;
  maximum_mb?: number;
  pending_reboot?: boolean;
  [key: string]: unknown;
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
  domain: Domain;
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
  pending_reboot?: boolean;
}

export type RollbackAvailability = "full" | "partial" | "none" | "unknown";
export type QuarantineState = "prepared" | "held" | "not_applied" | "restored" | "purged" | "purge_interrupted";

export interface QuarantineItem {
  id: string;
  step_id: string;
  size_bytes: number;
  eligible_for_purge_at: string;
  state: QuarantineState;
  original_path: string;
  quarantine_path: string;
  sha256: string;
  purged_bytes?: number;
  residual_size_bytes?: number;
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
  domain: Domain;
  run_id: string;
  preview_id: string;
  plan_sha256: string;
  created_at: string;
  status: RunStatus;
  observation?: "ACTIVE" | "NEEDS_VERIFICATION";
  reason_code: string;
  phases: RunPhase[];
  steps: RunStep[];
  rollback: { availability: RollbackAvailability };
  quarantine_items: QuarantineItem[];
  last_quarantine_action?: { status: string; reason_code?: string; measured_free_bytes_delta?: number | null };
  summary: RunSummary;
  approval?: RunApproval;
  undo_status?: "RUNNING" | "SUCCEEDED" | "NEEDS_ATTENTION";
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

export interface PerfPoolTag {
  Tag: string;
  NonPagedMB: number;
  PagedMB: number;
  NonPagedAllocs: number;
  NonPagedFrees: number;
  NonPagedNetAllocs: number;
}

export interface PerfProcessGroup {
  Name: string;
  Count: number;
  PrivGB: number;
  WorkGB: number;
  Handles: number;
  CPU_s: number;
}

export interface PerfStructuredFinding {
  code: string;
  severity: string;
  title: string;
  remediation_class: string;
  evidence: Record<string, unknown>;
  suggested_actions: Record<string, unknown>[];
  candidates: Record<string, unknown>[];
  rationale: string;
}

export interface PerfAudit {
  schema_version: number;
  tool: string;
  captured_at: string;
  is_admin: boolean;
  host: {
    os_build: string;
    system_locale: string;
    ui_locale: string;
    uptime_hours: number;
    ac_online: boolean;
    gpu_count: number;
  };
  metrics: {
    ram_total_gb: number;
    ram_in_use_gb: number;
    ram_in_use_pct: number;
    ram_available_gb: number;
    commit_total_gb: number;
    commit_limit_gb: number;
    commit_peak_gb: number;
    kernel_nonpaged_gb: number;
    kernel_paged_gb: number;
    pages_per_sec: number;
    handle_count: number;
    process_count: number;
    ac_overlay_guid: string;
    ac_overlay_label: string;
    dc_overlay_guid: string;
    ac_sleep_idle_sec: number;
    ac_video_idle_sec: number;
    wake_armed_count: number;
    wake_armed_devices: string[];
    running_services_total: number;
    running_services_3p: number;
    hkcu_startup_enabled: number;
    non_ms_tasks_enabled: number;
    s0ix_exits_7d: number;
    cpu_throttle_events_7d: number;
    battery_health_pct: number | null;
    battery_cycles: string | number | null;
  };
  top_pool_tags: PerfPoolTag[];
  top_mem_groups: PerfProcessGroup[];
  findings: string[];
  structured_findings: PerfStructuredFinding[];
  unavailable_probes: string[];
}

export interface EnvPathEntry {
  index: number;
  raw: string;
  expanded: string;
  exists: boolean;
  duplicate: boolean;
  protected: boolean;
  has_vars: boolean;
}

export interface EnvPathPlane {
  scope: string;
  registry_kind: string;
  raw_length: number;
  entry_count: number;
  dead_count: number;
  duplicate_count: number;
  entries: EnvPathEntry[];
}

export interface EnvCommandCandidate {
  file: string;
  plane: string;
  classification: string;
  reparse_target: string | null;
  sibling_count: number;
}

export interface EnvCommandResolution {
  command: string;
  distinct_dir_count: number;
  is_shadowed: boolean;
  primary_path: string;
  primary_plane: string;
  primary_class: string;
  candidates: EnvCommandCandidate[];
}

export interface EnvAudit {
  schema_version: number;
  tool_version: string;
  timestamp: string;
  host: {
    is_admin: boolean;
    os_caption: string;
    os_build: string;
    system_locale: string;
    ui_locale: string;
    system_acp: number;
    system_oemcp: number;
    ps_default_cp: number;
  };
  switches: {
    long_paths_enabled: number | boolean;
    dev_mode_enabled: number | boolean;
    pythonutf8_user: string | null;
    pythonutf8_machine: string | null;
    pythonioencoding: string | null;
    lang_user: string | null;
  };
  git: {
    installed: boolean;
    version: string | null;
    core_autocrlf: string | null;
    core_longpaths: string | null;
    core_quotepath: string | null;
    http_sslbackend: string | null;
    http_sslcainfo: string | null;
    sslcainfo_exists: boolean;
  };
  path_topology: {
    machine: EnvPathPlane;
    user: EnvPathPlane;
  };
  command_resolution: EnvCommandResolution[];
  store_stubs: {
    primary: string[];
    secondary: string[];
  };
  machine_overrides_user: {
    command: string;
    winner: string;
    shadowed: string[];
  }[];
  toolchains: Record<string, { executable?: string; version?: string; healthy?: boolean; exit_code?: number }>;
  env_hygiene: {
    dead_env_vars: { scope: string; name: string; value: string }[];
    malformed_env_vars: { scope: string; name: string; value: string }[];
    redacted_secret_counts: { Machine: number; User: number };
  };
  metrics: Record<string, number>;
  findings: { severity: string; code: string; title: string; detail: string }[];
}

export interface NetworkAdapterInfo {
  Name: string;
  InterfaceDescription: string;
  Status: string;
  LinkSpeed?: string;
}

export interface NetworkAudit {
  schema_version: number;
  captured_at: string;
  tun_adapters: NetworkAdapterInfo[];
  wininet: {
    enabled: boolean | null;
    proxy_configured: boolean;
    pac_configured: boolean;
  };
  winhttp: string;
  proxy_variables: {
    User: string[];
    Machine: string[];
  };
  adapters: NetworkAdapterInfo[];
  wifi_scan: string | null;
  profiles: string[];
}

export interface AppAttributedItem {
  Name: string;
  Type: string;
  Score: number;
  Reasons: string;
}

export interface AppAudit {
  SourceDir: string;
  TargetExe: string;
  Keyword: string;
  IsAdmin: boolean;
  IsFlatInstall: boolean;
  ManifestPath: string;
  AttributedFiles: AppAttributedItem[];
  AttributedDirs: AppAttributedItem[];
  AmbiguousItems: AppAttributedItem[];
  ProtectedNeighbors: AppAttributedItem[];
  RunningProcesses: { Name: string; ProcessId: number; ExecutablePath: string }[];
  HandleLockers: string[];
  UninstallEntries: { Key: string; DisplayName: string; DisplayVersion?: string; UninstallString?: string }[];
  StartupRunEntries: { Key: string; Name: string; Value: string }[];
  HkcuClasses: string[];
  Shortcuts: { Path: string; TargetPath: string; WorkDir?: string; Icon?: string }[];
  SparseAppx: { ExternalLocation: string }[];
  FirewallRules: { RuleName: string; DisplayName: string; Program: string }[];
  Services: { Name: string; State: string; StartMode: string; PathName: string }[];
  ScheduledTasks: { TaskName: string; TaskPath: string; State: string }[];
  Tier: string;
  TierReason: string;
}
