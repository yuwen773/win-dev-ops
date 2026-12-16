import { useCallback, useMemo, useState } from "react";
import { Archive, ArrowUpRight, ChevronDown, HardDrive, RefreshCw } from "lucide-react";
import { Button, GlassSurface, Input, Segmented } from "../ui/primitives";
import { engine, type AdminStorageAction } from "../engine/client";
import { parseStorageAudit } from "../contracts/parse";
import { describeFinding } from "../copy/storage";
import { formatFriendlyTime } from "../copy/triage";
import type { StorageFinding } from "../contracts/types";
import { formatBytes } from "../lib/format";
import { useI18n } from "../i18n/useI18n";
import type { TranslationKey } from "../i18n/dict";
import type { View } from "../shell/AppShell";
import { useAuditCache } from "./AuditCacheContext";
import { DirectorySizes } from "./DirectorySizes";
import { StorageAdmin } from "./StorageAdmin";

export interface StorageStudioProps {
  onDraftReady: (draftPath: string) => void;
  onAdminReady: (action: AdminStorageAction) => void;
  onNavigate?: (view: View) => void;
}

const configStatusKeys: Record<string, TranslationKey> = {
  configured: "configStatus.configured",
  missing: "configStatus.missing",
  not_detected: "configStatus.notDetected",
  unknown: "configStatus.unknown",
};

function configStatusValue(value: string, t: (key: TranslationKey) => string): string {
  const key = configStatusKeys[value];
  return key ? t(key) : value;
}

function configStatusBadge(status: string): string {
  if (status === "configured") return "wdo-badge-green";
  if (status === "missing") return "wdo-badge-yellow";
  return "wdo-badge-unknown";
}

function severityLabel(severity: string, zh: boolean): { text: string; cls: string } {
  if (severity === "critical") return { text: zh ? "严重" : "Critical", cls: "wdo-badge-red" };
  if (severity === "warning") return { text: zh ? "需关注" : "Warning", cls: "wdo-badge-yellow" };
  return { text: zh ? "提示" : "Info", cls: "wdo-badge-unknown" };
}

function worktreeStatusLabel(status: string, zh: boolean): { text: string; cls: string } {
  if (status === "CLEAN") return { text: zh ? "干净" : "Clean", cls: "wdo-badge-green" };
  if (status === "DIRTY") return { text: zh ? "未提交改动" : "Dirty", cls: "wdo-badge-yellow" };
  if (status.includes("PRUNABLE") || status.includes("MISSING")) {
    return { text: zh ? "失效可清理" : "Prunable", cls: "wdo-badge-red" };
  }
  return { text: zh ? "未知" : "Unknown", cls: "wdo-badge-unknown" };
}

function isCacheDirQuarantinable(finding: StorageFinding): boolean {
  const p = typeof finding.parameters.path === "string" ? finding.parameters.path : "";
  if (!p) return false;
  if (finding.type === "updater_cache" && /\\AppData\\Local\\[^\\]+-updater\\?$/i.test(p)) {
    return true;
  }
  if (
    finding.type === "app_cache" &&
    /\\AppData\\Local\\(?:pip\\cache|uv\\cache|npm-cache|pnpm-store|ms-playwright|NuGet\\v3-cache|Yarn\\Cache|CrashDumps|D3DSCache|Temp\\[^\\]+)\\?$/i.test(p)
  ) {
    return true;
  }
  return false;
}

export function StorageStudio({ onDraftReady, onAdminReady, onNavigate }: StorageStudioProps) {
  const { t, language } = useI18n();
  const zh = language === "zh-CN";
  const unknown = t("common.unknown");
  const { storage: cached, revisions, setStorageAudit } = useAuditCache();
  const audit = cached?.data ?? null;
  const stale = Boolean(cached && cached.revision < (revisions.storage ?? 0));

  const [running, setRunning] = useState(false);
  const [problem, setProblem] = useState<{ message: string; unsupported: boolean } | null>(null);
  const [path, setPath] = useState("");
  const [disposition, setDisposition] = useState<"quarantine" | "permanent">("quarantine");
  const [drafting, setDrafting] = useState(false);
  const [findingBusyKey, setFindingBusyKey] = useState<string | null>(null);
  const [draftProblem, setDraftProblem] = useState<string | null>(null);
  const [wtFilter, setWtFilter] = useState<"all" | "dirty" | "prunable">("all");
  const [wtQuery, setWtQuery] = useState("");

  const runAudit = useCallback(async () => {
    setRunning(true);
    setProblem(null);
    try {
      const outcome = await engine.runStorageAudit();
      if (outcome.contract_error) {
        setProblem({ message: outcome.contract_error, unsupported: false });
        return;
      }
      if (outcome.document === null) {
        setProblem({ message: outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
        return;
      }
      const parsed = parseStorageAudit(outcome.document);
      if (!parsed.ok) {
        setProblem({ message: parsed.message, unsupported: parsed.kind === "unsupported_version" });
        return;
      }
      setStorageAudit(parsed.value);
    } catch (cause) {
      setProblem({ message: cause instanceof Error ? cause.message : String(cause), unsupported: false });
    } finally {
      setRunning(false);
    }
  }, [setStorageAudit]);

  const buildDraft = useCallback(async () => {
    const target = path.trim();
    if (!target) return;
    setDrafting(true);
    setDraftProblem(null);
    try {
      onDraftReady(await engine.createPlanDraft([{ path: target, disposition }]));
    } catch (cause) {
      setDraftProblem(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setDrafting(false);
    }
  }, [disposition, onDraftReady, path]);

  const quarantineCacheDir = useCallback(
    async (key: string, dirPath: string) => {
      setFindingBusyKey(key);
      setDraftProblem(null);
      try {
        const draftPath = await engine.createPlanDraft([
          { path: dirPath, disposition: "quarantine", action_type: "quarantine_cache_dir" },
        ]);
        onDraftReady(draftPath);
      } catch (cause) {
        setDraftProblem(cause instanceof Error ? cause.message : String(cause));
      } finally {
        setFindingBusyKey(null);
      }
    },
    [onDraftReady],
  );

  const worktreeStats = useMemo(() => {
    const list = audit?.worktrees ?? [];
    const dirty = list.filter((w) => w.status === "DIRTY").length;
    const prunable = list.filter((w) => w.status.includes("PRUNABLE") || w.status.includes("MISSING")).length;
    return { total: list.length, dirty, prunable };
  }, [audit]);

  const visibleWorktrees = useMemo(() => {
    const list = audit?.worktrees ?? [];
    const q = wtQuery.trim().toLowerCase();
    return list.filter((w) => {
      if (wtFilter === "dirty" && w.status !== "DIRTY") return false;
      if (wtFilter === "prunable" && !w.status.includes("PRUNABLE") && !w.status.includes("MISSING")) return false;
      if (q && !w.repository.toLowerCase().includes(q) && !w.branch.toLowerCase().includes(q)) return false;
      return true;
    });
  }, [audit, wtFilter, wtQuery]);

  return (
    <section className="mx-auto flex w-full max-w-[1440px] flex-col gap-5 px-6 py-6 lg:px-8">
      <header className="flex flex-wrap items-start justify-between gap-4">
        <div className="flex flex-col gap-1">
          <h1 className="text-xl font-semibold tracking-tight">{t("storage.title")}</h1>
          <p className="max-w-2xl text-xs text-[var(--lg-muted)]">{t("storage.description")}</p>
        </div>
        <div className="flex flex-wrap items-center gap-2.5">
          {audit && (
            <span className="text-xs text-[var(--lg-muted)] tabular-nums">
              {t("storage.collectedAt", { time: formatFriendlyTime(audit.collected_at, language) })}
            </span>
          )}
          {stale && (
            <span className="wdo-badge-yellow inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-[11px]">
              <RefreshCw size={11} />
              {t("common.staleRefresh")}
            </span>
          )}
          <Button variant="filled" onClick={runAudit} disabled={running} loading={running}>
            {running ? t("common.running") : t("storage.runAudit")}
          </Button>
        </div>
      </header>

      {problem && (
        <p role="alert" className="text-sm text-[var(--wdo-status-red)]">
          {problem.unsupported ? t("common.unsupportedVersion") : t("common.error")}
          {" — "}
          {problem.message}
        </p>
      )}
      {draftProblem && <p role="alert" className="text-xs text-[var(--wdo-status-red)]">{draftProblem}</p>}

      {!audit && !problem && (
        <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-5">
          <p className="text-sm font-medium">{t("storage.empty")}</p>
          <p className="text-xs text-[var(--lg-muted)]">{t("storage.pendingHint")}</p>
        </GlassSurface>
      )}

      {audit && (
        <>
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            {audit.volumes.map((volume) => {
              const total = volume.total_bytes;
              const avail = volume.available_bytes;
              const usedPct =
                total && avail !== null && total > 0
                  ? Math.max(0, Math.min(100, Math.round(((total - avail) / total) * 1000) / 10))
                  : null;
              return (
                <GlassSurface key={volume.drive_letter} variant="regular" className="wdo-card flex flex-col gap-3 p-4">
                  <div className="flex items-center justify-between gap-2">
                    <span className="inline-flex items-center gap-2 text-base font-semibold">
                      <HardDrive size={16} className="text-sky-500" />
                      {volume.drive_letter}:
                    </span>
                    <span className={`rounded-full px-2 py-0.5 text-[11px] font-medium tabular-nums ${usedPct !== null && usedPct >= 85 ? "wdo-badge-red" : usedPct !== null && usedPct >= 70 ? "wdo-badge-yellow" : "wdo-badge-green"}`}>
                      {usedPct === null ? unknown : `${usedPct}%`}
                    </span>
                  </div>
                  {usedPct !== null && (
                    <div className="h-2 w-full overflow-hidden rounded-full bg-current/10">
                      <div
                        className={`h-full rounded-full ${usedPct >= 85 ? "bg-rose-500" : usedPct >= 70 ? "bg-amber-500" : "bg-sky-500"}`}
                        style={{ width: `${usedPct}%` }}
                      />
                    </div>
                  )}
                  <div className="flex justify-between text-xs tabular-nums text-[var(--lg-muted)]">
                    <span>{t("storage.available")} <strong className="text-[var(--lg-foreground)]">{formatBytes(avail, unknown)}</strong></span>
                    <span>{t("storage.total")} {formatBytes(total, unknown)}</span>
                  </div>
                </GlassSurface>
              );
            })}
          </div>

          <div className="grid gap-4 xl:grid-cols-12">
            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-5 xl:col-span-7">
              <div className="flex items-center justify-between gap-2">
                <h2 className="text-sm font-semibold">{t("storage.findings")}</h2>
                <span className="wdo-chip rounded-full px-2.5 py-0.5 text-[11px] tabular-nums">
                  {audit.findings.length}
                </span>
              </div>
              {audit.findings.length === 0 ? (
                <p className="text-xs text-[var(--lg-muted)]">{t("common.none")}</p>
              ) : (
                <div className="flex flex-col gap-2.5">
                  {audit.findings.map((finding, index) => {
                    const key = `${finding.type}-${index}`;
                    const copy = describeFinding(finding.type, language);
                    const sev = severityLabel(finding.severity, zh);
                    const sizeGib = typeof finding.parameters.size_gib === "number" ? `${finding.parameters.size_gib} GB` : null;
                    const itemName = typeof finding.parameters.name === "string" ? finding.parameters.name : null;
                    const envVar = typeof finding.parameters.env_var === "string" ? finding.parameters.env_var : null;
                    const itemPath = typeof finding.parameters.path === "string" ? finding.parameters.path : null;
                    const canQuarantineDir = isCacheDirQuarantinable(finding) && Boolean(itemPath);

                    return (
                      <div key={key} className="wdo-chip flex flex-col gap-2 rounded-xl p-3.5 text-xs">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <div className="flex flex-wrap items-center gap-2">
                            <span className={`rounded-full px-2 py-0.5 text-[11px] font-medium ${sev.cls}`}>
                              {sev.text}
                            </span>
                            <span className="font-semibold">{copy.title}</span>
                            {itemName && <span className="font-mono text-[var(--lg-muted)]">{itemName}</span>}
                          </div>
                          {sizeGib && (
                            <span className="rounded-md bg-current/10 px-2 py-0.5 font-semibold tabular-nums">
                              {sizeGib}
                            </span>
                          )}
                        </div>
                        {(itemPath || envVar) && (
                          <div className="flex flex-wrap items-center gap-1.5 font-mono text-[11px] text-[var(--lg-muted)]">
                            {envVar && <span className="rounded bg-current/5 px-1.5 py-0.5">{envVar}</span>}
                            {itemPath && <span className="break-all">{itemPath}</span>}
                          </div>
                        )}
                        <p className="leading-relaxed">{copy.explanation}</p>

                        <div className="flex flex-wrap items-center justify-between gap-2 pt-1">
                          <details className="group text-[11px] text-[var(--lg-muted)]">
                            <summary className="inline-flex cursor-pointer list-none items-center gap-1 hover:text-[var(--lg-foreground)]">
                              <span>{zh ? "风险与可逆性说明" : "Risk & reversibility"}</span>
                              <ChevronDown size={12} className="transition-transform group-open:rotate-180" />
                            </summary>
                            <div className="mt-1.5 flex flex-col gap-1 border-t border-current/10 pt-1.5">
                              <p>{copy.risk}</p>
                              <p>{copy.reversibility}</p>
                            </div>
                          </details>

                          <div className="flex flex-wrap items-center gap-2">
                            {canQuarantineDir && itemPath && (
                              <Button
                                size="sm"
                                variant="filled"
                                disabled={findingBusyKey !== null}
                                loading={findingBusyKey === key}
                                onClick={() => void quarantineCacheDir(key, itemPath)}
                              >
                                <Archive size={13} />
                                {zh ? "移入隔离舱（可恢复）" : "Quarantine Cache"}
                              </Button>
                            )}
                            {!canQuarantineDir && envVar && onNavigate && (
                              <Button
                                size="sm"
                                onClick={() => onNavigate("environment")}
                              >
                                {zh ? `去环境医生核查 ${envVar}` : `Inspect ${envVar}`}
                                <ArrowUpRight size={13} />
                              </Button>
                            )}
                          </div>
                        </div>
                      </div>
                    );
                  })}
                </div>
              )}
            </GlassSurface>

            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-5 xl:col-span-5">
              <h2 className="text-sm font-semibold">{t("storage.nativeConfigs")}</h2>
              <div className="grid gap-2.5 sm:grid-cols-2 xl:grid-cols-1">
                {audit.native_configs.map((config) => (
                  <div key={`${config.tool}-${config.env_var}`} className="wdo-chip flex flex-col gap-1 rounded-xl p-3 text-xs">
                    <div className="flex items-center justify-between gap-2">
                      <span className="font-semibold">{config.tool}</span>
                      <span className={`rounded-full px-2 py-0.5 text-[11px] font-medium ${configStatusBadge(config.status)}`}>
                        {configStatusValue(config.status, t)}
                      </span>
                    </div>
                    <span className="font-mono text-[11px] text-[var(--lg-muted)]">{config.env_var}</span>
                    {config.config_path && (
                      <span className="truncate font-mono text-[11px] text-[var(--lg-muted)]" title={config.config_path}>
                        {config.config_path}
                      </span>
                    )}
                  </div>
                ))}
              </div>
            </GlassSurface>
          </div>

          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-5">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <div className="flex flex-wrap items-center gap-2">
                <h2 className="text-sm font-semibold">{t("storage.worktrees")}</h2>
                <span className="wdo-chip rounded-full px-2 py-0.5 text-[11px] tabular-nums">
                  {zh ? `共 ${worktreeStats.total}` : `Total ${worktreeStats.total}`}
                </span>
                {worktreeStats.dirty > 0 && (
                  <span className="wdo-badge-yellow rounded-full px-2 py-0.5 text-[11px] tabular-nums">
                    {zh ? `未提交 ${worktreeStats.dirty}` : `Dirty ${worktreeStats.dirty}`}
                  </span>
                )}
                {worktreeStats.prunable > 0 && (
                  <span className="wdo-badge-red rounded-full px-2 py-0.5 text-[11px] tabular-nums">
                    {zh ? `可清理 ${worktreeStats.prunable}` : `Prunable ${worktreeStats.prunable}`}
                  </span>
                )}
              </div>
              <div className="flex flex-wrap items-center gap-2">
                <Segmented
                  size="sm"
                  value={wtFilter}
                  onValueChange={(v) => setWtFilter(v as "all" | "dirty" | "prunable")}
                  items={[
                    { value: "all", label: zh ? "全部" : "All" },
                    { value: "dirty", label: zh ? "未提交" : "Dirty" },
                    { value: "prunable", label: zh ? "可清理" : "Prunable" },
                  ]}
                />
                <div className="w-48">
                  <Input
                    value={wtQuery}
                    onValueChange={setWtQuery}
                    placeholder={zh ? "筛选仓库或分支…" : "Filter repo or branch…"}
                    aria-label={zh ? "筛选仓库或分支" : "Filter repo or branch"}
                  />
                </div>
              </div>
            </div>

            <div className="max-h-80 overflow-auto rounded-xl bg-current/5">
              <table className="w-full text-left text-xs">
                <thead className="sticky top-0 backdrop-blur-md">
                  <tr className="border-b border-current/10 text-[var(--lg-muted)]">
                    <th className="px-3 py-2">{t("storage.repository")}</th>
                    <th className="px-3 py-2">{t("storage.branch")}</th>
                    <th className="px-3 py-2">{t("storage.worktreeStatus")}</th>
                    <th className="px-3 py-2 text-right">{t("storage.dirtyFiles")}</th>
                    <th className="px-3 py-2 text-right">{t("storage.locked")}</th>
                  </tr>
                </thead>
                <tbody>
                  {visibleWorktrees.map((worktree) => {
                    const st = worktreeStatusLabel(worktree.status, zh);
                    return (
                      <tr key={worktree.path} className="border-t border-current/5 transition-colors hover:bg-current/5">
                        <td className="px-3 py-2 font-medium">{worktree.repository}</td>
                        <td className="px-3 py-2 font-mono text-[11px]">{worktree.branch}</td>
                        <td className="px-3 py-2">
                          <span className={`rounded-full px-2 py-0.5 text-[11px] font-medium ${st.cls}`}>{st.text}</span>
                        </td>
                        <td className="px-3 py-2 text-right font-mono tabular-nums">
                          {worktree.dirty_files ?? unknown}
                        </td>
                        <td className="px-3 py-2 text-right">
                          {worktree.is_locked ? t("common.yes") : t("common.no")}
                        </td>
                      </tr>
                    );
                  })}
                  {visibleWorktrees.length === 0 && (
                    <tr>
                      <td colSpan={5} className="px-3 py-6 text-center text-[var(--lg-muted)]">
                        {t("common.none")}
                      </td>
                    </tr>
                  )}
                </tbody>
              </table>
            </div>
          </GlassSurface>
        </>
      )}

      <StorageAdmin preview={onAdminReady} />

      <div className="grid gap-4 xl:grid-cols-12">
        <div className="xl:col-span-7">
          <DirectorySizes
            drives={audit?.volumes.filter((volume) => /^[A-Z]:?$/i.test(volume.drive_letter)).map((volume) => volume.drive_letter) ?? []}
          />
        </div>
        <div className="flex flex-col gap-4 xl:col-span-5">
          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-5">
            <h2 className="text-sm font-semibold">{t("storage.draft")}</h2>
            <label className="flex flex-col gap-1 text-xs">
              {t("storage.draftPath")}
              <Input value={path} onValueChange={setPath} placeholder="C:\Users\<user>\sample.txt" />
            </label>
            <p className="text-xs text-[var(--lg-muted)]">{t("storage.draftPathHint")}</p>
            <div className="flex flex-wrap items-center gap-3">
              <span className="text-xs">{t("storage.disposition")}</span>
              <Segmented
                size="sm"
                value={disposition}
                onValueChange={(value) => setDisposition(value as "quarantine" | "permanent")}
                items={[
                  { value: "quarantine", label: t("storage.disposition.quarantine") },
                  { value: "permanent", label: t("storage.disposition.permanent") },
                ]}
              />
            </div>
            <div>
              <Button variant="filled" size="sm" onClick={buildDraft} disabled={drafting || path.trim().length === 0}>
                {drafting ? t("common.running") : t("storage.preview")}
              </Button>
            </div>
          </GlassSurface>
        </div>
      </div>
    </section>
  );
}
