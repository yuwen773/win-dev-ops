import { useCallback, useEffect, useState } from "react";
import { parseRun } from "../contracts/parse";
import type { Domain } from "../contracts/types";
import { ExecutionDrawer, type QuarantineAction, type RecordedRunRef } from "../execution-drawer/ExecutionDrawer";
import { engine, type IndexedRun } from "../engine/client";
import { useI18n } from "../i18n/useI18n";
import { formatBytes } from "../lib/format";
import { Button, GlassSurface, Modal, ModalBody, ModalFooter, ModalHeader, ModalTitle } from "../ui/primitives";

interface VaultProps {
  quarantine: boolean;
  openRun: (ref: RecordedRunRef) => void;
  revision: number;
  onMutation: () => void;
}

export function TimeMachineVault({ quarantine, openRun, revision, onMutation }: VaultProps) {
  const { t, language } = useI18n();
  const [runs, setRuns] = useState<IndexedRun[]>([]);
  const [problem, setProblem] = useState<string | null>(null);
  const [log, setLog] = useState<{ name: string; text: string } | null>(null);
  const [action, setAction] = useState<QuarantineAction | null>(null);

  const refresh = useCallback(async () => {
    try {
      setRuns(await engine.listRuns());
      setProblem(null);
    } catch (error) {
      setProblem(String(error));
    }
  }, []);

  useEffect(() => { void refresh(); }, [refresh, revision]);

  const openLog = async (run: IndexedRun, name: string) => {
    try {
      setLog({ name, text: await engine.readLegacyLog(run.domain, run.id, name) });
      setProblem(null);
    } catch (error) { setProblem(String(error)); }
  };

  const storageRuns = runs.flatMap(run => {
    const parsed = parseRun(run.manifest);
    return run.domain === "storage" && parsed.ok ? [parsed.value] : [];
  });
  const entries = storageRuns.flatMap(run => run.quarantine_items.map(item => ({ runId: run.run_id, item })));
  const heldBytes = entries.reduce((sum, entry) => {
    if (entry.item.state === "held") return sum + entry.item.size_bytes;
    if (entry.item.state === "purge_interrupted") {
      return sum + (entry.item.residual_size_bytes ?? entry.item.size_bytes);
    }
    return sum;
  }, 0);
  const purgedBytes = entries.reduce((sum, entry) => {
    if (entry.item.state === "purged") return sum + (entry.item.purged_bytes ?? entry.item.size_bytes);
    if (entry.item.state === "purge_interrupted") return sum + (entry.item.purged_bytes ?? 0);
    return sum;
  }, 0);
  const visibleEntries = entries.filter(entry => entry.item.state === "held" || entry.item.state === "purge_interrupted");
  const date = new Intl.DateTimeFormat(language, { dateStyle: "medium", timeStyle: "short" });
  const displayTime = (value: string) => Number.isFinite(Date.parse(value)) ? date.format(new Date(value)) : value;
  const unknown = t("common.unknown");

  return (
    <section className="mx-auto flex w-full max-w-[1440px] flex-col gap-5 px-6 py-6 lg:px-8">
      <div className="flex items-center justify-between gap-3">
        <h1 className="text-lg font-semibold">{t(quarantine ? "nav.quarantine" : "nav.timeMachine")}</h1>
        <Button size="sm" onClick={() => void refresh()}>{t("history.refresh")}</Button>
      </div>
      {problem && <p role="alert" className="break-all text-sm">{problem}</p>}
      {quarantine ? (
        <>
          <div className="flex flex-wrap gap-3 text-sm">
            <span>{t("drawer.quarantinedBytes")} · {formatBytes(heldBytes, unknown)}</span>
            <span>{t("drawer.purgedBytes")} · {formatBytes(purgedBytes, unknown)}</span>
          </div>
          {visibleEntries.length === 0 && <p className="text-sm">{t("vault.empty")}</p>}
          {visibleEntries.map(({ runId, item }) => (
            <GlassSurface key={`${runId}-${item.id}`} variant="regular" className="wdo-card flex flex-col gap-2 p-4">
              <p className="break-all text-sm font-medium">{item.original_path}</p>
              <p className="text-xs">{formatBytes(item.size_bytes, unknown)} · {Date.parse(item.eligible_for_purge_at) <= Date.now()
                ? t("vault.eligible") : t("vault.availableAt", { time: displayTime(item.eligible_for_purge_at) })}</p>
              {item.state === "purge_interrupted" && (
                <p role="alert" className="text-xs text-[var(--wdo-status-red)]">
                  {language === "zh-CN" ? "清除已中断。请核对隔离目录及剩余文件。" : "Purge interrupted. Check the quarantine directory and remaining files."}
                  {" "}{item.quarantine_path}
                </p>
              )}
              <div className="flex flex-wrap gap-2">
                {item.state === "held" && (
                  <Button size="sm" onClick={() => openRun({ domain: "storage", runId })}>{t("drawer.undo")}</Button>
                )}
                <Button size="sm" onClick={() => setAction({ runId, item, kind: "Purge" })}>{t("vault.purge")}</Button>
              </div>
            </GlassSurface>
          ))}
        </>
      ) : (
        <>
          {runs.length === 0 && <p className="text-sm">{t("history.empty")}</p>}
          {runs.map(run => {
            const parsed = parseRun(run.manifest);
            const domainLabel =
              run.domain === "perf" ? "nav.performance"
                : run.domain === "env" ? "nav.environment"
                  : run.domain === "network" ? "nav.network"
                    : run.domain === "apps" ? "nav.apps"
                      : "nav.storage";
            return (
              <GlassSurface key={`${run.domain}-${run.id}`} variant="regular" className="wdo-card flex flex-wrap items-center justify-between gap-3 p-4">
                <div className="min-w-0">
                  <h2 className="text-sm font-semibold">{t(domainLabel)}</h2>
                  <p className="break-all text-xs">{displayTime(run.recorded_at)} · {run.id}</p>
                  <p className="text-xs text-[var(--lg-muted)]">{parsed.ok ? `${parsed.value.status} · ${parsed.value.rollback.availability}` : t(run.approval_only ? "drawer.runUnverified" : "history.readOnly")}</p>
                </div>
                <div className="flex flex-wrap gap-2">
                  {(parsed.ok || run.approval_only) && <Button size="sm" onClick={() => openRun({ domain: run.domain as Domain, runId: run.id })}>{t("history.details")}</Button>}
                  {!parsed.ok && run.manifest != null && <Button size="sm" onClick={() => setLog({ name: run.id, text: JSON.stringify(run.manifest, null, 2) })}>{t("history.details")}</Button>}
                  {run.logs.map(name => <Button key={name} size="sm" onClick={() => void openLog(run, name)}>{name}</Button>)}
                </div>
              </GlassSurface>
            );
          })}
        </>
      )}
      <Modal open={log !== null} onOpenChange={opened => { if (!opened) setLog(null); }}>
        <ModalHeader><ModalTitle>{log?.name}</ModalTitle></ModalHeader>
        <ModalBody><pre className="max-h-96 overflow-auto whitespace-pre-wrap break-all text-xs">{log?.text}</pre></ModalBody>
        <ModalFooter><Button onClick={() => setLog(null)}>{t("history.close")}</Button></ModalFooter>
      </Modal>
      {action && <ExecutionDrawer open draftPath={null} quarantineAction={action}
        onOpenChange={opened => { if (!opened) setAction(null); }} onMutation={onMutation} />}
    </section>
  );
}
