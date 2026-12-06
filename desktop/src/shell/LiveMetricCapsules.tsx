import { useEffect, useState } from "react";
import type { TriageReport } from "../contracts/types";
import { subscribeLiveMetrics, type LiveMetrics } from "../engine/client";
import { useI18n } from "../i18n/useI18n";
import { formatBytes } from "../lib/format";

function usedPercent(total?: number | null, available?: number | null) {
  return total && available != null ? `${Math.round(100 * (total - available) / total)}%` : null;
}

export function LiveMetricCapsules({ report }: { report: TriageReport | null }) {
  const { t } = useI18n();
  const [sample, setSample] = useState<LiveMetrics | null>(null);

  useEffect(() => {
    let active = true;
    void subscribeLiveMetrics(value => { if (active) setSample(value); }).catch(() => {
      if (active) setSample(null);
    });
    return () => { active = false; };
  }, []);

  const unknown = t("common.unknown");
  const overlay = sample?.power_overlay_guid;
  const power = overlay === "00000000-0000-0000-0000-000000000000" ? t("metrics.balanced")
    : overlay === "961cc777-2547-4f9d-8174-7d86181b8a7a" ? t("metrics.efficiency")
    : overlay === "ded574b5-45a0-4f42-8737-46345c09c238" ? t("metrics.performance")
    : overlay ?? unknown;
  const capsules = [
    { pillar: "Performance", label: t("metrics.ram"), value: usedPercent(sample?.memory_total_bytes, sample?.memory_available_bytes) ?? unknown },
    { pillar: "Performance", label: t("metrics.commit"), value: formatBytes(sample?.commit_bytes ?? null, unknown) },
    { pillar: "Performance", label: t("metrics.nonpaged"), value: formatBytes(sample?.nonpaged_bytes ?? null, unknown) },
    { pillar: "Storage", label: sample?.disk_drive ?? t("metrics.disk"), value: formatBytes(sample?.disk_available_bytes ?? null, unknown) },
    { pillar: "Network", label: t("metrics.tunnels"), value: sample?.active_tunnel_interfaces ?? unknown },
    { pillar: "Performance", label: t("metrics.power"), value: power },
  ];
  return (
    <ul className="flex min-w-0 flex-wrap items-center gap-1.5 text-xs" aria-label={t("metrics.group")}>
      {capsules.map(({ label, value, pillar }) => {
        const status = report?.pillars.find(item => item.pillar === pillar)?.status;
        return (
          <li key={label} className="flex items-center gap-1.5 rounded-full border border-current/20 px-2 py-1" title={`${label} ${value}`}>
            <span className="text-[var(--lg-muted)]">{label}</span>
            <span className="max-w-36 truncate font-medium tabular-nums" style={{ color: status ? `var(--wdo-status-${status.toLowerCase()}, currentColor)` : undefined }}>{value}</span>
          </li>
        );
      })}
    </ul>
  );
}
