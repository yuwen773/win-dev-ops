import { invoke } from "@tauri-apps/api/core";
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
  runTriage: () => invoke<EngineOutcome>("run_triage"),
  runStorageAudit: () => invoke<EngineOutcome>("run_storage_audit"),
  createPlanDraft: (actions: DraftActionInput[]) => invoke<string>("create_plan_draft", { actions }),
  previewPlan: (draftPath: string) => invoke<EngineOutcome>("preview_plan", { draftPath }),
  executePlan: (previewId: string, planSha256: string, confirmPermanent: boolean) =>
    invoke<EngineOutcome>("execute_plan", { previewId, planSha256, confirmPermanent }),
  queryRun: (runId: string) => invoke<EngineOutcome>("query_run", { runId }),
  undoRun: (runId: string) => invoke<EngineOutcome>("undo_run", { runId }),
};

export function subscribeSteps(handler: (event: StepEvent) => void): Promise<UnlistenFn> {
  return listen<StepEvent>("storage-step", (event) => handler(event.payload));
}
