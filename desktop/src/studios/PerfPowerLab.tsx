import { useCallback, useMemo, useState } from "react";
import { RefreshCw } from "lucide-react";
import { Button, Checkbox, GlassSurface, Spinner } from "../ui/primitives";
import { engine } from "../engine/client";
import { parsePerfAudit } from "../contracts/parse";
import type { SpecialistDraft } from "../execution-drawer/ExecutionDrawer";
import { formatFriendlyTime } from "../copy/triage";
import { useI18n } from "../i18n/useI18n";
import { formatNumber } from "../lib/format";
import { useAuditCache } from "./AuditCacheContext";

interface PerfPowerLabProps {
  onPreviewPlan: (draft: SpecialistDraft) => void;
}

const OVERLAYS = [
  { id: "BatterySaver", label: "Battery Saver" },
  { id: "Balanced", label: "Balanced" },
  { id: "BetterPerformance", label: "Better Performance" },
  { id: "BestPerformance", label: "Best Performance" },
] as const;

export function PerfPowerLab({ onPreviewPlan }: PerfPowerLabProps) {
  const { t, language } = useI18n();
  const zh = language === "zh-CN";
  const { perf: cached, revisions, setPerfAudit } = useAuditCache();
  const audit = cached?.data ?? null;
  const stale = Boolean(cached && cached.revision < (revisions.perf ?? 0));
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [noticeKey, setNoticeKey] = useState<"perf.noAutoPlan" | null>(null);
  const [selectedCandidates, setSelectedCandidates] = useState<Record<string, Record<string, unknown>>>({});

  const runAudit = useCallback(async () => {
    setBusy(true);
    setProblem(null);
    setNoticeKey(null);
    try {
      const outcome = await engine.auditSpecialist("perf");
      if (outcome.contract_error) throw new Error(outcome.contract_error);
      if (outcome.exit_code !== 0 || !outcome.document) {
        throw new Error(outcome.message ?? `exit ${outcome.exit_code}`);
      }
      const parsed = parsePerfAudit(outcome.document);
      if (!parsed.ok) throw new Error(parsed.message);
      setPerfAudit(parsed.value);
      setSelectedCandidates({});
    } catch (cause) {
      setProblem(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  }, [setPerfAudit]);

  const draftFromAudit = useCallback(async () => {
    if (!audit) return;
    setProblem(null);
    setNoticeKey(null);
    try {
      const outcome = await engine.perfPlanFromAudit(audit);
      if (outcome.contract_error) throw new Error(outcome.contract_error);
      if (outcome.exit_code === 3) {
        setNoticeKey("perf.noAutoPlan");
        return;
      }
      if (outcome.exit_code !== 0 || !outcome.document) {
        throw new Error(outcome.message ?? `exit ${outcome.exit_code}`);
      }
      onPreviewPlan({ domain: "perf", plan: outcome.document as Record<string, unknown> });
    } catch (cause) {
      setProblem(cause instanceof Error ? cause.message : String(cause));
    }
  }, [audit, onPreviewPlan]);

  const manualCandidates = useMemo(() => {
    if (!audit) return [];
    const items: { key: string; label: string; action: Record<string, unknown> }[] = [];
    for (const finding of audit.structured_findings ?? []) {
      for (const cand of finding.candidates ?? []) {
        if (typeof cand.type !== "string") continue;
        const label =
          cand.type === "set_service_manual"
            ? `${t("perf.serviceAction")}: ${String(cand.service_name)} (${String(cand.display_name ?? "")})`
            : cand.type === "disable_scheduled_task"
              ? `${t("perf.taskAction")}: ${String(cand.task_path ?? "")}${String(cand.task_name ?? "")}`
              : t("perf.candidateAction", { type: cand.type });
        const key = `${cand.type}:${label}`;
        items.push({ key, label, action: cand });
      }
    }
    return items;
  }, [audit, t]);

  const selectedList = Object.values(selectedCandidates);

  const toggleCandidate = (key: string, action: Record<string, unknown>, checked: boolean) => {
    setSelectedCandidates((prev) => {
      const next = { ...prev };
      if (checked) next[key] = action;
      else delete next[key];
      return next;
    });
  };

  return (
    <section className="mx-auto flex w-full max-w-[1440px] flex-col gap-5 px-6 py-6 lg:px-8">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-lg font-semibold">{t("perf.title")}</h1>
          <p className="text-xs text-[var(--lg-muted)]">{t("perf.description")}</p>
        </div>
        <div className="flex flex-wrap items-center gap-2.5">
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
          {audit && (
            <Button size="sm" onClick={() => void draftFromAudit()} disabled={busy}>
              {t("perf.planFromAudit")}
            </Button>
          )}
          <Button size="sm" variant="filled" onClick={() => void runAudit()} disabled={busy}>
            {busy ? t("common.running") : t("perf.runAudit")}
          </Button>
        </div>
      </div>

      {busy && <Spinner aria-label={t("common.running")} />}
      {problem && <p role="alert" className="text-sm text-[var(--wdo-status-red)]">{problem}</p>}
      {noticeKey && <p role="status" className="wdo-badge-yellow rounded-xl px-3 py-2 text-xs">{t(noticeKey)}</p>}

      {audit && (
        <>
          <div className="grid gap-4 md:grid-cols-2">
            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
              <h2 className="text-sm font-semibold">{t("perf.memoryTitle")}</h2>
              <dl className="grid grid-cols-2 gap-x-4 gap-y-1 text-xs tabular-nums">
                <dt className="text-[var(--lg-muted)]">{t("perf.physicalRam")}</dt>
                <dd>{audit.metrics.ram_in_use_gb} / {audit.metrics.ram_total_gb} GB ({audit.metrics.ram_in_use_pct}%)</dd>
                <dt className="text-[var(--lg-muted)]">{t("perf.available")}</dt>
                <dd>{audit.metrics.ram_available_gb} GB</dd>
                <dt className="text-[var(--lg-muted)]">{t("perf.commitLimit")}</dt>
                <dd>{audit.metrics.commit_total_gb} / {audit.metrics.commit_limit_gb} GB ({audit.metrics.commit_peak_gb} GB)</dd>
                <dt className="text-[var(--lg-muted)]">{t("perf.kernelPool")}</dt>
                <dd>{audit.metrics.kernel_nonpaged_gb} GB / {audit.metrics.kernel_paged_gb} GB</dd>
                <dt className="text-[var(--lg-muted)]">{t("perf.handlesProcesses")}</dt>
                <dd>{formatNumber(audit.metrics.handle_count, language)} / {formatNumber(audit.metrics.process_count, language)}</dd>
                <dt className="text-[var(--lg-muted)]">{t("perf.s0ixThrottles")}</dt>
                <dd>{audit.metrics.s0ix_exits_7d} / {audit.metrics.cpu_throttle_events_7d}</dd>
              </dl>
            </GlassSurface>

            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
              <div>
                <h2 className="text-sm font-semibold">{t("perf.powerTitle")}</h2>
                <p className="text-xs text-[var(--lg-muted)]">{t("perf.powerHint")}</p>
              </div>
              <p className="text-xs">
                {t("perf.acOverlay")}: <strong>{audit.metrics.ac_overlay_label}</strong> ({audit.metrics.ac_overlay_guid})
              </p>
              <div className="flex flex-wrap gap-2">
                {OVERLAYS.map((ov) => (
                  <Button
                    key={ov.id}
                    size="sm"
                    variant={audit.metrics.ac_overlay_label.replace(/\s+/g, "").toLowerCase() === ov.id.toLowerCase() ? "filled" : undefined}
                    onClick={() =>
                      onPreviewPlan({
                        domain: "perf",
                        plan: {
                          plan_name: `power_overlay_${ov.id.toLowerCase()}`,
                          actions: [{ type: "set_power_overlay", power_source: "AC", target_overlay: ov.id }],
                        },
                      })
                    }
                  >
                    {ov.label}
                  </Button>
                ))}
              </div>
            </GlassSurface>
          </div>

          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
            <h2 className="text-sm font-semibold">{t("perf.poolTagsTitle")}</h2>
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs tabular-nums">
                <thead>
                  <tr className="border-b border-current/10 text-[var(--lg-muted)]">
                    <th className="py-1.5 pr-3">{t("perf.tag")}</th>
                    <th className="py-1.5 pr-3">{t("perf.nonPagedMb")}</th>
                    <th className="py-1.5 pr-3">{t("perf.pagedMb")}</th>
                    <th className="py-1.5">{t("perf.netAllocs")}</th>
                  </tr>
                </thead>
                <tbody>
                  {(audit.top_pool_tags ?? []).slice(0, 12).map((tag) => (
                    <tr key={tag.Tag} className="border-b border-current/5">
                      <td className="py-1.5 pr-3 font-mono font-medium">{tag.Tag}</td>
                      <td className="py-1.5 pr-3">{tag.NonPagedMB.toFixed(2)}</td>
                      <td className="py-1.5 pr-3">{tag.PagedMB.toFixed(2)}</td>
                      <td className="py-1.5">{formatNumber(tag.NonPagedNetAllocs, language)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </GlassSurface>

          <div className="grid gap-4 md:grid-cols-2">
            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
              <h2 className="text-sm font-semibold">{t("perf.wakeTitle")}</h2>
              <p className="text-xs text-[var(--lg-muted)]">{t("perf.wakeWarn")}</p>
              {(audit.metrics.wake_armed_devices ?? []).length === 0 ? (
                <p className="text-xs">{t("common.none")}</p>
              ) : (
                <ul className="flex flex-col gap-2 text-xs">
                  {audit.metrics.wake_armed_devices.map((dev) => (
                    <li key={dev} className="flex items-center justify-between gap-2 rounded bg-current/5 px-2.5 py-1.5">
                      <span className="break-all">{dev}</span>
                      <Button
                        size="sm"
                        onClick={() =>
                          onPreviewPlan({
                            domain: "perf",
                            plan: {
                              plan_name: "disable_wake_device",
                              actions: [{ type: "disable_wake_device", device_name: dev }],
                            },
                          })
                        }
                      >
                        {t("perf.wakeDisable")}
                      </Button>
                    </li>
                  ))}
                </ul>
              )}
            </GlassSurface>

            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
              <h2 className="text-sm font-semibold">{t("perf.processesTitle")}</h2>
              <div className="overflow-x-auto">
                <table className="w-full text-left text-xs tabular-nums">
                  <thead>
                    <tr className="border-b border-current/10 text-[var(--lg-muted)]">
                      <th className="py-1 pr-2">{t("perf.process")}</th>
                      <th className="py-1 pr-2">{t("perf.count")}</th>
                      <th className="py-1 pr-2">{t("perf.privateGb")}</th>
                      <th className="py-1">{t("perf.handles")}</th>
                    </tr>
                  </thead>
                  <tbody>
                    {(audit.top_mem_groups ?? []).slice(0, 8).map((proc) => (
                      <tr key={proc.Name} className="border-b border-current/5">
                        <td className="py-1 pr-2 font-mono">{proc.Name}</td>
                        <td className="py-1 pr-2">{proc.Count}</td>
                        <td className="py-1 pr-2">{proc.PrivGB.toFixed(2)}</td>
                        <td className="py-1">{formatNumber(proc.Handles, language)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </GlassSurface>
          </div>

          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h2 className="text-sm font-semibold">{t("perf.candidatesTitle")}</h2>
              {selectedList.length > 0 && (
                <Button
                  size="sm"
                  variant="filled"
                  onClick={() =>
                    onPreviewPlan({
                      domain: "perf",
                      plan: { plan_name: "perf_manual_selection", actions: selectedList },
                    })
                  }
                >
                  {t("perf.previewSelected", { count: selectedList.length })}
                </Button>
              )}
            </div>
            <ul className="flex flex-col gap-1.5 text-xs">
              {(audit.structured_findings ?? []).map((f) => (
                <li key={f.code} className="rounded bg-current/5 px-3 py-2">
                  <strong>[{f.severity}] {f.code}</strong> ({f.remediation_class}){zh ? "" : ` ${f.title} — ${f.rationale}`}
                </li>
              ))}
            </ul>
            {manualCandidates.length > 0 && (
              <div className="flex max-h-56 flex-col gap-1.5 overflow-y-auto text-xs">
                {manualCandidates.map((item) => (
                  <label key={item.key} className="flex items-center gap-2 rounded bg-current/5 px-2.5 py-1.5">
                    <Checkbox
                      checked={Boolean(selectedCandidates[item.key])}
                      onCheckedChange={(checked) => toggleCandidate(item.key, item.action, checked)}
                    />
                    <span className="break-all">{item.label}</span>
                  </label>
                ))}
              </div>
            )}
          </GlassSurface>
        </>
      )}
    </section>
  );
}
