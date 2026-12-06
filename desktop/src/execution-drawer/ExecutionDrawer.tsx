import { useCallback, useEffect, useMemo, useState } from "react";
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
import { engine, subscribeSteps, type EngineOutcome, type StepEvent } from "../engine/client";
import { parsePreview, parseRun } from "../contracts/parse";
import type { PreviewAction, StoragePreview, StorageRun } from "../contracts/types";
import { formatBytes } from "../lib/format";
import { useI18n } from "../i18n/useI18n";

export interface ExecutionDrawerProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  draftPath: string | null;
}

type Phase = "idle" | "previewing" | "previewed" | "executing" | "executed" | "undoing" | "querying";

interface Problem {
  message: string;
  unsupported: boolean;
}

function toProblem(cause: unknown): Problem {
  return { message: cause instanceof Error ? cause.message : String(cause), unsupported: false };
}

export function ExecutionDrawer({ open, onOpenChange, draftPath }: ExecutionDrawerProps) {
  const { t } = useI18n();
  const [phase, setPhase] = useState<Phase>("idle");
  const [preview, setPreview] = useState<StoragePreview | null>(null);
  const [previewProblem, setPreviewProblem] = useState<Problem | null>(null);
  const [run, setRun] = useState<StorageRun | null>(null);
  const [runProblem, setRunProblem] = useState<Problem | null>(null);
  const [permanentConfirmed, setPermanentConfirmed] = useState(false);
  const [steps, setSteps] = useState<StepEvent[]>([]);

  const applyRun = useCallback((outcome: EngineOutcome) => {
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

  const loadPreview = useCallback(async (path: string) => {
    setPhase("previewing");
    setPreview(null);
    setPreviewProblem(null);
    setRun(null);
    setRunProblem(null);
    setPermanentConfirmed(false);
    setSteps([]);
    try {
      const outcome = await engine.previewPlan(path);
      if (outcome.document === null) {
        setPreviewProblem({ message: outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
        setPhase("previewed");
        return;
      }
      const parsed = parsePreview(outcome.document);
      if (!parsed.ok) {
        setPreviewProblem({ message: parsed.message, unsupported: parsed.kind === "unsupported_version" });
        setPhase("previewed");
        return;
      }
      setPreview(parsed.value);
    } catch (cause) {
      setPreviewProblem(toProblem(cause));
    }
    setPhase("previewed");
  }, []);

  useEffect(() => {
    if (!open || !draftPath) return;
    void loadPreview(draftPath);
  }, [open, draftPath, loadPreview]);

  useEffect(() => {
    if (phase !== "executing") return;
    let unlisten: (() => void) | undefined;
    let cancelled = false;
    void subscribeSteps((event) => {
      setSteps((current) => [...current, event]);
    }).then((stop) => {
      if (cancelled) stop();
      else unlisten = stop;
    });
    return () => {
      cancelled = true;
      unlisten?.();
    };
  }, [phase]);

  const execute = useCallback(async () => {
    if (!preview) return;
    setPhase("executing");
    setSteps([]);
    try {
      applyRun(await engine.executePlan(preview.preview_id, preview.plan_sha256, permanentConfirmed));
    } catch (cause) {
      setRun(null);
      setRunProblem(toProblem(cause));
    }
    setPhase("executed");
  }, [applyRun, permanentConfirmed, preview]);

  const undo = useCallback(async () => {
    if (!run) return;
    setPhase("undoing");
    try {
      applyRun(await engine.undoRun(run.run_id));
    } catch (cause) {
      setRunProblem(toProblem(cause));
    }
    setPhase("executed");
  }, [applyRun, run]);

  const query = useCallback(async () => {
    if (!run) return;
    setPhase("querying");
    try {
      applyRun(await engine.queryRun(run.run_id));
    } catch (cause) {
      setRunProblem(toProblem(cause));
    }
    setPhase("executed");
  }, [applyRun, run]);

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
    run.undo_status === undefined &&
    run.rollback.availability !== "none";
  const totalSteps = preview?.actions.length ?? 0;
  const seenSteps = new Set(steps.map((step) => step.step_id)).size;
  const undoLabel = phase === "undoing" ? t("drawer.undoing") : t("drawer.undo");

  return (
    <Modal open={open} onOpenChange={onOpenChange} dismissible={false} closeButton={false} size="md">
      <ModalHeader>
        <ModalTitle>{t("drawer.title")}</ModalTitle>
        <ModalClose />
      </ModalHeader>
      <ModalBody>
        <div className="flex flex-col gap-4">
          {phase === "previewing" && <Spinner aria-label={t("drawer.previewing")} />}
          {previewProblem && (
            <p className="text-sm">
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
          {runProblem && (
            <p className="text-sm">
              {runProblem.unsupported ? t("drawer.viewOnly") : t("drawer.executeRejected")}
              {" — "}
              {runProblem.message}
            </p>
          )}
        </div>
      </ModalBody>
      <ModalFooter>
        {run && (
          <Button onClick={query} disabled={phase !== "executed"}>
            {phase === "querying" ? t("drawer.querying") : t("drawer.query")}
          </Button>
        )}
        {canUndo && (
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
                {action.before.state}
                {action.before.size_bytes === undefined ? "" : ` · ${formatBytes(action.before.size_bytes, unknown)}`}
              </td>
              <td className="py-1">{action.after.state}</td>
              <td className="py-1">{action.scope}</td>
              <td className="py-1">
                {action.risk} · {action.reversible ? t("drawer.reversible") : t("drawer.irreversible")}
              </td>
              <td className="py-1">
                {action.preconditions
                  .map((condition) => `${condition.code}:${condition.passed ? t("common.yes") : t("common.no")}`)
                  .join(" ") || t("common.none")}
              </td>
              <td className="py-1">
                {action.status}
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
        {t("drawer.runStatus")}: {run.status}
        {run.reason_code && ` · ${run.reason_code}`}
      </p>
      <p className="text-xs">
        {t("drawer.phases")}: {run.phases.map((phase) => `${phase.scope}=${phase.status}`).join(" ")}
      </p>
      <p className="text-xs">
        {t("drawer.rollback")}: {run.rollback.availability}
      </p>
      {run.undo_status && (
        <p className="text-xs">
          {t("drawer.undoStatus")}: {run.undo_status}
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
                {step.status}
                {step.undo_reason_code && ` · ${step.undo_reason_code}`}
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
              {item.state} · {formatBytes(item.size_bytes, unknown)} · {item.quarantine_path}
            </li>
          ))}
        </ul>
      )}
    </GlassSurface>
  );
}
