import { useCallback, useMemo, useState, type ReactNode } from "react";
import { Button, GlassSurface } from "../ui/primitives";
import { engine } from "../engine/client";
import { parseTriage } from "../contracts/parse";
import { normalizeTriageDetails, type TriageDetails } from "./triageDetails";
import type { TriagePillar, TriageReport } from "../contracts/types";
import type { TranslationKey } from "../i18n/dict";
import { useI18n } from "../i18n/useI18n";

const statusTone: Record<string, string> = {
  GREEN: "text-emerald-400",
  YELLOW: "text-amber-400",
  RED: "text-red-400",
  UNKNOWN: "text-slate-400",
  SKIP: "text-slate-400",
  SKIPPED: "text-slate-400",
};

const pendingPillars: TranslationKey[] = [
  "nav.storage",
  "nav.network",
  "nav.apps",
  "nav.performance",
  "nav.environment",
];

const envRows: { key: string; label: TranslationKey }[] = [
  { key: "broken_toolchains_count", label: "metric.brokenToolchains" },
  { key: "store_stub_primary_count", label: "metric.storeStubPrimary" },
  { key: "store_stub_total_count", label: "metric.storeStubTotal" },
  { key: "shadowed_commands_count", label: "metric.shadowedCommands" },
  { key: "machine_shadows_user_count", label: "metric.machineShadowsUser" },
  { key: "dead_path_entries_count", label: "metric.deadPathEntries" },
  { key: "dead_env_vars_count", label: "metric.deadEnvVars" },
  { key: "long_paths_enabled", label: "metric.longPaths" },
  { key: "dev_mode_enabled", label: "metric.devMode" },
  { key: "pythonutf8_effective", label: "metric.pythonUtf8" },
  { key: "git_quotepath_false", label: "metric.gitQuotepath" },
  { key: "findings_p0", label: "metric.findingsP0" },
  { key: "findings_p1", label: "metric.findingsP1" },
  { key: "findings_p2", label: "metric.findingsP2" },
];

const flagKeys = new Set([
  "long_paths_enabled",
  "dev_mode_enabled",
  "pythonutf8_effective",
  "git_quotepath_false",
]);

type Translate = (key: TranslationKey, params?: Record<string, string | number>) => string;

export function TriageDeck() {
  const { t } = useI18n();
  const [report, setReport] = useState<TriageReport | null>(null);
  const [running, setRunning] = useState(false);
  const [problem, setProblem] = useState<{ message: string; unsupported: boolean } | null>(null);

  const run = useCallback(async () => {
    setRunning(true);
    setProblem(null);
    try {
      const outcome = await engine.runTriage();
      if (outcome.document === null) {
        setReport(null);
        setProblem({ message: outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
        return;
      }
      const parsed = parseTriage(outcome.document);
      if (!parsed.ok) {
        setReport(null);
        setProblem({ message: parsed.message, unsupported: parsed.kind === "unsupported_version" });
        return;
      }
      setReport(parsed.value);
    } catch (cause) {
      setReport(null);
      setProblem({ message: cause instanceof Error ? cause.message : String(cause), unsupported: false });
    } finally {
      setRunning(false);
    }
  }, []);

  const details = useMemo(() => (report ? normalizeTriageDetails(report.details) : null), [report]);

  return (
    <section className="mx-auto flex w-full max-w-5xl flex-col gap-6 px-6 py-6">
      <header className="flex flex-wrap items-start justify-between gap-4">
        <div className="flex flex-col gap-1">
          <h1 className="text-lg font-semibold">{t("triage.title")}</h1>
          <p className="max-w-xl text-xs text-[var(--lg-muted)]">{t("triage.description")}</p>
        </div>
        <Button variant="filled" onClick={run} disabled={running} loading={running}>
          {running ? t("common.running") : t("triage.run")}
        </Button>
      </header>
      {problem && (
        <p className="text-sm">
          {problem.unsupported ? t("common.unsupportedVersion") : t("common.error")}
          {" — "}
          {problem.message}
        </p>
      )}
      {!report && !problem && (
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
          {pendingPillars.map((key) => (
            <PendingPillarCard key={key} label={t(key)} />
          ))}
        </div>
      )}
      {report && details && (
        <>
          <p className="text-xs text-[var(--lg-muted)]">
            {t("triage.coverage", {
              measured: report.coverage_summary.measured,
              total: report.coverage_summary.total,
            })}
            {" · "}
            {t("triage.elapsed", { seconds: report.elapsed_seconds })}
            {" · "}
            {t("triage.lastRun", { time: report.timestamp })}
          </p>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
            {report.pillars.map((pillar) => (
              <PillarCard key={pillar.pillar} pillar={pillar} />
            ))}
          </div>
          <h2 className="text-sm font-semibold">{t("triage.detailsTitle")}</h2>
          <DetailPanel title={t("triage.disks")}>
            <table className="w-full text-left text-xs">
              <thead>
                <tr>
                  <th className="py-1">{t("storage.drive")}</th>
                  <th className="py-1">{t("storage.total")}</th>
                  <th className="py-1">{t("storage.available")}</th>
                </tr>
              </thead>
              <tbody>
                {details.disks.map((disk) => (
                  <tr key={disk.drive} className="border-t border-white/10">
                    <td className="py-1">{disk.drive}</td>
                    <td className="py-1">{showGb(disk.totalGb, t("common.unknown"))}</td>
                    <td className="py-1">
                      {showGb(disk.freeGb, t("common.unknown"))}
                      {disk.freePct === null ? "" : ` (${disk.freePct}%)`}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </DetailPanel>
          <DetailPanel title={t("triage.memoryPower")}>
            <MetricTable
              rows={[
                { label: t("metric.memTotal"), value: showNumber(details.memory.totalGb, t("common.unknown")) },
                { label: t("metric.memAvail"), value: showNumber(details.memory.availGb, t("common.unknown")) },
                { label: t("metric.memUsedPct"), value: showNumber(details.memory.usedPct, t("common.unknown")) },
                { label: t("metric.commit"), value: showNumber(details.memory.commitGb, t("common.unknown")) },
                { label: t("metric.nonpaged"), value: showNumber(details.memory.nonpagedGb, t("common.unknown")) },
                { label: t("metric.overlay"), value: details.power.overlay ?? t("common.unknown") },
                { label: t("metric.acSleep"), value: showNumber(details.power.acSleepSec, t("common.unknown")) },
                { label: t("metric.pagefileGb"), value: showNumber(details.pagefileGb, t("common.unknown")) },
                { label: t("metric.pagefileBloated"), value: showFlag(details.pagefileBloated, t) },
              ]}
            />
          </DetailPanel>
          <DetailPanel title={t("triage.envMetrics")}>
            <MetricTable rows={envMetricRows(details, t)} />
          </DetailPanel>
          {(details.tunAdapters.length > 0 || details.scatteredRoots.length > 0) && (
            <DetailPanel title={t("triage.tunAdapters")}>
              <ul className="text-xs">
                {details.tunAdapters.map((adapter) => (
                  <li key={adapter}>{adapter}</li>
                ))}
                {details.scatteredRoots.map((root) => (
                  <li key={root}>{root}</li>
                ))}
              </ul>
            </DetailPanel>
          )}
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

function envMetricRows(details: TriageDetails, t: Translate): { label: string; value: string }[] {
  const known = new Set(envRows.map((row) => row.key));
  const rows = envRows
    .filter((row) => row.key in details.env)
    .map((row) => ({ label: t(row.label), value: formatEnvValue(row.key, details.env[row.key], t) }));
  for (const [key, value] of Object.entries(details.env)) {
    if (known.has(key)) continue;
    rows.push({ label: key, value: formatEnvValue(key, value, t) });
  }
  return rows;
}

function formatEnvValue(key: string, value: number | string | boolean | undefined, t: Translate): string {
  if (value === undefined) return t("common.unknown");
  if (typeof value === "boolean") return value ? t("common.yes") : t("common.no");
  if (typeof value === "number" && flagKeys.has(key)) return value === 0 ? t("common.no") : t("common.yes");
  return String(value);
}

function PillarCard({ pillar }: { pillar: TriagePillar }) {
  return (
    <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
      <div className="flex items-center justify-between gap-2">
        <span className="text-sm font-semibold">{pillar.pillar}</span>
        <span className={`text-xs font-medium ${statusTone[pillar.status] ?? ""}`}>{pillar.status}</span>
      </div>
      <p className="text-xs text-[var(--lg-muted)]">
        {pillar.specialist} · {pillar.coverage}
      </p>
      <p className="line-clamp-4 text-xs" title={pillar.reason ?? pillar.summary}>
        {pillar.reason ?? pillar.summary}
      </p>
    </GlassSurface>
  );
}

function PendingPillarCard({ label }: { label: string }) {
  const { t } = useI18n();
  return (
    <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4 opacity-60">
      <div className="flex items-center justify-between gap-2">
        <span className="text-sm font-semibold">{label}</span>
        <span className="text-xs text-[var(--lg-muted)]">{t("triage.pending")}</span>
      </div>
      <p className="text-xs text-[var(--lg-muted)]">{t("triage.pendingHint")}</p>
    </GlassSurface>
  );
}

function DetailPanel({ title, children }: { title: string; children: ReactNode }) {
  return (
    <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
      <h3 className="text-sm font-semibold">{title}</h3>
      {children}
    </GlassSurface>
  );
}

function MetricTable({ rows }: { rows: { label: string; value: string }[] }) {
  const { t } = useI18n();
  return (
    <table className="w-full text-left text-xs">
      <thead>
        <tr>
          <th className="py-1">{t("triage.metric")}</th>
          <th className="py-1">{t("triage.value")}</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((row) => (
          <tr key={row.label} className="border-t border-white/10">
            <td className="py-1">{row.label}</td>
            <td className="py-1">{row.value}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}
