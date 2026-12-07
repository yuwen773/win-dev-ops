import { useState } from "react";
import { ShieldAlert } from "lucide-react";
import type { AdminStorageAction } from "../engine/client";
import { useI18n } from "../i18n/useI18n";
import { Button, GlassSurface, Input } from "../ui/primitives";

const PAGEFILE_PRESETS = [
  { labelZh: "16–24 GB（32G 以下推荐）", labelEn: "16–24 GB (Recommended)", initial: 16384, max: 24576 },
  { labelZh: "8–16 GB（轻量开发）", labelEn: "8–16 GB (Compact)", initial: 8192, max: 16384 },
];

const VHDX_HINTS = [
  { label: "Docker WSL", path: "%LOCALAPPDATA%\\Docker\\wsl\\disk\\docker_data.vhdx" },
  { label: "Ubuntu WSL", path: "%LOCALAPPDATA%\\Packages\\CanonicalGroupLimited.Ubuntu_79rhkp1fndgsc\\LocalState\\ext4.vhdx" },
];

export function StorageAdmin({ preview }: { preview: (action: AdminStorageAction) => void }) {
  const { t, language } = useI18n();
  const zh = language === "zh-CN";
  const [initial, setInitial] = useState("16384");
  const [maximum, setMaximum] = useState("24576");
  const [vhdx, setVhdx] = useState("");
  const initialMb = Number(initial);
  const maximumMb = Number(maximum);
  const valid = Number.isInteger(initialMb) && Number.isInteger(maximumMb) && initialMb >= 1024 && maximumMb >= initialMb && maximumMb <= 65536;

  return (
    <GlassSurface variant="regular" className="wdo-card flex flex-col gap-4 p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <ShieldAlert size={15} className="text-sky-500" />
          <h2 className="text-sm font-semibold">{t("storage.adminTitle")}</h2>
        </div>
        <span className="wdo-chip rounded-full px-2.5 py-0.5 text-[11px]">
          {zh ? "单次 UAC · 支持时光机回滚" : "Single UAC · Reversible"}
        </span>
      </div>
      <p className="text-xs text-[var(--lg-muted)]">{t("storage.adminUac")}</p>

      <div className="grid gap-4 lg:grid-cols-2">
        <div className="wdo-chip flex flex-col gap-2.5 rounded-xl p-3.5">
          <h3 className="text-xs font-semibold">{t("storage.pageFile")}</h3>
          <p className="text-[11px] text-[var(--lg-muted)]">{t("storage.pendingReboot")}</p>
          <div className="flex flex-wrap gap-1.5">
            {PAGEFILE_PRESETS.map((preset) => (
              <button
                key={preset.initial}
                type="button"
                onClick={() => {
                  setInitial(String(preset.initial));
                  setMaximum(String(preset.max));
                  preview({ type: "set_pagefile", initial_mb: preset.initial, maximum_mb: preset.max });
                }}
                className="rounded-lg border border-sky-500/30 bg-sky-500/10 px-2.5 py-1 text-[11px] font-medium transition-colors hover:bg-sky-500/20"
              >
                {zh ? preset.labelZh : preset.labelEn}
              </button>
            ))}
          </div>
          <div className="grid grid-cols-2 gap-2">
            <label className="grid gap-1 text-[11px]">
              {t("storage.pageInitial")}
              <Input type="number" min={1024} max={65536} value={initial} onValueChange={setInitial} />
            </label>
            <label className="grid gap-1 text-[11px]">
              {t("storage.pageMaximum")}
              <Input type="number" min={1024} max={65536} value={maximum} onValueChange={setMaximum} />
            </label>
          </div>
          <div>
            <Button
              size="sm"
              variant="filled"
              disabled={!valid}
              onClick={() => preview({ type: "set_pagefile", initial_mb: initialMb, maximum_mb: maximumMb })}
            >
              {t("storage.preview")}
            </Button>
          </div>
        </div>

        <div className="wdo-chip flex flex-col gap-2.5 rounded-xl p-3.5">
          <h3 className="text-xs font-semibold">{t("storage.vhdx")}</h3>
          <p className="text-[11px] text-[var(--lg-muted)]">{t("storage.vhdxHint")}</p>
          <div className="flex flex-wrap gap-1.5">
            {VHDX_HINTS.map((hint) => (
              <button
                key={hint.label}
                type="button"
                onClick={() => setVhdx(hint.path)}
                className="rounded-lg border border-current/15 bg-current/5 px-2 py-0.5 text-[11px] transition-colors hover:bg-current/10"
              >
                {hint.label}
              </button>
            ))}
          </div>
          <label className="grid gap-1 text-[11px]">
            {t("storage.vhdxPath")}
            <Input value={vhdx} onValueChange={setVhdx} placeholder="D:\Services\docker\docker_data.vhdx" />
          </label>
          <div>
            <Button
              size="sm"
              variant="filled"
              disabled={!vhdx.trim()}
              onClick={() => preview({ type: "compact_vhdx", path: vhdx.trim() })}
            >
              {t("storage.preview")}
            </Button>
          </div>
        </div>
      </div>
    </GlassSurface>
  );
}
