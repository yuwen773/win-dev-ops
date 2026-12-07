import { useEffect, useRef } from "react";
import type { TriageReport, TriageStatus } from "../contracts/types";
import { useI18n } from "../i18n/useI18n";
import { usePreferences } from "../shell/PreferencesContext";
import { GlassSurface } from "../ui/primitives";
import type { HistoryEntry } from "./useTriage";

const dimensions = [
  ["Storage", "nav.storage"], ["Network", "nav.network"], ["Apps", "nav.apps"],
  ["Performance", "nav.performance"], ["Environment", "nav.environment"],
] as const;

const radii: Partial<Record<TriageStatus, number>> = { RED: 1 / 3, YELLOW: 2 / 3, GREEN: 1 };

function point(index: number, fraction: number) {
  const angle = index * Math.PI * 2 / dimensions.length - Math.PI / 2;
  return [210 + Math.cos(angle) * 92 * fraction, 143 + Math.sin(angle) * 92 * fraction] as const;
}

function polygon(context: CanvasRenderingContext2D, fractions: number[]) {
  context.beginPath();
  fractions.forEach((fraction, index) => {
    const [x, y] = point(index, fraction);
    if (index === 0) context.moveTo(x, y);
    else context.lineTo(x, y);
  });
  context.closePath();
}

export function TriageRadar({ report }: { report: TriageReport }) {
  const { t } = useI18n();
  const { theme } = usePreferences();
  const canvas = useRef<HTMLCanvasElement>(null);
  const statuses = dimensions.map(([name]) => report.pillars.find(pillar => pillar.pillar === name)?.status);

  useEffect(() => {
    const element = canvas.current;
    const context = element?.getContext("2d");
    if (!element || !context) return;
    const css = getComputedStyle(element);
    context.clearRect(0, 0, 420, 280);
    context.strokeStyle = css.getPropertyValue("--wdo-graph-grid").trim();
    for (const ring of [1 / 3, 2 / 3, 1]) {
      polygon(context, dimensions.map(() => ring));
      context.stroke();
    }
    dimensions.forEach(([, label], index) => {
      const [endX, endY] = point(index, 1);
      const [x, y] = point(index, 1.26);
      context.beginPath();
      context.moveTo(210, 143);
      context.lineTo(endX, endY);
      context.stroke();
      context.font = "13px system-ui";
      context.textAlign = "center";
      context.textBaseline = "middle";
      context.fillStyle = css.getPropertyValue("--wdo-graph-text").trim();
      context.fillText(t(label), x, y);
    });
    const fractions = dimensions.map(([name]) => {
      const status = report.pillars.find(pillar => pillar.pillar === name)?.status;
      return status ? radii[status] : undefined;
    });
    if (fractions.every(fraction => fraction !== undefined)) {
      polygon(context, fractions);
      context.fillStyle = css.getPropertyValue("--wdo-graph-fill").trim();
      context.fill();
    }
    fractions.forEach((fraction, index) => {
      if (fraction === undefined) return;
      const [x, y] = point(index, fraction);
      context.beginPath();
      context.arc(x, y, 4, 0, 2 * Math.PI);
      context.fillStyle = css.getPropertyValue(`--wdo-status-${statuses[index]?.toLowerCase()}`).trim();
      context.fill();
    });
  }, [report, t, theme]);

  return (
    <GlassSurface variant="regular" className="wdo-card p-4">
      <h2 className="text-sm font-semibold">{t("triage.radar")}</h2>
      <canvas className="mx-auto block h-auto max-w-full" width={420} height={280} ref={canvas} aria-hidden="true" />
    </GlassSurface>
  );
}

export function TriageTrend({ history }: { history: HistoryEntry[] }) {
  const { t, language } = useI18n();
  const chronological = [...history].reverse();
  const formatDate = new Intl.DateTimeFormat(language, { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
  const time = (record: HistoryEntry) => {
    const date = new Date(record.recordedAt);
    return Number.isFinite(date.valueOf()) ? formatDate.format(date) : record.recordedAt;
  };
  return (
    <GlassSurface variant="regular" className="wdo-card flex flex-col justify-between gap-3 p-5">
      <div className="flex items-center justify-between gap-2">
        <h2 className="text-sm font-semibold">{t("triage.trend")}</h2>
        <span className="text-xs text-[var(--lg-muted)]">{t("triage.historyCount", { count: history.length })}</span>
      </div>
      {history.length < 2 ? (
        <div className="flex flex-1 flex-col items-center justify-center gap-2 rounded-xl bg-current/5 px-4 py-8 text-center">
          <p className="max-w-xs text-xs text-[var(--lg-muted)]">
            {t("triage.trendNeedMore", { count: history.length })}
          </p>
        </div>
      ) : (
        <>
          <div className="flex flex-col gap-2.5">
            {dimensions.map(([name, label]) => (
              <div className="grid grid-cols-[6.5rem_minmax(0,1fr)] items-center gap-2.5 text-xs" key={name}>
                <span className="truncate">{t(label)}</span>
                <div className="grid gap-1" style={{ gridTemplateColumns: `repeat(${history.length}, minmax(4px, 1fr))` }}>
                  {chronological.map((entry, index) => {
                    const status = entry.report.pillars.find(pillar => pillar.pillar === name)?.status ?? "UNKNOWN";
                    return (
                      <span
                        key={`${entry.recordedAt}-${index}`}
                        className="h-2.5 rounded-full"
                        style={{ backgroundColor: `var(--wdo-status-${status.toLowerCase()}, var(--wdo-status-unknown))` }}
                        title={`${time(entry)} · ${status} · ${entry.engineVersion}`}
                        role="img"
                        aria-label={`${time(entry)} · ${status}`}
                      />
                    );
                  })}
                </div>
              </div>
            ))}
          </div>
          <div className="flex flex-wrap justify-between gap-2 text-[11px] text-[var(--lg-muted)]">
            <span>{time(chronological[0])}</span>
            <span>{time(history[0])}</span>
          </div>
        </>
      )}
    </GlassSurface>
  );
}
