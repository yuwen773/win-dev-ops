import { useEffect, useState } from "react";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { Copy, Minus, Square, X } from "lucide-react";
import { useI18n } from "../i18n/useI18n";

export function WindowControls() {
  const { t } = useI18n();
  const [maximized, setMaximized] = useState(false);

  useEffect(() => {
    let active = true;
    try {
      const win = getCurrentWindow();
      void win.isMaximized().then((v) => { if (active) setMaximized(v); }).catch(() => {});
      const onResize = () => {
        void win.isMaximized().then((v) => { if (active) setMaximized(v); }).catch(() => {});
      };
      window.addEventListener("resize", onResize);
      return () => {
        active = false;
        window.removeEventListener("resize", onResize);
      };
    } catch {
      return () => { active = false; };
    }
  }, []);

  const minimize = () => {
    try { void getCurrentWindow().minimize(); } catch {}
  };
  const toggleMaximize = () => {
    try {
      const win = getCurrentWindow();
      void win.toggleMaximize().then(() => win.isMaximized()).then(setMaximized).catch(() => {});
    } catch {}
  };
  const close = () => {
    try { void getCurrentWindow().close(); } catch {}
  };

  const baseBtn =
    "inline-flex h-8 w-9 items-center justify-center rounded-lg transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-sky-400/60";

  return (
    <div className="flex items-center gap-0.5 pl-1" data-tauri-drag-region="false">
      <button
        type="button"
        onClick={minimize}
        aria-label={t("window.minimize")}
        title={t("window.minimize")}
        className={`${baseBtn} hover:bg-current/10`}
      >
        <Minus size={14} />
      </button>
      <button
        type="button"
        onClick={toggleMaximize}
        aria-label={maximized ? t("window.restore") : t("window.maximize")}
        title={maximized ? t("window.restore") : t("window.maximize")}
        className={`${baseBtn} hover:bg-current/10`}
      >
        {maximized ? <Copy size={12} /> : <Square size={12} />}
      </button>
      <button
        type="button"
        onClick={close}
        aria-label={t("window.close")}
        title={t("window.close")}
        className={`${baseBtn} hover:bg-rose-500 hover:text-white`}
      >
        <X size={14} />
      </button>
    </div>
  );
}
