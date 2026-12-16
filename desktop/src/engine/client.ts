import { Channel, invoke } from "@tauri-apps/api/core";
import { listen, type UnlistenFn } from "@tauri-apps/api/event";

export interface RuntimeHealth {
  pwsh_path: string | null;
  version: string | null;
  supported: boolean;
  install_hint: string | null;
  scripts_root: string;
}

export interface EngineOutcome {
  exit_code: number;
  document: unknown | null;
  message: string | null;
  contract_error?: string | null;
}

/** Throw when the Rust engine reported a contract mismatch, even if a document is present. */
export function assertContractOk(outcome: EngineOutcome): void {
  if (outcome.contract_error) {
    throw new Error(outcome.contract_error);
  }
}

export interface TriageRecord {
  recorded_at: string;
  engine_version: string;
  report: unknown;
}

export interface LiveMetrics {
  memory_total_bytes: number | null;
  memory_available_bytes: number | null;
  commit_bytes: number | null;
  commit_limit_bytes: number | null;
  nonpaged_bytes: number | null;
  disk_drive: string | null;
  disk_available_bytes: number | null;
  disk_total_bytes: number | null;
  active_tunnel_interfaces: number | null;
  power_overlay_guid: string | null;
}

export interface DirNode {
  path: string;
  depth: number;
  bytes: number;
  files: number;
  complete: boolean;
}

export type ScanEvent = { event: "started" } | { event: "node"; data: DirNode };

export interface IndexedRun {
  approval_only?: boolean;
  domain: "storage" | "env" | "perf" | "network" | "apps";
  id: string;
  recorded_at: string;
  manifest: unknown | null;
  logs: string[];
}

export interface InboxRequest {
  request_id: string;
  submitted_by: string;
  submitted_at: string;
  domain: "storage";
  title: string;
  reason: string;
  approval_started: boolean;
  approved_preview_id?: string | null;
}

export interface DraftActionInput {
  path: string;
  disposition: "quarantine" | "permanent";
  action_type?: "remove_file" | "quarantine_cache_dir";
}

export type AdminStorageAction =
  | { type: "set_pagefile"; initial_mb: number; maximum_mb: number }
  | { type: "compact_vhdx"; path: string };

export type Specialist = "perf" | "env" | "network" | "apps";

export interface TrayQuickAction {
  kind: "power_overlay" | "network_profile";
  value: string;
}

export interface EnvBaselineExportResult {
  exit_code: number;
  out_dir: string;
  files: string[];
  stdout: string;
  stderr: string;
}

export interface EnvCompareResult {
  exit_code: number;
  markdown: string;
  stderr: string;
}

export interface StepEvent {
  run_id: string;
  step_id: string;
  status: string;
}

export const engine = {
  checkEnvironment: () => invoke<RuntimeHealth>("check_environment"),
  runTriage: () => invoke<EngineOutcome & { history_error: string | null }>("run_triage"),
  listTriageHistory: () => invoke<TriageRecord[]>("list_triage_history"),
  listRuns: () => invoke<IndexedRun[]>("list_runs"),
  readLegacyLog: (domain: string, id: string, name: string) => invoke<string>("read_legacy_log", { domain, id, name }),
  quarantineAction: (runId: string, itemId: string, action: "Restore" | "Purge", confirmed: boolean) =>
    invoke<EngineOutcome>("quarantine_action", { runId, itemId, action, confirmed }),
  listInbox: () => invoke<InboxRequest[]>("list_inbox_plans"),
  rejectInbox: (id: string) => invoke<void>("reject_inbox_plan", { id }),
  previewInbox: (id: string) => invoke<EngineOutcome>("preview_inbox_plan", { id }),
  closeToTray: () => invoke<boolean>("close_to_tray"),
  updateWindowSettings: (language: string, closeToTray: boolean) => invoke<void>("update_window_settings", { language, closeToTray }),
  runStorageAudit: () => invoke<EngineOutcome>("run_storage_audit"),
  auditSpecialist: (specialist: Specialist, target?: string) => invoke<EngineOutcome>("audit_specialist", { specialist, target }),
  previewSpecialistPlan: (specialist: Specialist, plan: Record<string, unknown>) =>
    invoke<EngineOutcome>("preview_specialist_plan", { specialist, plan }),
  executeSpecialistPlan: (specialist: Specialist, previewId: string, planSha256: string, confirmPermanent: boolean) =>
    invoke<EngineOutcome>("execute_specialist_plan", { specialist, previewId, planSha256, confirmPermanent }),
  querySpecialistRun: (specialist: Specialist, runId: string) =>
    invoke<EngineOutcome>("query_specialist_run", { specialist, runId }),
  undoSpecialistRun: (specialist: Specialist, runId: string) =>
    invoke<EngineOutcome>("undo_specialist_run", { specialist, runId }),
  perfPlanFromAudit: (audit: unknown) => invoke<EngineOutcome>("perf_plan_from_audit", { audit }),
  envExportBaseline: (outDir?: string, skipWinget = true) =>
    invoke<EnvBaselineExportResult>("env_export_baseline", { outDir: outDir ?? null, skipWinget }),
  envCompareSnapshots: (beforeJson: string, afterJson: string) =>
    invoke<EnvCompareResult>("env_compare_snapshots", { beforeJson, afterJson }),
  createPlanDraft: (actions: DraftActionInput[]) => invoke<string>("create_plan_draft", { actions }),
  previewPlan: (draftPath: string) => invoke<EngineOutcome>("preview_plan", { draftPath }),
  previewAdminStorage: (action: AdminStorageAction) => invoke<EngineOutcome>("preview_admin_storage", { action }),
  executePlan: (previewId: string, planSha256: string, confirmPermanent: boolean) =>
    invoke<EngineOutcome>("execute_plan", { previewId, planSha256, confirmPermanent }),
  queryRun: (runId: string) => invoke<EngineOutcome>("query_run", { runId }),
  undoRun: (runId: string) => invoke<EngineOutcome>("undo_run", { runId }),
};

export function subscribeLiveMetrics(onSample: (sample: LiveMetrics) => void) {
  const channel = new Channel(onSample);
  return invoke<void>("subscribe_live_metrics", { channel });
}

export function scanDirectory(id: string, root: string, onEvent: (event: ScanEvent) => void) {
  const channel = new Channel(onEvent);
  return invoke<boolean>("scan_directory_sizes", { id, root, channel });
}

export function cancelDirectoryScan(id: string) {
  return invoke<void>("cancel_directory_scan", { id });
}

export function subscribeSteps(handler: (event: StepEvent) => void): Promise<UnlistenFn> {
  return listen<StepEvent>("storage-step", (event) => handler(event.payload));
}

export function subscribeInbox(handler: () => void): Promise<UnlistenFn> {
  return listen<number>("inbox-changed", handler);
}

export async function subscribeTrayQuickAction(handler: (action: TrayQuickAction) => void): Promise<UnlistenFn> {
  const consume = async () => {
    const action = await invoke<TrayQuickAction | null>("take_tray_quick_action");
    if (action) handler(action);
  };
  const stop = await listen("tray-quick-action", () => { void consume().catch(console.error); });
  try {
    await consume();
    return stop;
  } catch (error) {
    stop();
    throw error;
  }
}
