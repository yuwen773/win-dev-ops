import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  Button,
  Checkbox,
  GlassSurface,
  Modal,
  ModalBody,
  ModalClose,
  ModalFooter,
  ModalHeader,
  ModalTitle,
  Progress,
  Spinner,
} from "../ui/primitives";
import {
  engine,
  subscribeSteps,
  type AdminStorageAction,
  type EngineOutcome,
  type InboxRequest,
  type Specialist,
  type StepEvent,
} from "../engine/client";
import { parsePreview, parseRun } from "../contracts/parse";
import type { Domain, PreviewAction, QuarantineItem, StoragePreview, StorageRun } from "../contracts/types";
import { formatBytes } from "../lib/format";
import { useI18n } from "../i18n/useI18n";
import type { TranslationKey } from "../i18n/dict";

export interface SpecialistDraft {
  domain: Specialist;
  plan: Record<string, unknown>;
}

export interface RecordedRunRef {
  domain: Domain;
  runId: string;
}

export interface QuarantineAction {
  runId: string;
  item: QuarantineItem;
  kind: "Purge";
}

export interface ExecutionDrawerProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onMutation?: (domain: Domain) => void;
  draftPath: string | null;
  inbox?: InboxRequest | null;
  recordedRun?: string | RecordedRunRef | null;
  adminAction?: AdminStorageAction | null;
  specialistPlan?: SpecialistDraft | null;
  quarantineAction?: QuarantineAction | null;
}

type Phase = "idle" | "previewing" | "previewed" | "executing" | "executed" | "undoing" | "querying";

interface Problem {
  message: string;
  unsupported: boolean;
}

function toProblem(cause: unknown): Problem {
  return { message: cause instanceof Error ? cause.message : String(cause), unsupported: false };
}

const SCOPE_KEYS: Record<string, TranslationKey> = { user: "drawer.scopeUser", admin: "drawer.scopeAdmin" };
const RISK_KEYS: Record<string, TranslationKey> = { reversible: "drawer.riskReversible", permanent: "drawer.riskPermanent" };
const STATUS_KEYS: Record<string, TranslationKey> = {
  READY: "drawer.statusReady",
  BLOCKED: "drawer.statusBlocked",
  SUCCEEDED: "drawer.statusSucceeded",
  FAILED: "drawer.statusFailed",
  RUNNING: "drawer.statusRunning",
  PARTIAL: "drawer.statusPartial",
  CANCELLED: "drawer.statusCancelled",
  REJECTED: "drawer.statusRejected",
  INTERRUPTED: "drawer.statusInterrupted",
  NOT_RUN: "drawer.statusNotRun",
  PREPARED: "drawer.statusPrepared",
  APPLIED: "drawer.statusApplied",
  IRREVERSIBLE_STARTED: "drawer.statusIrreversibleStarted",
  IRREVERSIBLE: "drawer.statusIrreversible",
  UNDO_PREPARED: "drawer.statusUndoPrepared",
  UNDONE: "drawer.statusUndone",
  UNDO_CONFLICT: "drawer.statusUndoConflict",
  NEEDS_ATTENTION: "drawer.statusNeedsAttention",
};
const AVAILABILITY_KEYS: Record<string, TranslationKey> = {
  full: "drawer.availabilityFull",
  partial: "drawer.availabilityPartial",
  none: "drawer.availabilityNone",
  unknown: "common.unknown",
};

function enumLabel(map: Record<string, TranslationKey>, value: string, t: (key: TranslationKey) => string, unknown: string): string {
  const key = map[value];
  return key ? t(key) : unknown;
}

export function ExecutionDrawer({
  open,
  onOpenChange,
  onMutation,
  draftPath,
  inbox,
  recordedRun,
  adminAction,
  specialistPlan,
  quarantineAction,
}: ExecutionDrawerProps) {
  const { t, language } = useI18n();
  const dateTime = new Intl.DateTimeFormat(language, { dateStyle: "medium", timeStyle: "short" });
  const formatInboxTime = (value: string) => { const d = new Date(value); return Number.isFinite(d.getTime()) ? dateTime.format(d) : value; };
  const [phase, setPhase] = useState<Phase>("idle");
  const [preview, setPreview] = useState<StoragePreview | null>(null);
  const [previewProblem, setPreviewProblem] = useState<Problem | null>(null);
  const [run, setRun] = useState<StorageRun | null>(null);
  const [runProblem, setRunProblem] = useState<Problem | null>(null);
  const [permanentConfirmed, setPermanentConfirmed] = useState(false);
  const [steps, setSteps] = useState<StepEvent[]>([]);
  const [queryRef, setQueryRef] = useState<RecordedRunRef | null>(null);
  const [quarantineResult, setQuarantineResult] = useState<{ measured_free_bytes_delta?: number | null } | null>(null);
  const request = useRef(0);

  const applyRun = useCallback((outcome: EngineOutcome) => {
    if (outcome.contract_error) {
      setRun(null);
      setRunProblem({ message: outcome.contract_error, unsupported: false });
      return;
    }
    if (outcome.document === null) {
      setRun(null);
      setRunProblem({ message: outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
      return;
    }
    const parsed = parseRun(outcome.document);
    if (!parsed.ok) {
      setRun(null);
      setRunProblem({ message: parsed.message, unsupported: parsed.kind === "unsupported_version" });
      return;
    }
    setRun(parsed.value);
    setRunProblem(null);
  }, []);

  useEffect(() => {
    if (!open) return;
    const sequence = ++request.current;
    setPreview(null);
    setPreviewProblem(null);
    setRun(null);
    setRunProblem(null);
    setPermanentConfirmed(false);
    setSteps([]);
    setQueryRef(null);
    setQuarantineResult(null);
    if (recordedRun) {
      setPhase("querying");
      const ref: RecordedRunRef = typeof recordedRun === "string"
        ? { domain: "storage", runId: recordedRun }
        : recordedRun;
      setQueryRef(ref);
      const result = ref.domain === "storage"
        ? engine.queryRun(ref.runId)
        : engine.querySpecialistRun(ref.domain, ref.runId);
      void result.then(outcome => {
        if (request.current === sequence) applyRun(outcome);
      }).catch(cause => {
        if (request.current === sequence) setRunProblem(toProblem(cause));
      }).finally(() => {
        if (request.current === sequence) setPhase("executed");
      });
    } else if (quarantineAction) {
      setPhase("previewed");
    } else if (specialistPlan || inbox || adminAction || draftPath) {
      setPhase("previewing");
      const result = specialistPlan ? engine.previewSpecialistPlan(specialistPlan.domain, specialistPlan.plan)
        : inbox ? engine.previewInbox(inbox.request_id)
        : adminAction ? engine.previewAdminStorage(adminAction)
        : engine.previewPlan(draftPath ?? "");
      void result.then(outcome => {
        if (request.current !== sequence) return;
        if (outcome.contract_error) {
          setPreviewProblem({ message: outcome.contract_error, unsupported: false });
          return;
        }
        if (outcome.document === null) {
          setPreviewProblem({ message: outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
          return;
        }
        const parsed = parsePreview(outcome.document);
        if (parsed.ok) setPreview(parsed.value);
        else setPreviewProblem({ message: parsed.message, unsupported: parsed.kind === "unsupported_version" });
      }).catch(cause => {
        if (request.current === sequence) setPreviewProblem(toProblem(cause));
      }).finally(() => {
        if (request.current === sequence) setPhase("previewed");
      });
    }
    return () => { request.current++; };
  }, [adminAction, applyRun, draftPath, inbox, open, quarantineAction, recordedRun, specialistPlan]);

  const applyQuarantine = async () => {
    if (!quarantineAction || phase !== "previewed") return;
    const { runId, item, kind } = quarantineAction;
    setPhase("executing");
    setQueryRef({ domain: "storage", runId });
    try {
      const outcome = await engine.quarantineAction(runId, item.id, kind, true);
      const action = (outcome.document as StorageRun | null)?.last_quarantine_action;
      if (!action || action.status !== "REJECTED") onMutation?.("storage");
      applyRun(outcome);
      if (outcome.exit_code !== 0 || action?.status !== "SUCCEEDED") {
        setRunProblem({ message: action?.reason_code ?? outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
      } else {
        setQuarantineResult(action);
      }
    } catch (cause) {
      onMutation?.("storage");
      setRunProblem(toProblem(cause));
    } finally {
      setPhase("executed");
    }
  };

  const execute = useCallback(async () => {
    if (!preview) return;
    setPhase("executing");
    setSteps([]);
    let stop: (() => void) | undefined;
    let submitted = false;
    try {
      stop = await subscribeSteps(event => {
        if (event.run_id === preview.preview_id) setSteps(current => [...current, event]);
      });
      setQueryRef({ domain: preview.domain, runId: preview.preview_id });
      submitted = true;
      const outcome = preview.domain === "storage"
        ? await engine.executePlan(preview.preview_id, preview.plan_sha256, permanentConfirmed)
        : await engine.executeSpecialistPlan(preview.domain, preview.preview_id, preview.plan_sha256, permanentConfirmed);
      applyRun(outcome);
      const result = parseRun(outcome.document);
      if (!result.ok || !["REJECTED", "CANCELLED"].includes(result.value.status)) onMutation?.(preview.domain);
    } catch (cause) {
      if (submitted) onMutation?.(preview.domain);
      setRun(null);
      setRunProblem(toProblem(cause));
    } finally { stop?.(); }
    setPhase("executed");
  }, [applyRun, onMutation, permanentConfirmed, preview]);

  const undo = useCallback(async () => {
    if (!run) return;
    setPhase("undoing");
    try {
      const outcome = run.domain === "storage"
        ? await engine.undoRun(run.run_id)
        : await engine.undoSpecialistRun(run.domain, run.run_id);
      applyRun(outcome);
      onMutation?.(run.domain);
    } catch (cause) {
      onMutation?.(run.domain);
      setRunProblem(toProblem(cause));
    }
    setPhase("executed");
  }, [applyRun, onMutation, run]);

  const query = useCallback(async () => {
    if (!queryRef) return;
    setPhase("querying");
    try {
      const outcome = queryRef.domain === "storage"
        ? await engine.queryRun(queryRef.runId)
        : await engine.querySpecialistRun(queryRef.domain, queryRef.runId);
      applyRun(outcome);
    } catch (cause) {
      setRunProblem(toProblem(cause));
    }
    setPhase("executed");
  }, [applyRun, queryRef]);

  const needsPermanentConfirmation = useMemo(
    () => preview?.actions.some((action) => action.requires_permanent_confirmation) ?? false,
    [preview],
  );
  const canExecute =
    phase === "previewed" &&
    preview !== null &&
    preview.approvable &&
    (!needsPermanentConfirmation || permanentConfirmed);
  const canUndo =
    phase === "executed" &&
    run !== null &&
    run.observation !== "ACTIVE" &&
    run.observation !== "NEEDS_VERIFICATION" &&
    run.undo_status !== "SUCCEEDED" &&
    (run.rollback.availability === "full" || run.rollback.availability === "partial");
  const totalSteps = preview?.actions.length ?? 0;
  const seenSteps = new Set(steps.map((step) => step.step_id)).size;
  const undoLabel = phase === "undoing" ? t("drawer.undoing") : t("drawer.undo");

  return (
    <Modal open={open} onOpenChange={onOpenChange} dismissible={false} closeButton={false} size="md">
      <ModalHeader>
        <ModalTitle>{t(quarantineAction ? "vault.confirmPurge" : "drawer.title")}</ModalTitle>
        {phase !== "executing" && phase !== "undoing" && <ModalClose />}
      </ModalHeader>
      <ModalBody>
        <div className="flex flex-col gap-4">
          {inbox && <p className="text-xs">{t("inbox.source", { name: inbox.submitted_by, time: formatInboxTime(inbox.submitted_at) })}</p>}
          {preview?.approvable && preview.actions.some(action => action.scope === "admin") && <p className="text-xs">{t("storage.adminUac")}</p>}
          {(phase === "previewing" || phase === "querying") && <Spinner aria-label={t(phase === "querying" ? "drawer.querying" : "drawer.previewing")} />}
          {previewProblem && (
            <p role="alert" className="text-sm text-[var(--wdo-status-red)]">
              {previewProblem.unsupported ? t("common.unsupportedVersion") : t("drawer.previewFailed")}
              {" — "}
              {previewProblem.message}
            </p>
          )}
          {preview && (
            <>
              <p className="text-sm">
                {preview.approvable ? t("drawer.approvable") : t("drawer.blocked")}
                {preview.reason_code && ` · ${t("drawer.reason", { code: preview.reason_code })}`}
              </p>
              <ActionTable actions={preview.actions} />
              {phase === "executing" && (
                <div className="flex flex-col gap-2">
                  <span className="text-xs">{t("drawer.stepProgress")}</span>
                  <Progress value={seenSteps} max={Math.max(totalSteps, 1)} />
                  <ul className="text-xs">
                    {steps.map((step) => (
                      <li key={`${step.step_id}-${step.status}`}>
                        {step.step_id} · {step.status}
                      </li>
                    ))}
                  </ul>
                </div>
              )}
              {needsPermanentConfirmation && (
                <label className="flex items-center gap-2 text-sm">
                  <Checkbox
                    checked={permanentConfirmed}
                    onCheckedChange={setPermanentConfirmed}
                    disabled={phase !== "previewed"}
                  />
                  {t("drawer.permanentConfirm")}
                </label>
              )}
            </>
          )}
          {run && <RunView run={run} />}
          {quarantineAction && <p className="break-all text-sm">{quarantineAction.item.original_path}</p>}
          {quarantineResult && <p role="status" className="text-sm">{t("vault.diskDelta")} · {quarantineResult.measured_free_bytes_delta == null
            ? t("common.unknown") : `${quarantineResult.measured_free_bytes_delta < 0 ? "−" : "+"}${formatBytes(Math.abs(quarantineResult.measured_free_bytes_delta), t("common.unknown"))}`}</p>}
          {runProblem && (
            <p role="alert" className="text-sm text-[var(--wdo-status-red)]">
              {runProblem.unsupported ? t("drawer.viewOnly") : t("drawer.executeRejected")}
              {" — "}
              {runProblem.message}
            </p>
          )}
        </div>
      </ModalBody>
      <ModalFooter>
        {queryRef && (
          <Button onClick={query} disabled={phase !== "executed"}>
            {phase === "querying" ? t("drawer.querying") : t("drawer.query")}
          </Button>
        )}
        {canUndo && !quarantineAction && (
          <Button onClick={undo}>
            {undoLabel}
          </Button>
        )}
        {preview && (
          <Button
            variant="filled"
            destructive={needsPermanentConfirmation}
            onClick={execute}
            disabled={!canExecute}
            loading={phase === "executing"}
          >
            {phase === "executing" ? t("drawer.executing") : t("drawer.execute")}
          </Button>
        )}
        {quarantineAction && phase !== "executed" && (
          <Button variant="filled" destructive onClick={applyQuarantine}
            disabled={phase !== "previewed"} loading={phase === "executing"}>
            {t("vault.purge")}
          </Button>
        )}
      </ModalFooter>
    </Modal>
  );
}

function ActionTable({ actions }: { actions: PreviewAction[] }) {
  const { t } = useI18n();
  const unknown = t("common.unknown");
  return (
    <GlassSurface variant="regular" className="p-3">
      <table className="w-full text-left text-xs">
        <thead>
          <tr>
            <th className="py-1">{t("drawer.step")}</th>
            <th className="py-1">{t("drawer.target")}</th>
            <th className="py-1">{t("drawer.before")}</th>
            <th className="py-1">{t("drawer.after")}</th>
            <th className="py-1">{t("drawer.scope")}</th>
            <th className="py-1">{t("drawer.risk")}</th>
            <th className="py-1">{t("drawer.preconditions")}</th>
            <th className="py-1">{t("drawer.status")}</th>
          </tr>
        </thead>
        <tbody>
          {actions.map((action) => (
            <tr key={action.step_id} className="border-t border-white/10">
              <td className="py-1">{action.step_id}</td>
              <td className="py-1 break-all">{action.target}</td>
              <td className="py-1">
                {action.before.pagefile?.automatic ? t("storage.pageAuto")
                  : Array.isArray(action.before.pagefile?.settings) && action.before.pagefile.settings.length > 0
                    ? action.before.pagefile.settings.map(setting => `${setting.path} · ${setting.initial_mb}–${setting.maximum_mb} MB`).join("; ")
                    : action.before.state}
                {action.before.size_bytes === undefined ? "" : ` · ${formatBytes(action.before.size_bytes, unknown)}`}
              </td>
              <td className="py-1">
                {action.type === "compact_vhdx" ? t("storage.vhdx")
                  : action.after.pending_reboot ? `${action.after.initial_mb}–${action.after.maximum_mb} MB · ${t("storage.pendingReboot")}`
                    : action.after.state}
              </td>
              <td className="py-1">{enumLabel(SCOPE_KEYS, action.scope, t, unknown)}</td>
              <td className="py-1">
                {enumLabel(RISK_KEYS, action.risk, t, unknown)} · {action.reversible ? t("drawer.reversible") : t("drawer.irreversible")}
              </td>
              <td className="py-1">
                {action.preconditions
                  .map((condition) => `${condition.code}:${condition.passed ? t("common.yes") : t("common.no")}`)
                  .join(" ") || t("common.none")}
              </td>
              <td className="py-1">
                {enumLabel(STATUS_KEYS, action.status, t, unknown)}
                {action.reason_code && ` · ${action.reason_code}`}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </GlassSurface>
  );
}

function RunView({ run }: { run: StorageRun }) {
  const { t } = useI18n();
  const unknown = t("common.unknown");
  return (
    <GlassSurface variant="regular" className="flex flex-col gap-2 p-3">
      <p className="text-sm">
        {t("drawer.runStatus")}: {run.observation === "NEEDS_VERIFICATION" ? t("drawer.runUnverified") : enumLabel(STATUS_KEYS, run.status, t, unknown)}
        {run.reason_code && ` · ${run.reason_code}`}
      </p>
      <p className="text-xs">
        {t("drawer.phases")}: {run.phases.map((phase) => `${enumLabel(SCOPE_KEYS, phase.scope, t, unknown)}=${enumLabel(STATUS_KEYS, phase.status, t, unknown)}`).join(" ")}
      </p>
      <p className="text-xs">
        {t("drawer.rollback")}: {enumLabel(AVAILABILITY_KEYS, run.rollback.availability, t, unknown)}
      </p>
      {run.undo_status && (
        <p className="text-xs">
          {t("drawer.undoStatus")}: {enumLabel(STATUS_KEYS, run.undo_status, t, unknown)}
        </p>
      )}
      <table className="w-full text-left text-xs">
        <thead>
          <tr>
            <th className="py-1">{t("drawer.step")}</th>
            <th className="py-1">{t("drawer.status")}</th>
            <th className="py-1">{t("drawer.reversible")}</th>
            <th className="py-1">{t("drawer.target")}</th>
          </tr>
        </thead>
        <tbody>
          {run.steps.map((step) => (
            <tr key={step.step_id} className="border-t border-white/10">
              <td className="py-1">{step.step_id}</td>
              <td className="py-1">
                {enumLabel(STATUS_KEYS, step.status, t, unknown)}
                {step.undo_reason_code && ` · ${step.undo_reason_code}`}
                {step.pending_reboot && ` · ${t("storage.pendingReboot")}`}
              </td>
              <td className="py-1">{step.reversible ? t("common.yes") : t("common.no")}</td>
              <td className="py-1 break-all">{step.target ?? unknown}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <p className="text-xs">
        {t("drawer.quarantinedBytes")}: {formatBytes(run.summary.quarantined_bytes, unknown)}
        {" · "}
        {t("drawer.purgedBytes")}: {formatBytes(run.summary.purged_item_bytes, unknown)}
      </p>
      {run.quarantine_items.length > 0 && (
        <ul className="text-xs">
          {run.quarantine_items.map((item) => (
            <li key={item.id} className="break-all">
              {enumLabel(STATUS_KEYS, item.state, t, unknown)} · {formatBytes(item.size_bytes, unknown)} · {item.quarantine_path}
            </li>
          ))}
        </ul>
      )}
    </GlassSurface>
  );
}
