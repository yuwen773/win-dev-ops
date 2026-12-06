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

export interface DraftActionInput {
  path: string;
  disposition: "quarantine" | "permanent";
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
  runStorageAudit: () => invoke<EngineOutcome>("run_storage_audit"),
  createPlanDraft: (actions: DraftActionInput[]) => invoke<string>("create_plan_draft", { actions }),
  previewPlan: (draftPath: string) => invoke<EngineOutcome>("preview_plan", { draftPath }),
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
