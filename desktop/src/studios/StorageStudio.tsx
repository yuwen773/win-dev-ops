import { useCallback, useState } from "react";
import { Button, GlassSurface, Input, Segmented, Spinner } from "../ui/primitives";
import { engine } from "../engine/client";
import { parseStorageAudit } from "../contracts/parse";
import { describeFinding } from "../copy/storage";
import type { StorageAudit } from "../contracts/types";
import { formatBytes } from "../lib/format";
import { useI18n } from "../i18n/useI18n";

export interface StorageStudioProps {
  onDraftReady: (draftPath: string) => void;
}

export function StorageStudio({ onDraftReady }: StorageStudioProps) {
  const { t, language } = useI18n();
  const unknown = t("common.unknown");
  const [audit, setAudit] = useState<StorageAudit | null>(null);
  const [running, setRunning] = useState(false);
  const [problem, setProblem] = useState<{ message: string; unsupported: boolean } | null>(null);
  const [path, setPath] = useState("");
  const [disposition, setDisposition] = useState<"quarantine" | "permanent">("quarantine");
  const [drafting, setDrafting] = useState(false);
  const [draftProblem, setDraftProblem] = useState<string | null>(null);

  const runAudit = useCallback(async () => {
    setRunning(true);
    setProblem(null);
    try {
      const outcome = await engine.runStorageAudit();
      if (outcome.document === null) {
        setAudit(null);
        setProblem({ message: outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
        return;
      }
      const parsed = parseStorageAudit(outcome.document);
      if (!parsed.ok) {
        setAudit(null);
        setProblem({ message: parsed.message, unsupported: parsed.kind === "unsupported_version" });
        return;
      }
      setAudit(parsed.value);
    } catch (cause) {
      setAudit(null);
      setProblem({ message: cause instanceof Error ? cause.message : String(cause), unsupported: false });
    } finally {
      setRunning(false);
    }
  }, []);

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

  return (
    <section className="flex flex-col gap-4 p-4">
      <header className="flex items-center gap-3">
        <h1 className="text-base font-semibold">{t("storage.title")}</h1>
        <Button onClick={runAudit} disabled={running} loading={running}>
          {running ? t("common.running") : t("storage.runAudit")}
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
      {!audit && !problem && <p className="text-sm">{t("storage.empty")}</p>}
      {audit && (
        <GlassSurface variant="regular" className="flex flex-col gap-3 p-3">
          <p className="text-xs">{t("storage.collectedAt", { time: audit.collected_at })}</p>
          <p className="text-xs">
            {t("storage.coverage")}: volumes={audit.coverage.volumes} cache_backflow={audit.coverage.cache_backflow}{" "}
            native_config={audit.coverage.native_config} git_worktrees={audit.coverage.git_worktrees}
          </p>
          <table className="w-full text-left text-xs">
            <thead>
              <tr>
                <th className="py-1">{t("storage.drive")}</th>
                <th className="py-1">{t("storage.total")}</th>
                <th className="py-1">{t("storage.available")}</th>
                <th className="py-1">{t("storage.collectionStatus")}</th>
              </tr>
            </thead>
            <tbody>
              {audit.volumes.map((volume) => (
                <tr key={volume.drive_letter} className="border-t border-white/10">
                  <td className="py-1">{volume.drive_letter}</td>
                  <td className="py-1">{formatBytes(volume.total_bytes, unknown)}</td>
                  <td className="py-1">{formatBytes(volume.available_bytes, unknown)}</td>
                  <td className="py-1">{volume.collection_status}</td>
                </tr>
              ))}
            </tbody>
          </table>
          <h2 className="text-sm font-semibold">{t("storage.findings")}</h2>
          {audit.findings.length === 0 && <p className="text-xs">{t("common.none")}</p>}
          <ul className="flex flex-col gap-2 text-xs">
            {audit.findings.map((finding, index) => {
              const copy = describeFinding(finding.type, language);
              return (
                <li key={`${finding.type}-${index}`} className="border-t border-white/10 pt-2">
                  <p className="font-semibold">
                    {copy.title} · {finding.severity}
                  </p>
                  <p>{copy.explanation}</p>
                  <p>{copy.risk}</p>
                  <p>{copy.reversibility}</p>
                </li>
              );
            })}
          </ul>
          <h2 className="text-sm font-semibold">{t("storage.nativeConfigs")}</h2>
          <table className="w-full text-left text-xs">
            <thead>
              <tr>
                <th className="py-1">{t("storage.tool")}</th>
                <th className="py-1">{t("storage.envVar")}</th>
                <th className="py-1">{t("storage.configPath")}</th>
                <th className="py-1">{t("storage.configStatus")}</th>
              </tr>
            </thead>
            <tbody>
              {audit.native_configs.map((config) => (
                <tr key={`${config.tool}-${config.env_var}`} className="border-t border-white/10">
                  <td className="py-1">{config.tool}</td>
                  <td className="py-1">{config.env_var}</td>
                  <td className="py-1 break-all">{config.config_path ?? unknown}</td>
                  <td className="py-1">{config.status}</td>
                </tr>
              ))}
            </tbody>
          </table>
          <h2 className="text-sm font-semibold">{t("storage.worktrees")}</h2>
          <table className="w-full text-left text-xs">
            <thead>
              <tr>
                <th className="py-1">{t("storage.repository")}</th>
                <th className="py-1">{t("storage.branch")}</th>
                <th className="py-1">{t("storage.worktreeStatus")}</th>
                <th className="py-1">{t("storage.dirtyFiles")}</th>
                <th className="py-1">{t("storage.locked")}</th>
              </tr>
            </thead>
            <tbody>
              {audit.worktrees.map((worktree) => (
                <tr key={worktree.path} className="border-t border-white/10">
                  <td className="py-1">{worktree.repository}</td>
                  <td className="py-1">{worktree.branch}</td>
                  <td className="py-1">{worktree.status}</td>
                  <td className="py-1">{worktree.dirty_files ?? unknown}</td>
                  <td className="py-1">{worktree.is_locked ? t("common.yes") : t("common.no")}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </GlassSurface>
      )}
      <GlassSurface variant="regular" className="flex flex-col gap-3 p-3">
        <h2 className="text-sm font-semibold">{t("storage.draft")}</h2>
        <label className="flex flex-col gap-1 text-xs">
          {t("storage.draftPath")}
          <Input value={path} onValueChange={setPath} placeholder="C:\Users\...\sample.txt" />
        </label>
        <p className="text-xs">{t("storage.draftPathHint")}</p>
        <div className="flex items-center gap-3">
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
        {draftProblem && <p className="text-sm">{draftProblem}</p>}
        <div>
          <Button variant="filled" onClick={buildDraft} disabled={drafting || path.trim().length === 0}>
            {drafting ? t("common.running") : t("storage.preview")}
          </Button>
        </div>
      </GlassSurface>
    </section>
  );
}
