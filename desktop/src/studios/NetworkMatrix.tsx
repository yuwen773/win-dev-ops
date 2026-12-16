import { useCallback, useMemo, useState } from "react";
import { RefreshCw } from "lucide-react";
import { Button, GlassSurface, Input, Spinner } from "../ui/primitives";
import { engine } from "../engine/client";
import { parseNetworkAudit } from "../contracts/parse";
import type { SpecialistDraft } from "../execution-drawer/ExecutionDrawer";
import { formatFriendlyTime } from "../copy/triage";
import { useI18n } from "../i18n/useI18n";
import { useAuditCache } from "./AuditCacheContext";

interface NetworkMatrixProps {
  onPreviewPlan: (draft: SpecialistDraft) => void;
}

interface ParsedBssRow {
  ssid: string;
  bssid: string;
  band: string;
  channel: string;
  width: string;
  rssi: string;
  phy: string;
  roam: string;
}

function parseWifiScan(raw: string | null): ParsedBssRow[] {
  if (!raw) return [];
  const rows: ParsedBssRow[] = [];
  for (const line of raw.split(/\r?\n/)) {
    if (!line.startsWith("SSID=")) continue;
    const parts = line.split("|").map((p) => p.trim());
    if (parts.length < 8) continue;
    rows.push({
      ssid: parts[0].replace(/^SSID=/, "").trim(),
      bssid: parts[1].replace(/^BSSID=/, "").trim(),
      band: parts[2],
      channel: parts[3].replace(/^Ch=/, "").trim(),
      width: parts[4],
      rssi: parts[5],
      phy: parts[6],
      roam: parts[7].replace(/^11kvr=/, "").trim(),
    });
  }
  return rows;
}

export function NetworkMatrix({ onPreviewPlan }: NetworkMatrixProps) {
  const { t, language } = useI18n();
  const { network: cached, revisions, setNetworkAudit } = useAuditCache();
  const audit = cached?.data ?? null;
  const stale = Boolean(cached && cached.revision < (revisions.network ?? 0));
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [profileName, setProfileName] = useState("");

  const runAudit = useCallback(async () => {
    setBusy(true);
    setProblem(null);
    try {
      const outcome = await engine.auditSpecialist("network");
      if (outcome.contract_error) throw new Error(outcome.contract_error);
      if (outcome.exit_code !== 0 || !outcome.document) {
        throw new Error(outcome.message ?? `exit ${outcome.exit_code}`);
      }
      const parsed = parseNetworkAudit(outcome.document);
      if (!parsed.ok) throw new Error(parsed.message);
      setNetworkAudit(parsed.value);
    } catch (cause) {
      setProblem(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  }, [setNetworkAudit]);

  const bssRows = useMemo(() => parseWifiScan(audit?.wifi_scan ?? null), [audit]);

  const activePlaneCount = useMemo(() => {
    if (!audit) return 0;
    let count = 0;
    if ((audit.tun_adapters ?? []).length > 0) count++;
    if (audit.wininet?.enabled || audit.wininet?.pac_configured) count++;
    if (audit.winhttp && !/Direct access/i.test(audit.winhttp)) count++;
    if ((audit.proxy_variables?.User?.length ?? 0) + (audit.proxy_variables?.Machine?.length ?? 0) > 0) count++;
    return count;
  }, [audit]);

  return (
    <section className="mx-auto flex w-full max-w-[1440px] flex-col gap-5 px-6 py-6 lg:px-8">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-lg font-semibold">{t("net.title")}</h1>
          <p className="text-xs text-[var(--lg-muted)]">{t("net.description")}</p>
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
          <Button size="sm" variant="filled" onClick={() => void runAudit()} disabled={busy}>
            {busy ? t("common.running") : t("net.runAudit")}
          </Button>
        </div>
      </div>

      {busy && <Spinner aria-label={t("common.running")} />}
      {problem && <p role="alert" className="text-sm text-[var(--wdo-status-red)]">{problem}</p>}

      {audit && (
        <>
          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h2 className="text-sm font-semibold">{t("net.planesTitle")}</h2>
              <span className={`rounded-full px-2.5 py-0.5 text-xs font-medium ${activePlaneCount > 1 ? "wdo-badge-yellow" : "wdo-badge-green"}`}>
                {t("net.activePlanes", { count: activePlaneCount })} {activePlaneCount > 1 ? t("net.overlapConflict") : ""}
              </span>
            </div>
            <div className="grid gap-3 md:grid-cols-2 text-xs">
              <div className="rounded bg-current/5 p-3">
                <div className="font-semibold">{t("net.plane1")}</div>
                {(audit.tun_adapters ?? []).length === 0 ? (
                  <p className="mt-1 text-[var(--lg-muted)]">{t("common.none")}</p>
                ) : (
                  <ul className="mt-1 flex flex-col gap-1">
                    {audit.tun_adapters.map((tun) => (
                      <li key={tun.Name} className="font-mono">
                        {tun.Name} ({tun.InterfaceDescription}) · {tun.Status}
                      </li>
                    ))}
                  </ul>
                )}
              </div>
              <div className="rounded bg-current/5 p-3">
                <div className="font-semibold">{t("net.plane2")}</div>
                <p className="mt-1 font-mono">
                  Enabled={String(audit.wininet.enabled)} · ProxyConfigured={String(audit.wininet.proxy_configured)} · PAC={String(audit.wininet.pac_configured)}
                </p>
              </div>
              <div className="rounded bg-current/5 p-3">
                <div className="font-semibold">{t("net.plane3")}</div>
                <p className="mt-1 break-all font-mono">{audit.winhttp}</p>
              </div>
              <div className="flex flex-col justify-between gap-2 rounded bg-current/5 p-3">
                <div>
                  <div className="font-semibold">{t("net.plane4")}</div>
                  <p className="mt-1 font-mono">
                    {t("drawer.scopeUser")}: {audit.proxy_variables.User.length > 0 ? audit.proxy_variables.User.join(", ") : t("common.none")}
                  </p>
                  <p className="font-mono">
                    {t("drawer.scopeAdmin")} / Machine: {audit.proxy_variables.Machine.length > 0 ? audit.proxy_variables.Machine.join(", ") : t("common.none")}
                  </p>
                </div>
                {audit.proxy_variables.User.length > 0 && (
                  <div>
                    <Button
                      size="sm"
                      onClick={() =>
                        onPreviewPlan({
                          domain: "network",
                          plan: { actions: [{ type: "clear_user_proxy_env" }] },
                        })
                      }
                    >
                      {t("net.clearUserProxy")}
                    </Button>
                  </div>
                )}
              </div>
            </div>
          </GlassSurface>

          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
            <h2 className="text-sm font-semibold">{t("net.profilesTitle")}</h2>
            <div className="flex flex-wrap gap-2">
              {(audit.profiles ?? []).length === 0 ? (
                <p className="text-xs text-[var(--lg-muted)]">{t("common.none")}</p>
              ) : (
                audit.profiles.map((prof) => (
                  <div key={prof} className="flex items-center gap-2 rounded bg-current/5 px-3 py-1.5 text-xs">
                    <span className="font-mono font-medium">{prof}</span>
                    <Button
                      size="sm"
                      onClick={() =>
                        onPreviewPlan({
                          domain: "network",
                          plan: { actions: [{ type: "switch_profile", name: prof }] },
                        })
                      }
                    >
                      {t("net.profileApply")}
                    </Button>
                  </div>
                ))
              )}
            </div>
            <div className="flex flex-wrap items-center gap-2">
              <div className="min-w-[220px] flex-1">
                <Input
                  value={profileName}
                  onValueChange={setProfileName}
                  placeholder={t("net.profileName")}
                  aria-label={t("net.profileName")}
                />
              </div>
              <Button
                size="sm"
                disabled={!profileName.trim()}
                onClick={() =>
                  onPreviewPlan({
                    domain: "network",
                    plan: {
                      actions: [
                        {
                          type: "save_profile",
                          name: profileName.trim(),
                          add_current_matchers: true,
                        },
                      ],
                    },
                  })
                }
              >
                {t("net.profileSave")}
              </Button>
            </div>
          </GlassSurface>

          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
            <h2 className="text-sm font-semibold">{t("net.wifiTitle")}</h2>
            {bssRows.length > 0 ? (
              <div className="max-h-72 overflow-auto">
                <table className="w-full text-left text-xs tabular-nums">
                  <thead>
                    <tr className="border-b border-current/10 text-[var(--lg-muted)]">
                      <th className="py-1 pr-2">SSID</th>
                      <th className="py-1 pr-2">BSSID</th>
                      <th className="py-1 pr-2">{t("net.band")}</th>
                      <th className="py-1 pr-2">{t("net.channel")}</th>
                      <th className="py-1 pr-2">{t("net.width")}</th>
                      <th className="py-1 pr-2">RSSI</th>
                      <th className="py-1 pr-2">PHY</th>
                      <th className="py-1">802.11k/v/r</th>
                    </tr>
                  </thead>
                  <tbody>
                    {bssRows.map((row) => (
                      <tr key={`${row.bssid}-${row.channel}`} className="border-b border-current/5 font-mono">
                        <td className="py-1 pr-2">{row.ssid}</td>
                        <td className="py-1 pr-2">{row.bssid}</td>
                        <td className="py-1 pr-2">{row.band}</td>
                        <td className="py-1 pr-2">{row.channel}</td>
                        <td className="py-1 pr-2">{row.width}</td>
                        <td className="py-1 pr-2">{row.rssi}</td>
                        <td className="py-1 pr-2">{row.phy}</td>
                        <td className="py-1">{row.roam}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <pre className="max-h-56 overflow-auto whitespace-pre-wrap text-xs">{audit.wifi_scan ?? t("common.none")}</pre>
            )}
          </GlassSurface>
        </>
      )}
    </section>
  );
}
