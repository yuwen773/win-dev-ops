import { useCallback, useState } from "react";
import { Button, GlassSurface, Spinner } from "../ui/primitives";
import { engine } from "../engine/client";
import { parseTriage } from "../contracts/parse";
import type { TriageReport } from "../contracts/types";
import { useI18n } from "../i18n/useI18n";

const statusTone: Record<string, string> = {
  GREEN: "text-emerald-400",
  YELLOW: "text-amber-400",
  RED: "text-red-400",
  UNKNOWN: "text-slate-400",
  SKIP: "text-slate-400",
  SKIPPED: "text-slate-400",
};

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

  return (
    <section className="flex flex-col gap-4 p-4">
      <header className="flex items-center gap-3">
        <h1 className="text-base font-semibold">{t("triage.title")}</h1>
        <Button onClick={run} disabled={running} loading={running}>
          {running ? t("common.running") : t("triage.run")}
        </Button>
        {running && <Spinner size="sm" />}
      </header>
      {problem && (
        <p className="text-sm">
          {problem.unsupported ? t("common.unsupportedVersion") : t("common.error")}
          {" — "}
          {problem.message}
        </p>
      )}
      {!report && !problem && <p className="text-sm">{t("triage.empty")}</p>}
      {report && (
        <GlassSurface variant="regular" className="flex flex-col gap-3 p-3">
          <p className="text-xs">
            {t("triage.coverage", {
              measured: report.coverage_summary.measured,
              total: report.coverage_summary.total,
            })}
            {" · "}
            {t("triage.elapsed", { seconds: report.elapsed_seconds })}
          </p>
          <table className="w-full text-left text-xs">
            <thead>
              <tr>
                <th className="py-1">{t("triage.pillar")}</th>
                <th className="py-1">{t("triage.specialist")}</th>
                <th className="py-1">{t("triage.status")}</th>
                <th className="py-1">{t("triage.coverageColumn")}</th>
                <th className="py-1">{t("triage.summary")}</th>
              </tr>
            </thead>
            <tbody>
              {report.pillars.map((pillar) => (
                <tr key={pillar.pillar} className="border-t border-white/10">
                  <td className="py-1">{pillar.pillar}</td>
                  <td className="py-1">{pillar.specialist}</td>
                  <td className={`py-1 ${statusTone[pillar.status] ?? ""}`}>{pillar.status}</td>
                  <td className="py-1">{pillar.coverage}</td>
                  <td className="py-1">{pillar.reason ?? pillar.summary}</td>
                </tr>
              ))}
            </tbody>
          </table>
          <p className="text-xs">
            {t("triage.recommended")}: {report.recommended_specialists.join(", ") || t("common.none")}
          </p>
        </GlassSurface>
      )}
    </section>
  );
}
