import { useState } from "react";
import { check, type Update } from "@tauri-apps/plugin-updater";
import { Button, GlassSurface, Segmented, Switch } from "../ui/primitives";
import { usePreferences, type Theme } from "../shell/PreferencesContext";
import { useI18n } from "../i18n/useI18n";
import type { Language } from "../i18n/dict";
import type { RuntimeHealth } from "../engine/client";

export interface SettingsStudioProps {
  closeToTray: boolean | null;
  trayProblem: string | null;
  onChangeCloseToTray: (next: boolean) => void;
  onChangeLanguage: (next: Language) => void;
  health: RuntimeHealth | null;
  healthProblem: string | null;
  onRedetect: () => void;
}

export function SettingsStudio({
  closeToTray,
  trayProblem,
  onChangeCloseToTray,
  onChangeLanguage,
  health,
  healthProblem,
  onRedetect,
}: SettingsStudioProps) {
  const { t } = useI18n();
  const { theme, language, reduceTransparency, setTheme, setReduceTransparency } = usePreferences();
  const [updateBusy, setUpdateBusy] = useState(false);
  const [available, setAvailable] = useState<Update | null>(null);
  const [updateStatus, setUpdateStatus] = useState<string | null>(null);
  const [updateError, setUpdateError] = useState<string | null>(null);

  const checkUpdates = async () => {
    setUpdateBusy(true); setUpdateError(null); setUpdateStatus(null); setAvailable(null);
    try {
      const update = await check();
      if (update) {
        setAvailable(update);
        setUpdateStatus(t("settings.updateAvailable", { version: update.version }));
      } else {
        setUpdateStatus(t("settings.upToDate"));
      }
    } catch (cause) {
      setUpdateError(t("settings.updateFailed", { message: cause instanceof Error ? cause.message : String(cause) }));
    } finally { setUpdateBusy(false); }
  };

  const installUpdate = async () => {
    if (!available) return;
    setUpdateBusy(true); setUpdateError(null);
    try {
      setUpdateStatus(t("settings.updateInstalling"));
      await available.downloadAndInstall();
      setUpdateStatus(t("settings.updateInstalled"));
    } catch (cause) {
      setUpdateError(t("settings.updateFailed", { message: cause instanceof Error ? cause.message : String(cause) }));
    } finally { setUpdateBusy(false); }
  };

  return (
    <section className="mx-auto flex w-full max-w-3xl flex-col gap-5 px-6 py-6">
      <header className="flex flex-col gap-1">
        <h1 className="text-lg font-semibold">{t("settings.title")}</h1>
        <p className="text-xs text-[var(--lg-muted)]">{t("settings.description")}</p>
      </header>

      <GlassSurface variant="regular" className="wdo-card flex flex-col gap-4 p-5">
        <h2 className="text-sm font-semibold">{t("settings.appearance")}</h2>

        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-current/10 pb-3">
          <span className="text-sm">{t("toolbar.theme")}</span>
          <Segmented
            size="sm"
            value={theme}
            onValueChange={(value) => setTheme(value as Theme)}
            items={[
              { value: "dark", label: t("toolbar.theme.dark") },
              { value: "light", label: t("toolbar.theme.light") },
            ]}
          />
        </div>

        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-current/10 pb-3">
          <span className="text-sm">{t("toolbar.language")}</span>
          <Segmented
            size="sm"
            value={language}
            onValueChange={(value) => onChangeLanguage(value as Language)}
            items={[
              { value: "zh-CN", label: "中文" },
              { value: "en-US", label: "English" },
            ]}
          />
        </div>

        <div className="flex items-start justify-between gap-4">
          <div className="flex flex-col gap-0.5">
            <span className="text-sm">{t("toolbar.reduceTransparency")}</span>
            <span className="text-xs text-[var(--lg-muted)]">{t("settings.reduceHint")}</span>
          </div>
          <Switch
            checked={reduceTransparency}
            onCheckedChange={setReduceTransparency}
            aria-label={t("toolbar.reduceTransparency")}
          />
        </div>
      </GlassSurface>

      <GlassSurface variant="regular" className="wdo-card flex flex-col gap-4 p-5">
        <h2 className="text-sm font-semibold">{t("settings.windowTray")}</h2>
        <div className="flex items-start justify-between gap-4">
          <div className="flex flex-col gap-0.5">
            <span className="text-sm">{t("tray.closeToTray")}</span>
            <span className="text-xs text-[var(--lg-muted)]">{t("settings.trayHint")}</span>
          </div>
          <Switch
            checked={closeToTray === true}
            disabled={closeToTray === null}
            onCheckedChange={onChangeCloseToTray}
            aria-label={t("tray.closeToTray")}
          />
        </div>
        {trayProblem && <p role="alert" className="text-xs text-[var(--wdo-status-red)]">{trayProblem}</p>}
      </GlassSurface>

      <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-5">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 className="text-sm font-semibold">{t("settings.runtime")}</h2>
          <Button size="sm" onClick={onRedetect}>
            {t("runtime.redetect")}
          </Button>
        </div>
        {healthProblem && <p role="alert" className="text-xs text-[var(--wdo-status-red)]">{healthProblem}</p>}
        <div className="flex items-center gap-2 text-sm">
          <span
            className={`h-2.5 w-2.5 shrink-0 rounded-full ${health?.supported ? "bg-emerald-400" : "bg-amber-400"}`}
          />
          <span>
            {health?.supported
              ? t("runtime.ready", { version: health.version ?? "—" })
              : health
                ? t("runtime.missing")
                : t("runtime.checking")}
          </span>
        </div>
        {health && !health.supported && (
          <p className="text-xs text-[var(--lg-muted)]">{t("runtime.installHint")}</p>
        )}
        {health && (
          <dl className="grid gap-2 rounded-xl bg-current/5 p-3 text-xs">
            <div>
              <dt className="text-[var(--lg-muted)]">{t("settings.pwshPath")}</dt>
              <dd className="mt-0.5 break-all font-mono">{health.pwsh_path ?? t("common.unknown")}</dd>
            </div>
            <div>
              <dt className="text-[var(--lg-muted)]">{t("settings.scriptsRoot")}</dt>
              <dd className="mt-0.5 break-all font-mono">{health.scripts_root}</dd>
            </div>
          </dl>
        )}
      </GlassSurface>

      <GlassSurface variant="regular" className="wdo-card flex flex-col gap-3 p-5">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex flex-col gap-0.5">
            <h2 className="text-sm font-semibold">{t("settings.updates")}</h2>
            <p className="text-xs text-[var(--lg-muted)]">{t("settings.updatesHint")}</p>
          </div>
          <Button size="sm" onClick={() => void checkUpdates()} disabled={updateBusy}>
            {updateBusy && !available ? t("settings.checking") : t("settings.checkUpdates")}
          </Button>
        </div>
        {updateStatus && <p role="status" className="text-xs">{updateStatus}</p>}
        {available && (
          <div>
            <Button size="sm" variant="filled" onClick={() => void installUpdate()} disabled={updateBusy}>
              {updateBusy ? t("settings.updateInstalling") : t("settings.installUpdate")}
            </Button>
          </div>
        )}
        {updateError && <p role="alert" className="text-xs text-[var(--wdo-status-red)]">{updateError}</p>}
      </GlassSurface>
    </section>
  );
}
