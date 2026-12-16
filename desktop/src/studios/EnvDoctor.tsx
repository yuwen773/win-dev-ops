import { useCallback, useMemo, useState } from "react";
import { RefreshCw } from "lucide-react";
import { Button, GlassSurface, Input, Spinner } from "../ui/primitives";
import { engine } from "../engine/client";
import { parseEnvAudit } from "../contracts/parse";
import type { SpecialistDraft } from "../execution-drawer/ExecutionDrawer";
import { formatFriendlyTime } from "../copy/triage";
import { useI18n } from "../i18n/useI18n";
import { useAuditCache } from "./AuditCacheContext";

interface EnvDoctorProps {
  onPreviewPlan: (draft: SpecialistDraft) => void;
}

export function EnvDoctor({ onPreviewPlan }: EnvDoctorProps) {
  const { t, language } = useI18n();
  const { env: cached, revisions, setEnvAudit } = useAuditCache();
  const audit = cached?.data ?? null;
  const stale = Boolean(cached && cached.revision < (revisions.env ?? 0));
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [exportInfo, setExportInfo] = useState<{ outDir: string; files: string[] } | null>(null);
  const [beforePath, setBeforePath] = useState("");
  const [afterPath, setAfterPath] = useState("");
  const [diffMarkdown, setDiffMarkdown] = useState<string | null>(null);

  const runAudit = useCallback(async () => {
    setBusy(true);
    setProblem(null);
    try {
      const outcome = await engine.auditSpecialist("env");
      if (outcome.contract_error) throw new Error(outcome.contract_error);
      if (outcome.exit_code !== 0 || !outcome.document) {
        throw new Error(outcome.message ?? `exit ${outcome.exit_code}`);
      }
      const parsed = parseEnvAudit(outcome.document);
      if (!parsed.ok) throw new Error(parsed.message);
      setEnvAudit(parsed.value);
    } catch (cause) {
      setProblem(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  }, [setEnvAudit]);

  const exportBaseline = useCallback(async () => {
    setBusy(true);
    setProblem(null);
    try {
      const res = await engine.envExportBaseline(undefined, true);
      if (res.exit_code !== 0) throw new Error(res.stderr || `exit ${res.exit_code}`);
      setExportInfo({ outDir: res.out_dir, files: res.files });
      if (!beforePath) setBeforePath(`${res.out_dir}\\env-audit-baseline.json`);
    } catch (cause) {
      setProblem(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  }, [beforePath]);

  const compareDiff = useCallback(async () => {
    if (!beforePath.trim() || !afterPath.trim()) return;
    setBusy(true);
    setProblem(null);
    try {
      const res = await engine.envCompareSnapshots(beforePath.trim(), afterPath.trim());
      if (res.exit_code !== 0) throw new Error(res.stderr || `exit ${res.exit_code}`);
      setDiffMarkdown(res.markdown);
    } catch (cause) {
      setProblem(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  }, [afterPath, beforePath]);

  const appExecEntries = useMemo(() => {
    if (!audit) return [];
    return (audit.command_resolution ?? []).flatMap((cmd) =>
      (cmd.candidates ?? [])
        .filter((c) => c.classification === "STORE_REDIRECTOR_STUB" || c.classification === "REAL_MSIX_APP")
        .map((c) => ({ command: cmd.command, ...c })),
    );
  }, [audit]);

  const isOn = (val: unknown) => val === 1 || val === true || val === "1" || val === "true";

  return (
    <section className="mx-auto flex w-full max-w-[1440px] flex-col gap-5 px-6 py-6 lg:px-8">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-lg font-semibold">{t("env.title")}</h1>
          <p className="text-xs text-[var(--lg-muted)]">{t("env.description")}</p>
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
            {busy ? t("common.running") : t("env.runAudit")}
          </Button>
        </div>
      </div>

      {busy && <Spinner aria-label={t("common.running")} />}
      {problem && <p role="alert" className="text-sm text-[var(--wdo-status-red)]">{problem}</p>}

      {audit && (
        <>
          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
            <h2 className="text-sm font-semibold">{t("env.shadowTitle")}</h2>
            {(audit.machine_overrides_user ?? []).length === 0 ? (
              <p className="wdo-badge-green inline-flex w-fit rounded-full px-2.5 py-0.5 text-xs">{t("env.shadowNone")}</p>
            ) : (
              <div className="flex flex-col gap-2 text-xs">
                {audit.machine_overrides_user.map((item) => (
                  <div key={item.command} className="wdo-chip rounded-xl px-3 py-2.5">
                    <div className="font-mono font-semibold">{item.command}</div>
                    <div className="mt-1 break-all">
                      <span className="wdo-badge-yellow rounded px-1.5 py-0.5 text-[11px]">{t("env.machineWinner")}</span>{" "}
                      <span className="font-mono">{item.winner}</span>
                    </div>
                    {item.shadowed.map((sh) => (
                      <div key={sh} className="mt-1 break-all text-[var(--lg-muted)]">
                        <span className="rounded bg-current/10 px-1.5 py-0.5 text-[11px]">{t("env.shadowedUser")}</span>{" "}
                        <span className="font-mono">{sh}</span>
                      </div>
                    ))}
                  </div>
                ))}
              </div>
            )}
          </GlassSurface>

          <div className="grid gap-4 md:grid-cols-2">
            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
              <h2 className="text-sm font-semibold">{t("env.stubsTitle")}</h2>
              <p className="text-xs text-[var(--lg-muted)]">{t("env.stubsHint")}</p>
              {appExecEntries.length === 0 ? (
                <p className="text-xs">{t("common.none")}</p>
              ) : (
                <ul className="flex flex-col gap-2 text-xs">
                  {appExecEntries.map((entry) => {
                    const isStub = entry.classification === "STORE_REDIRECTOR_STUB";
                    const fileName = entry.file.split("\\").pop()?.toLowerCase() ?? "";
                    const canDisable = isStub && (fileName === "python.exe" || fileName === "python3.exe");
                    return (
                      <li key={`${entry.command}-${entry.file}`} className="flex flex-col gap-1 rounded bg-current/5 p-2.5">
                        <div className="flex items-center justify-between gap-2">
                          <span className="font-mono font-medium">
                            {entry.command} · {entry.classification}
                          </span>
                          {canDisable && (
                            <Button
                              size="sm"
                              onClick={() =>
                                onPreviewPlan({
                                  domain: "env",
                                  plan: {
                                    plan_name: `disable_stub_${fileName}`,
                                    actions: [{ type: "disable_windowsapps_python_stub", alias_name: fileName }],
                                  },
                                })
                              }
                            >
                              {t("env.stubDisable")}
                            </Button>
                          )}
                        </div>
                        <span className="break-all font-mono text-[11px] text-[var(--lg-muted)]">
                          → {entry.reparse_target ?? t("common.unknown")}
                        </span>
                      </li>
                    );
                  })}
                </ul>
              )}
            </GlassSurface>

            <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
              <div>
                <h2 className="text-sm font-semibold">{t("env.switchesTitle")}</h2>
                <p className="text-xs text-[var(--lg-muted)]">{t("env.betaUtf8Note")}</p>
              </div>
              <div className="flex flex-col gap-2 text-xs">
                <div className="flex items-center justify-between gap-2 rounded bg-current/5 px-3 py-2">
                  <span>PYTHONUTF8 (User): <strong>{isOn(audit.switches.pythonutf8_user) ? t("env.on1") : t("env.offState")}</strong></span>
                  <Button
                    size="sm"
                    onClick={() =>
                      onPreviewPlan({
                        domain: "env",
                        plan: {
                          plan_name: "toggle_pythonutf8",
                          actions: isOn(audit.switches.pythonutf8_user)
                            ? [{ type: "remove_env_var", scope: "User", name: "PYTHONUTF8" }]
                            : [{ type: "set_env_var", scope: "User", name: "PYTHONUTF8", value: "1" }],
                        },
                      })
                    }
                  >
                    {isOn(audit.switches.pythonutf8_user) ? t("env.setOff") : t("env.setOn1")}
                  </Button>
                </div>
                <div className="flex items-center justify-between gap-2 rounded bg-current/5 px-3 py-2">
                  <span>Git core.quotepath: <strong>{audit.git.core_quotepath ?? t("common.unknown")}</strong></span>
                  <Button
                    size="sm"
                    onClick={() =>
                      onPreviewPlan({
                        domain: "env",
                        plan: {
                          plan_name: "git_quotepath_false",
                          actions: [{ type: "set_git_config", key: "core.quotepath", value: "false" }],
                        },
                      })
                    }
                  >
                    {t("env.setFalse")}
                  </Button>
                </div>
                <div className="flex items-center justify-between gap-2 rounded bg-current/5 px-3 py-2">
                  <span>{t("env.longPathsLabel")}: <strong>{isOn(audit.switches.long_paths_enabled) ? "ON" : t("env.offState")}</strong></span>
                  <Button
                    size="sm"
                    onClick={() =>
                      onPreviewPlan({
                        domain: "env",
                        plan: {
                          plan_name: "toggle_long_paths",
                          actions: [{ type: "set_long_paths", enabled: isOn(audit.switches.long_paths_enabled) ? 0 : 1 }],
                        },
                      })
                    }
                  >
                    {isOn(audit.switches.long_paths_enabled) ? t("env.disable") : t("env.enable")}
                  </Button>
                </div>
                <div className="flex items-center justify-between gap-2 rounded bg-current/5 px-3 py-2">
                  <span>{t("env.devModeLabel")}: <strong>{isOn(audit.switches.dev_mode_enabled) ? "ON" : t("env.offState")}</strong></span>
                  <Button
                    size="sm"
                    onClick={() =>
                      onPreviewPlan({
                        domain: "env",
                        plan: {
                          plan_name: "toggle_dev_mode",
                          actions: [{ type: "set_developer_mode", enabled: isOn(audit.switches.dev_mode_enabled) ? 0 : 1 }],
                        },
                      })
                    }
                  >
                    {isOn(audit.switches.dev_mode_enabled) ? t("env.disable") : t("env.enable")}
                  </Button>
                </div>
              </div>
            </GlassSurface>
          </div>

          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
            <h2 className="text-sm font-semibold">{t("env.pathTopologyTitle")}</h2>
            {(["machine", "user"] as const).map((planeKey) => {
              const plane = audit.path_topology[planeKey];
              return (
                <div key={planeKey} className="flex flex-col gap-1.5">
                  <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
                    <strong>{t("env.pathPlane", { scope: plane.scope, count: plane.entry_count, dead: plane.dead_count, dup: plane.duplicate_count })}</strong>
                    <span className={`rounded-full px-2 py-0.5 text-[11px] font-medium ${plane.registry_kind === "ExpandString" ? "wdo-badge-green" : "wdo-badge-yellow"}`}>
                      {t("env.kindLabel", { kind: plane.registry_kind })}
                    </span>
                  </div>
                  <div className="max-h-44 overflow-y-auto rounded bg-current/5 p-2 font-mono text-[11px]">
                    {plane.entries.map((e) => (
                      <div key={`${planeKey}-${e.index}-${e.raw}`} className="flex items-center justify-between gap-2 border-b border-current/5 py-1">
                        <span className={`break-all ${!e.exists ? "text-[var(--wdo-status-red)]" : ""}`}>
                          [{e.index}] {e.raw} {!e.exists ? t("env.deadMark") : ""} {e.protected ? t("env.protectedMark") : ""}
                        </span>
                        {!e.exists && !e.protected && (
                          <Button
                            size="sm"
                            onClick={() =>
                              onPreviewPlan({
                                domain: "env",
                                plan: {
                                  plan_name: "remove_dead_path",
                                  actions: [{ type: "path_remove_entry", scope: plane.scope, entry: e.raw }],
                                },
                              })
                            }
                          >
                            {t("env.removeEntry")}
                          </Button>
                        )}
                      </div>
                    ))}
                  </div>
                </div>
              );
            })}
          </GlassSurface>

          <GlassSurface variant="regular" className="wdo-card flex flex-col gap-2 p-4">
            <h2 className="text-sm font-semibold">{t("env.deadVarsTitle")}</h2>
            <p className="text-xs text-[var(--lg-muted)]">
              {t("env.redactedSummary", {
                machine: audit.env_hygiene.redacted_secret_counts.Machine,
                user: audit.env_hygiene.redacted_secret_counts.User,
              })}
            </p>
            {(audit.env_hygiene.dead_env_vars ?? []).length === 0 ? (
              <p className="text-xs">{t("common.none")}</p>
            ) : (
              <ul className="flex flex-col gap-1.5 text-xs">
                {audit.env_hygiene.dead_env_vars.map((v) => (
                  <li key={`${v.scope}-${v.name}`} className="flex items-center justify-between gap-2 rounded bg-current/5 px-3 py-1.5">
                    <span className="break-all font-mono">[{v.scope}] {v.name} = {v.value}</span>
                    <Button
                      size="sm"
                      onClick={() =>
                        onPreviewPlan({
                          domain: "env",
                          plan: {
                            plan_name: `remove_dead_env_${v.name}`,
                            actions: [{ type: "remove_env_var", scope: v.scope, name: v.name }],
                          },
                        })
                      }
                    >
                      {t("env.removeEntry")}
                    </Button>
                  </li>
                ))}
              </ul>
            )}
          </GlassSurface>
        </>
      )}

      <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 className="text-sm font-semibold">{t("env.baselineTitle")}</h2>
          <Button size="sm" onClick={() => void exportBaseline()} disabled={busy}>
            {t("env.exportBaseline")}
          </Button>
        </div>
        {exportInfo && (
          <p className="wdo-badge-green break-all rounded-lg px-2.5 py-1.5 text-xs">
            {exportInfo.outDir} ({exportInfo.files.join(", ")})
          </p>
        )}
        <div className="grid gap-2 md:grid-cols-2">
          <Input
            value={beforePath}
            onValueChange={setBeforePath}
            placeholder={t("env.beforePath")}
            aria-label={t("env.beforePath")}
          />
          <Input
            value={afterPath}
            onValueChange={setAfterPath}
            placeholder={t("env.afterPath")}
            aria-label={t("env.afterPath")}
          />
        </div>
        <div>
          <Button size="sm" onClick={() => void compareDiff()} disabled={busy || !beforePath.trim() || !afterPath.trim()}>
            {t("env.compare")}
          </Button>
        </div>
        {diffMarkdown && (
          <pre className="max-h-64 overflow-auto whitespace-pre-wrap rounded-xl bg-current/5 p-3 font-mono text-xs">{diffMarkdown}</pre>
        )}
      </GlassSurface>
    </section>
  );
}
