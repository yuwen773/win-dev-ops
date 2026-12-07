import { useMemo, type ReactNode } from "react";
import { ArrowRight, ChevronDown } from "lucide-react";
import { Button, GlassSurface } from "../ui/primitives";
import { normalizeTriageDetails, type TriageDetails } from "./triageDetails";
import type { TriagePillar, TriageStatus } from "../contracts/types";
import type { TranslationKey } from "../i18n/dict";
import { useI18n } from "../i18n/useI18n";
import { TriageRadar, TriageTrend } from "./TriageCharts";
import type { useTriage } from "./useTriage";
import type { View } from "../shell/AppShell";
import { LiveMetricCapsules } from "../shell/LiveMetricCapsules";
import { formatFriendlyTime, statusBadgeClass, summarizePillar } from "../copy/triage";

const pendingPillars: { key: TranslationKey; view: View }[] = [
  { key: "nav.storage", view: "storage" },
  { key: "nav.network", view: "network" },
  { key: "nav.apps", view: "apps" },
  { key: "nav.performance", view: "performance" },
  { key: "nav.environment", view: "environment" },
];

const envRows: { key: string; label: TranslationKey; warnWhenPositive?: boolean }[] = [
  { key: "broken_toolchains_count", label: "metric.brokenToolchains", warnWhenPositive: true },
  { key: "store_stub_primary_count", label: "metric.storeStubPrimary", warnWhenPositive: true },
  { key: "store_stub_total_count", label: "metric.storeStubTotal", warnWhenPositive: true },
  { key: "shadowed_commands_count", label: "metric.shadowedCommands", warnWhenPositive: true },
  { key: "machine_shadows_user_count", label: "metric.machineShadowsUser", warnWhenPositive: true },
  { key: "dead_path_entries_count", label: "metric.deadPathEntries", warnWhenPositive: true },
  { key: "dead_env_vars_count", label: "metric.deadEnvVars", warnWhenPositive: true },
  { key: "long_paths_enabled", label: "metric.longPaths" },
  { key: "dev_mode_enabled", label: "metric.devMode" },
  { key: "pythonutf8_effective", label: "metric.pythonUtf8" },
  { key: "git_quotepath_false", label: "metric.gitQuotepath" },
  { key: "findings_p0", label: "metric.findingsP0", warnWhenPositive: true },
  { key: "findings_p1", label: "metric.findingsP1", warnWhenPositive: true },
  { key: "findings_p2", label: "metric.findingsP2" },
];

const flagKeys = new Set([
  "long_paths_enabled",
  "dev_mode_enabled",
  "pythonutf8_effective",
  "git_quotepath_false",
]);

type Translate = (key: TranslationKey, params?: Record<string, string | number>) => string;

function statusLabel(status: TriageStatus, t: Translate): string {
  switch (status) {
    case "GREEN": return t("status.green");
    case "YELLOW": return t("status.yellow");
    case "RED": return t("status.red");
    default: return t("status.unknown");
  }
}

export interface TriageDeckProps extends ReturnType<typeof useTriage> {
  runtimeReady?: boolean;
  onNavigate?: (view: View) => void;
}

export function TriageDeck({
  report,
  history,
  historyProblem,
  problem,
  running,
  run,
  runtimeReady = true,
  onNavigate,
}: TriageDeckProps) {
  const { t, language } = useI18n();
  const details = useMemo(() => (report ? normalizeTriageDetails(report.details) : null), [report]);

  const summaries = useMemo(() => {
    if (!report || !details) return [];
    return report.pillars.map((pillar) => ({
      pillar,
      human: summarizePillar(pillar, details, language),
    }));
  }, [details, language, report]);

  const counts = useMemo(() => {
    const red = summaries.filter((s) => s.pillar.status === "RED");
    const yellow = summaries.filter((s) => s.pillar.status === "YELLOW");
    const green = summaries.filter((s) => s.pillar.status === "GREEN");
    return { red, yellow, green, actionItems: [...red, ...yellow] };
  }, [summaries]);

  return (
    <section className="mx-auto flex w-full max-w-[1440px] flex-col gap-5 px-6 py-6 lg:px-8">
      <header className="flex flex-wrap items-start justify-between gap-4">
        <div className="flex flex-col gap-1">
          <h1 className="text-xl font-semibold tracking-tight">{t("triage.title")}</h1>
          <p className="max-w-2xl text-xs text-[var(--lg-muted)]">{t("triage.description")}</p>
        </div>
        <Button
          variant="filled"
          onClick={() => void run()}
          disabled={running || !runtimeReady}
          loading={running}
        >
          {running ? t("common.running") : t("triage.run")}
        </Button>
      </header>

      <GlassSurface variant="regular" className="wdo-card px-4 py-2.5">
        <LiveMetricCapsules report={report} />
      </GlassSurface>

      {problem && (
        <p role="alert" className="text-sm text-[var(--wdo-status-red)]">
          {problem.unsupported ? t("common.unsupportedVersion") : t("common.error")}
          {" — "}
          {problem.message}
        </p>
      )}
      {historyProblem && <p role="status" className="text-xs">{t("triage.historyError", { problem: historyProblem })}</p>}

      {!report && !problem && (
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5">
          {pendingPillars.map(({ key, view }) => (
            <PendingPillarCard key={key} label={t(key)} onOpen={onNavigate ? () => onNavigate(view) : undefined} />
          ))}
        </div>
      )}

      {report && details && (
        <>
          <GlassSurface variant="regular" className="wdo-card flex flex-wrap items-center justify-between gap-3 p-5">
            <div className="flex flex-col gap-1">
              <p className="text-base font-semibold">
                {counts.red.length > 0
                  ? t("triage.verdictCritical", { critical: counts.red.length, attention: counts.yellow.length })
                  : counts.yellow.length > 0
                    ? t("triage.verdictAttention", { attention: counts.yellow.length, healthy: counts.green.length })
                    : t("triage.verdictAllGood", { total: report.pillars.length })}
              </p>
              <span className="text-xs text-[var(--lg-muted)] tabular-nums">
                {t("triage.coverage", {
                  measured: report.coverage_summary.measured,
                  total: report.coverage_summary.total,
                })}
                {" · "}
                {t("triage.elapsed", { seconds: report.elapsed_seconds })}
                {" · "}
                {formatFriendlyTime(report.timestamp, language)}
              </span>
            </div>

            {counts.actionItems.length > 0 && onNavigate && (
              <div className="flex flex-wrap items-center gap-2">
                <span className="text-xs text-[var(--lg-muted)]">{t("triage.priorityActions")}</span>
                {counts.actionItems.map(({ pillar, human }) => (
                  <Button
                    key={pillar.pillar}
                    size="sm"
                    onClick={() => onNavigate(human.view)}
                  >
                    <span>{human.displayName}</span>
                    <ArrowRight size={13} />
                  </Button>
                ))}
              </div>
            )}
          </GlassSurface>

          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5">
            {summaries.map(({ pillar, human }) => (
              <PillarCard
                key={pillar.pillar}
                pillar={pillar}
                displayName={human.displayName}
                headline={human.headline}
                chips={human.chips}
                onOpen={onNavigate ? () => onNavigate(human.view) : undefined}
              />
            ))}
          </div>

          <div className="grid gap-4 lg:grid-cols-2">
            <TriageRadar report={report} />
            {history.length > 0 && <TriageTrend history={history} />}
          </div>

          <GlassSurface variant="regular" className="wdo-card p-5">
            <details className="group">
              <summary className="flex cursor-pointer list-none items-center justify-between gap-2 text-sm font-semibold">
                <span>{t("triage.rawDetailsToggle")}</span>
                <ChevronDown size={16} className="transition-transform group-open:rotate-180" />
              </summary>
              <div className="mt-4 flex flex-col gap-5">
                <SubPanel title={t("triage.disks")}>
                  <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                    {details.disks.map((disk) => {
                      const usedPct = disk.freePct === null ? null : Math.max(0, Math.min(100, Math.round((100 - disk.freePct) * 10) / 10));
                      return (
                        <div key={disk.drive} className="wdo-chip flex flex-col gap-2 rounded-xl p-3 text-xs tabular-nums">
                          <div className="flex items-center justify-between font-semibold">
                            <span>{disk.drive}</span>
                            <span>{usedPct === null ? t("common.unknown") : `${usedPct}%`}</span>
                          </div>
                          {usedPct !== null && (
                            <div className="h-1.5 w-full overflow-hidden rounded-full bg-current/15">
                              <div
                                className={`h-full rounded-full ${usedPct >= 85 ? "bg-rose-500" : usedPct >= 70 ? "bg-amber-500" : "bg-sky-500"}`}
                                style={{ width: `${usedPct}%` }}
                              />
                            </div>
                          )}
                          <div className="flex justify-between text-[11px] text-[var(--lg-muted)]">
                            <span>{t("storage.available")} {showGb(disk.freeGb, t("common.unknown"))}</span>
                            <span>{t("storage.total")} {showGb(disk.totalGb, t("common.unknown"))}</span>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </SubPanel>

                <SubPanel title={t("triage.memoryPower")}>
                  <KpiGrid
                    items={[
                      { label: t("metric.memTotal"), value: showGb(details.memory.totalGb, t("common.unknown")) },
                      { label: t("metric.memAvail"), value: showGb(details.memory.availGb, t("common.unknown")) },
                      { label: t("metric.memUsedPct"), value: details.memory.usedPct === null ? t("common.unknown") : `${details.memory.usedPct}%`, warn: (details.memory.usedPct ?? 0) >= 85 },
                      { label: t("metric.commit"), value: showGb(details.memory.commitGb, t("common.unknown")) },
                      { label: t("metric.nonpaged"), value: showGb(details.memory.nonpagedGb, t("common.unknown")), warn: (details.memory.nonpagedGb ?? 0) >= 1.2 },
                      { label: t("metric.overlay"), value: details.power.overlay ?? t("common.unknown") },
                      { label: t("metric.acSleep"), value: showNumber(details.power.acSleepSec, t("common.unknown")) },
                      { label: t("metric.pagefileGb"), value: showGb(details.pagefileGb, t("common.unknown")), warn: details.pagefileBloated === true },
                      { label: t("metric.pagefileBloated"), value: showFlag(details.pagefileBloated, t), warn: details.pagefileBloated === true },
                    ]}
                  />
                </SubPanel>

                <SubPanel title={t("triage.envMetrics")}>
                  <KpiGrid items={envMetricItems(details, t)} />
                </SubPanel>

                {(details.tunAdapters.length > 0 || details.scatteredRoots.length > 0) && (
                  <SubPanel title={t("triage.tunAdapters")}>
                    <ul className="flex flex-wrap gap-2 text-xs">
                      {details.tunAdapters.map((adapter) => (
                        <li key={adapter} className="wdo-chip rounded-full px-3 py-1 font-mono">{adapter}</li>
                      ))}
                      {details.scatteredRoots.map((root) => (
                        <li key={root} className="wdo-chip rounded-full px-3 py-1 font-mono">{root}</li>
                      ))}
                    </ul>
                  </SubPanel>
                )}
              </div>
            </details>
          </GlassSurface>
        </>
      )}
    </section>
  );
}

function showNumber(value: number | null, unknown: string): string {
  return value === null ? unknown : String(value);
}

function showGb(value: number | null, unknown: string): string {
  return value === null ? unknown : `${value} GB`;
}

function showFlag(value: boolean | null, t: Translate): string {
  if (value === null) return t("common.unknown");
  return value ? t("common.yes") : t("common.no");
}

function envMetricItems(details: TriageDetails, t: Translate): { label: string; value: string; warn?: boolean }[] {
  const known = new Set(envRows.map((row) => row.key));
  const items = envRows
    .filter((row) => row.key in details.env)
    .map((row) => {
      const raw = details.env[row.key];
      return {
        label: t(row.label),
        value: formatEnvValue(row.key, raw, t),
        warn: Boolean(row.warnWhenPositive && typeof raw === "number" && raw > 0),
      };
    });
  for (const [key, value] of Object.entries(details.env)) {
    if (known.has(key)) continue;
    items.push({ label: key, value: formatEnvValue(key, value, t), warn: false });
  }
  return items;
}

function formatEnvValue(key: string, value: number | string | boolean | undefined, t: Translate): string {
  if (value === undefined) return t("common.unknown");
  if (typeof value === "boolean") return value ? t("common.yes") : t("common.no");
  if (typeof value === "number" && flagKeys.has(key)) return value === 0 ? t("common.no") : t("common.yes");
  return String(value);
}

function PillarCard({
  pillar,
  displayName,
  headline,
  chips,
  onOpen,
}: {
  pillar: TriagePillar;
  displayName: string;
  headline: string;
  chips: string[];
  onOpen?: () => void;
}) {
  const { t } = useI18n();
  const needsAction = pillar.status === "YELLOW" || pillar.status === "RED";

  return (
    <GlassSurface variant="regular" className="wdo-card flex flex-col justify-between gap-3 p-4">
      <div className="flex flex-col gap-2.5">
        <div className="flex items-center justify-between gap-2">
          <span className="text-sm font-semibold">{displayName}</span>
          <span className={`rounded-full px-2 py-0.5 text-[11px] font-medium ${statusBadgeClass(pillar.status)}`}>
            {statusLabel(pillar.status, t)}
          </span>
        </div>
        <p className="text-xs leading-relaxed" title={pillar.reason ?? pillar.summary}>
          {headline}
        </p>
        {chips.length > 0 && (
          <div className="flex flex-wrap gap-1.5">
            {chips.map((chip) => (
              <span key={chip} className="wdo-chip rounded-md px-2 py-0.5 text-[11px] tabular-nums">
                {chip}
              </span>
            ))}
          </div>
        )}
      </div>

      {onOpen && (
        <div className="flex justify-end border-t border-current/10 pt-2">
          <button
            type="button"
            onClick={onOpen}
            className="inline-flex items-center gap-1 text-xs font-medium text-sky-600 transition-opacity hover:opacity-80 dark:text-sky-400"
          >
            <span>{t(needsAction ? "triage.actionFix" : "triage.actionOpen")}</span>
            <ArrowRight size={13} />
          </button>
        </div>
      )}
    </GlassSurface>
  );
}

function PendingPillarCard({ label, onOpen }: { label: string; onOpen?: () => void }) {
  const { t } = useI18n();
  return (
    <GlassSurface variant="regular" className="wdo-card flex flex-col justify-between gap-3 p-4 opacity-75">
      <div className="flex flex-col gap-2">
        <div className="flex items-center justify-between gap-2">
          <span className="text-sm font-semibold">{label}</span>
          <span className="wdo-badge-unknown rounded-full px-2 py-0.5 text-[11px]">{t("triage.pending")}</span>
        </div>
        <p className="text-xs text-[var(--lg-muted)]">{t("triage.pendingHint")}</p>
      </div>
      {onOpen && (
        <div className="flex justify-end border-t border-current/10 pt-2">
          <button
            type="button"
            onClick={onOpen}
            className="inline-flex items-center gap-1 text-xs text-[var(--lg-muted)] hover:text-current"
          >
            <span>{t("triage.actionOpen")}</span>
            <ArrowRight size={13} />
          </button>
        </div>
      )}
    </GlassSurface>
  );
}

function SubPanel({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="flex flex-col gap-2.5">
      <h3 className="text-xs font-semibold text-[var(--lg-muted)]">{title}</h3>
      {children}
    </div>
  );
}

function KpiGrid({ items }: { items: { label: string; value: string; warn?: boolean }[] }) {
  return (
    <div className="grid grid-cols-2 gap-2.5 sm:grid-cols-3 lg:grid-cols-4 xl:grid-cols-5">
      {items.map((item) => (
        <div
          key={item.label}
          className={`flex flex-col gap-1 rounded-xl px-3 py-2.5 ${item.warn ? "wdo-badge-yellow" : "wdo-chip"}`}
        >
          <span className="truncate text-[11px] opacity-80" title={item.label}>
            {item.label}
          </span>
          <span className="truncate text-sm font-semibold tabular-nums" title={item.value}>
            {item.value}
          </span>
        </div>
      ))}
    </div>
  );
}
