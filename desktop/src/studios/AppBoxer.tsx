import { useCallback, useEffect, useRef, useState } from "react";
import { RefreshCw } from "lucide-react";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import { Button, Checkbox, GlassSurface, Input, Spinner } from "../ui/primitives";
import { engine } from "../engine/client";
import { parseAppAudit } from "../contracts/parse";
import type { SpecialistDraft } from "../execution-drawer/ExecutionDrawer";
import { formatFriendlyTime } from "../copy/triage";
import { useI18n } from "../i18n/useI18n";
import { useAuditCache } from "./AuditCacheContext";

interface AppBoxerProps {
  onPreviewPlan: (draft: SpecialistDraft) => void;
}

export function AppBoxer({ onPreviewPlan }: AppBoxerProps) {
  const { t, language } = useI18n();
  const { apps: cached, revisions, setAppsAudit } = useAuditCache();
  const audit = cached?.data ?? null;
  const stale = Boolean(cached && cached.revision < (revisions.apps ?? 0));

  const [targetPath, setTargetPath] = useState(() => cached?.targetPath ?? "");
  const [destDir, setDestDir] = useState(() =>
    cached ? `${cached.data.SourceDir}\\${cached.data.Keyword || "BoxedApp"}` : "",
  );
  const [appName, setAppName] = useState(() => cached?.data.Keyword || "");
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [dropActive, setDropActive] = useState(false);
  const [moveFiles, setMoveFiles] = useState<Record<string, boolean>>(() => {
    const next: Record<string, boolean> = {};
    for (const f of cached?.data.AttributedFiles ?? []) next[f.Name] = true;
    return next;
  });
  const [moveDirs, setMoveDirs] = useState<Record<string, boolean>>(() => {
    const next: Record<string, boolean> = {};
    for (const d of cached?.data.AttributedDirs ?? []) next[d.Name] = true;
    return next;
  });

  const auditRequest = useRef(0);
  const runAudit = useCallback(async (overridePath?: string) => {
    const chosen = (overridePath ?? targetPath).trim();
    if (!chosen) return;
    const request = ++auditRequest.current;
    setBusy(true);
    setProblem(null);
    try {
      const outcome = await engine.auditSpecialist("apps", chosen);
      if (outcome.contract_error) throw new Error(outcome.contract_error);
      if (outcome.exit_code !== 0 || !outcome.document) {
        throw new Error(outcome.message ?? `exit ${outcome.exit_code}`);
      }
      const parsedDoc = parseAppAudit(outcome.document);
      if (!parsedDoc.ok) throw new Error(parsedDoc.message);
      if (request !== auditRequest.current) return;
      const doc = parsedDoc.value;
      setAppsAudit(doc, chosen);
      setAppName(doc.Keyword || "BoxedApp");
      setDestDir(`${doc.SourceDir}\\${doc.Keyword || "BoxedApp"}`);
      const nextFiles: Record<string, boolean> = {};
      for (const f of doc.AttributedFiles ?? []) nextFiles[f.Name] = true;
      const nextDirs: Record<string, boolean> = {};
      for (const d of doc.AttributedDirs ?? []) nextDirs[d.Name] = true;
      setMoveFiles(nextFiles);
      setMoveDirs(nextDirs);
    } catch (cause) {
      if (request !== auditRequest.current) return;
      setProblem(cause instanceof Error ? cause.message : String(cause));
    } finally {
      if (request === auditRequest.current) setBusy(false);
    }
  }, [setAppsAudit, targetPath]);

  useEffect(() => {
    let active = true;
    let unlisten: (() => void) | undefined;
    try {
      void getCurrentWebview()
        .onDragDropEvent((event) => {
          if (!active) return;
          if (event.payload.type === "over") {
            setDropActive(true);
          } else if (event.payload.type === "drop") {
            setDropActive(false);
            const first = event.payload.paths[0];
            if (first) {
              setTargetPath(first);
              void runAudit(first);
            }
          } else {
            setDropActive(false);
          }
        })
        .then((stop) => {
          if (active) unlisten = stop;
          else stop();
        })
        .catch(() => {});
    } catch {
      // Non-Tauri environment (Vitest / browser preview)
    }
    return () => {
      active = false;
      unlisten?.();
    };
  }, [runAudit]);

  const isTier3 = audit?.Tier?.startsWith("Tier 3") ?? false;
  const selectedFileNames = Object.entries(moveFiles).filter(([, v]) => v).map(([k]) => k);
  const selectedDirNames = Object.entries(moveDirs).filter(([, v]) => v).map(([k]) => k);
  const protectedNames = (audit?.ProtectedNeighbors ?? [])
    .map((n) => n.Name);

  return (
    <section className="mx-auto flex w-full max-w-[1440px] flex-col gap-5 px-6 py-6 lg:px-8">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-lg font-semibold">{t("apps.title")}</h1>
          <p className="text-xs text-[var(--lg-muted)]">{t("apps.description")}</p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          {cached && (
            <span className="text-xs text-[var(--lg-muted)] tabular-nums">
              {formatFriendlyTime(cached.cachedAt, language)}
            </span>
          )}
          {stale && (
            <span className="wdo-badge-yellow inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-[11px]">
              <RefreshCw size={11} />
              {t("common.staleRefresh")}
            </span>
          )}
        </div>
      </div>

      <GlassSurface
        variant="regular"
        className={`wdo-card flex flex-col gap-3 p-4 ${dropActive ? "ring-2 ring-cyan-400" : ""}`}
      >
        <p className="text-xs text-[var(--lg-muted)]">{t("apps.dropHint")}</p>
        <div className="flex flex-wrap gap-2">
          <div className="min-w-[260px] flex-1">
            <Input
              value={targetPath}
              onValueChange={setTargetPath}
              placeholder={t("apps.targetPath")}
              aria-label={t("apps.targetPath")}
            />
          </div>
          <Button size="sm" variant="filled" onClick={() => void runAudit()} disabled={busy || !targetPath.trim()}>
            {busy ? t("common.running") : t("apps.runAudit")}
          </Button>
        </div>
      </GlassSurface>

      {busy && <Spinner aria-label={t("common.running")} />}
      {problem && <p role="alert" className="text-sm text-[var(--wdo-status-red)]">{problem}</p>}

      {audit && (
        <>
          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <strong className={`rounded-full px-2.5 py-0.5 text-xs font-semibold ${isTier3 ? "wdo-badge-red" : "wdo-badge-green"}`}>
                {audit.Tier}
              </strong>
              <span className="text-xs text-[var(--lg-muted)]">
                {t("apps.flatInstall")}={String(audit.IsFlatInstall)} · {t("apps.sourceLabel")}={audit.SourceDir}
              </span>
            </div>
            <p className="text-xs">{audit.TierReason}</p>
            <div className="grid grid-cols-2 gap-2 text-xs md:grid-cols-4">
              <span>{t("apps.uninstallCount", { count: audit.UninstallEntries.length })}</span>
              <span>{t("apps.hkcuClassesCount", { count: audit.HkcuClasses.length })}</span>
              <span>{t("apps.shortcutsCount", { count: audit.Shortcuts.length })}</span>
              <span>{t("apps.sparseAppxCount", { count: audit.SparseAppx.length })}</span>
              <span>{t("apps.firewallCount", { count: audit.FirewallRules.length })}</span>
              <span>{t("apps.servicesCount", { count: audit.Services.length })}</span>
              <span>{t("apps.tasksCount", { count: audit.ScheduledTasks.length })}</span>
              <span>{t("apps.locksCount", { count: audit.HandleLockers.length })}</span>
            </div>
          </GlassSurface>

          <div className="grid gap-4 md:grid-cols-2">
            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
              <h2 className="text-sm font-semibold">{t("apps.signalsTitle")}</h2>
              <div className="max-h-56 overflow-y-auto text-xs">
                <p className="mb-1.5 font-semibold">
                  {t("apps.attributedTitle", { files: audit.AttributedFiles.length, dirs: audit.AttributedDirs.length })}
                </p>
                {[...audit.AttributedFiles, ...audit.AttributedDirs].map((item) => (
                  <label key={`${item.Type}-${item.Name}`} className="flex items-center justify-between gap-2 py-1">
                    <span className="flex items-center gap-2">
                      <Checkbox
                        checked={item.Type === "Dir" ? Boolean(moveDirs[item.Name]) : Boolean(moveFiles[item.Name])}
                        onCheckedChange={(checked) => {
                          if (item.Type === "Dir") setMoveDirs((p) => ({ ...p, [item.Name]: checked }));
                          else setMoveFiles((p) => ({ ...p, [item.Name]: checked }));
                        }}
                      />
                      <span className="font-mono">{item.Name}</span>
                    </span>
                    <span className="text-[11px] text-[var(--lg-muted)]">{item.Score} · {item.Reasons}</span>
                  </label>
                ))}
                <p className="mb-1.5 mt-3 font-semibold text-[var(--lg-muted)]">
                  {t("apps.protectedNeighborsTitle", { count: audit.ProtectedNeighbors.length })}
                </p>
                {audit.ProtectedNeighbors.map((item) => (
                  <div key={`n-${item.Type}-${item.Name}`} className="flex items-center justify-between gap-2 py-1">
                    <span className="font-mono">{item.Name} ({item.Type})</span>
                    <span className="text-[11px] text-[var(--lg-muted)]">{t("apps.protectedWord")}</span>
                  </div>
                ))}
              </div>
            </GlassSurface>

            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
              <h2 className="text-sm font-semibold">{t("apps.lockersTitle")}</h2>
              {audit.RunningProcesses.length === 0 && audit.HandleLockers.length === 0 ? (
                <p className="wdo-badge-green inline-flex w-fit rounded-full px-2.5 py-0.5 text-xs">{t("apps.noLocks")}</p>
              ) : (
                <ul className="flex flex-col gap-1 text-xs text-[var(--wdo-status-red)]">
                  {audit.RunningProcesses.map((p) => (
                    <li key={p.ProcessId} className="font-mono">{p.Name} (PID {p.ProcessId})</li>
                  ))}
                  {audit.HandleLockers.map((l) => (
                    <li key={l} className="font-mono">{l}</li>
                  ))}
                </ul>
              )}
              <div className="flex flex-col gap-2">
                <Input
                  value={appName}
                  onValueChange={setAppName}
                  placeholder={t("apps.appName")}
                  aria-label={t("apps.appName")}
                />
                <Input
                  value={destDir}
                  onValueChange={setDestDir}
                  placeholder={t("apps.destDir")}
                  aria-label={t("apps.destDir")}
                />
                <Button
                  size="sm"
                  variant="filled"
                  disabled={
                    isTier3 ||
                    !appName.trim() ||
                    !destDir.trim() ||
                    selectedFileNames.length + selectedDirNames.length === 0
                  }
                  onClick={() =>
                    onPreviewPlan({
                      domain: "apps",
                      plan: {
                        name: appName.trim(),
                        sourceRoot: audit.SourceDir,
                        targetDir: destDir.trim(),
                        moveFiles: selectedFileNames,
                        moveDirs: selectedDirNames,
                        protectedNeighbors: protectedNames,
                      },
                    })
                  }
                >
                  {t("apps.previewRelocate")}
                </Button>
              </div>
            </GlassSurface>
          </div>
        </>
      )}
    </section>
  );
}
