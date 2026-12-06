import { useCallback, useEffect, useState, type ReactNode } from "react";
import { Cpu, HardDrive, History, Inbox, LayoutDashboard, Network, Package, Terminal } from "lucide-react";
import {
  Button,
  GlassSurface,
  Segmented,
  Sidebar,
  SidebarContent,
  SidebarGroup,
  SidebarGroupContent,
  SidebarGroupLabel,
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
import { StorageStudio } from "../studios/StorageStudio";
import { usePreferences, type Theme } from "./PreferencesContext";
import { useI18n } from "../i18n/useI18n";
import type { Language } from "../i18n/dict";
import { AuroraBackdrop } from "./AuroraBackdrop";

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
    { view: null, label: t("nav.quarantine"), icon: <History size={18} /> },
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
    <SidebarProvider>
      <AuroraBackdrop />
      <Sidebar collapsible="icon">
        <SidebarHeader>
          <SidebarTrigger aria-label={t("nav.triage")} />
        </SidebarHeader>
        <SidebarContent>
          <SidebarGroup>
            <SidebarGroupLabel>{t("app.name")}</SidebarGroupLabel>
            <SidebarGroupContent>
              <SidebarMenu>
                {navItems.map((item) => (
                  <SidebarMenuItem key={item.label}>
                    <SidebarMenuButton
                      isActive={item.view !== null && item.view === view}
                      disabled={item.view === null}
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
      </Sidebar>
      <SidebarInset>
        <Toolbar items={toolbarItems} />
        {healthProblem && <p className="px-4 text-sm">{healthProblem}</p>}
        {health && !health.supported && (
          <GlassSurface variant="regular" className="m-4 flex flex-col gap-2 p-3">
            <p className="text-sm">{t("runtime.missing")}</p>
            <p className="text-xs">{health.install_hint ?? t("runtime.installHint")}</p>
            <div>
              <Button size="sm" onClick={detect}>
                {t("runtime.redetect")}
              </Button>
            </div>
          </GlassSurface>
        )}
        {health?.supported && (
          <p className="px-4 pt-2 text-xs">
            {t("runtime.ready", { version: health.version ?? unknownVersion })} ·{" "}
            {t("runtime.scriptsRoot", { path: health.scripts_root })}
          </p>
        )}
        <main className="flex-1 overflow-auto">
          {view === "triage" ? <TriageDeck /> : <StorageStudio onDraftReady={openDrawer} />}
        </main>
      </SidebarInset>
      <ExecutionDrawer open={drawerOpen} onOpenChange={setDrawerOpen} draftPath={draftPath} />
    </SidebarProvider>
  );
}

const unknownVersion = "—";
