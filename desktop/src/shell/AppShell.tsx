import { useCallback, useEffect, useState, type ReactNode } from "react";
import { Archive, Cpu, HardDrive, History, Inbox, LayoutDashboard, Network, Package, Terminal } from "lucide-react";
import {
  Button,
  GlassSurface,
  Segmented,
  Sidebar,
  SidebarContent,
  SidebarFooter,
  SidebarGroup,
  SidebarGroupContent,
  SidebarHeader,
  SidebarInset,
  SidebarMenu,
  SidebarMenuButton,
  SidebarMenuItem,
  SidebarProvider,
  SidebarTrigger,
  Switch,
  Toolbar,
  ToolbarTitle,
  type ToolbarEntry,
} from "../ui/primitives";
import { engine, type RuntimeHealth } from "../engine/client";
import { ExecutionDrawer } from "../execution-drawer/ExecutionDrawer";
import { TriageDeck } from "../studios/TriageDeck";
import { useTriage } from "../studios/useTriage";
import { StorageStudio } from "../studios/StorageStudio";
import { usePreferences, type Theme } from "./PreferencesContext";
import { useI18n } from "../i18n/useI18n";
import type { Language } from "../i18n/dict";
import { AuroraBackdrop } from "./AuroraBackdrop";
import { LiveMetricCapsules } from "./LiveMetricCapsules";

type View = "triage" | "storage";

interface NavItem {
  view: View | null;
  label: string;
  icon: ReactNode;
}

export function AppShell() {
  const { t } = useI18n();
  const { theme, language, reduceTransparency, setTheme, setLanguage, setReduceTransparency } =
    usePreferences();
  const [view, setView] = useState<View>("triage");
  const [draftPath, setDraftPath] = useState<string | null>(null);
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [health, setHealth] = useState<RuntimeHealth | null>(null);
  const [healthProblem, setHealthProblem] = useState<string | null>(null);
  const triage = useTriage();

  const detect = useCallback(async () => {
    setHealthProblem(null);
    try {
      setHealth(await engine.checkEnvironment());
    } catch (cause) {
      setHealth(null);
      setHealthProblem(cause instanceof Error ? cause.message : String(cause));
    }
  }, []);

  useEffect(() => {
    void detect();
  }, [detect]);

  const openDrawer = useCallback((path: string) => {
    setDraftPath(path);
    setDrawerOpen(true);
  }, []);

  const navItems: NavItem[] = [
    { view: "triage", label: t("nav.triage"), icon: <LayoutDashboard size={18} /> },
    { view: "storage", label: t("nav.storage"), icon: <HardDrive size={18} /> },
    { view: null, label: t("nav.network"), icon: <Network size={18} /> },
    { view: null, label: t("nav.apps"), icon: <Package size={18} /> },
    { view: null, label: t("nav.performance"), icon: <Cpu size={18} /> },
    { view: null, label: t("nav.environment"), icon: <Terminal size={18} /> },
    { view: null, label: t("nav.timeMachine"), icon: <History size={18} /> },
    { view: null, label: t("nav.quarantine"), icon: <Archive size={18} /> },
    { view: null, label: t("nav.inbox"), icon: <Inbox size={18} /> },
  ];

  const toolbarItems: ToolbarEntry[] = [
    <ToolbarTitle key="title" title={t("app.name")} subtitle={t("app.subtitle")} />,
    "spacer",
    <div key="reduce" className="flex items-center gap-2 px-2">
      <Switch
        checked={reduceTransparency}
        onCheckedChange={setReduceTransparency}
        aria-label={t("toolbar.reduceTransparency")}
      />
      <span className="text-xs">{t("toolbar.reduceTransparency")}</span>
    </div>,
    <Segmented
      key="theme"
      size="sm"
      value={theme}
      onValueChange={(value) => setTheme(value as Theme)}
      items={[
        { value: "dark", label: t("toolbar.theme.dark") },
        { value: "light", label: t("toolbar.theme.light") },
      ]}
    />,
    <Segmented
      key="language"
      size="sm"
      value={language}
      onValueChange={(value) => setLanguage(value as Language)}
      items={[
        { value: "zh-CN", label: "中文" },
        { value: "en-US", label: "EN" },
      ]}
    />,
  ];

  return (
    <SidebarProvider className="h-screen overflow-hidden">
      <AuroraBackdrop />
      <Sidebar collapsible="icon">
        <SidebarHeader>
          <SidebarTrigger aria-label={t("nav.triage")} />
        </SidebarHeader>
        <SidebarContent>
          <SidebarGroup>
            <SidebarGroupContent>
              <SidebarMenu>
                {navItems.map((item) => (
                  <SidebarMenuItem key={item.label}>
                    <SidebarMenuButton
                      isActive={item.view !== null && item.view === view}
                      disabled={item.view === null}
                      className={item.view === null ? "opacity-45" : undefined}
                      title={item.view === null ? t("nav.planned") : item.label}
                      onClick={() => {
                        if (item.view) setView(item.view);
                      }}
                    >
                      {item.icon}
                      <span>{item.label}</span>
                    </SidebarMenuButton>
                  </SidebarMenuItem>
                ))}
              </SidebarMenu>
            </SidebarGroupContent>
          </SidebarGroup>
        </SidebarContent>
        <SidebarFooter>
          {health?.supported ? (
            <div
              className="flex items-center gap-2 px-2 py-1 text-xs"
              title={t("runtime.scriptsRoot", { path: health.scripts_root })}
            >
              <span className="h-2 w-2 shrink-0 rounded-full bg-emerald-400" />
              <span className="truncate">{t("runtime.ready", { version: health.version ?? "—" })}</span>
            </div>
          ) : (
            <div className="flex flex-col gap-2 px-2 py-1 text-xs">
              <span>{health ? t("runtime.missing") : t("runtime.checking")}</span>
              {health && (
                <Button size="sm" onClick={detect}>
                  {t("runtime.redetect")}
                </Button>
              )}
            </div>
          )}
        </SidebarFooter>
      </Sidebar>
      <SidebarInset className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden">
        <Toolbar items={toolbarItems} />
        <div className="mx-auto flex w-full max-w-5xl flex-wrap items-center justify-between gap-2 px-6 pt-2">
          <LiveMetricCapsules report={triage.report} />
          <Button variant="filled" size="sm" onClick={() => { setView("triage"); void triage.run(); }} disabled={triage.running || health?.supported === false} loading={triage.running}>
            {triage.running ? t("common.running") : t("triage.run")}
          </Button>
        </div>
        {healthProblem && <p className="px-6 text-sm">{healthProblem}</p>}
        {health && !health.supported && (
          <GlassSurface variant="regular" className="wdo-card mx-6 mt-4 flex flex-col gap-2 p-4">
            <p className="text-sm">{t("runtime.missing")}</p>
            <p className="text-xs">{t("runtime.installHint")}</p>
            <div>
              <Button size="sm" onClick={detect}>
                {t("runtime.redetect")}
              </Button>
            </div>
          </GlassSurface>
        )}
        <div className="min-h-0 flex-1 overflow-y-auto">
          {view === "triage" ? <TriageDeck {...triage} /> : <StorageStudio onDraftReady={openDrawer} />}
        </div>
      </SidebarInset>
      <ExecutionDrawer open={drawerOpen} onOpenChange={setDrawerOpen} draftPath={draftPath} />
    </SidebarProvider>
  );
}
