import { lazy, Suspense, useCallback, useEffect, useMemo, useState, type ReactNode } from "react";
import {
  Archive,
  Bot,
  Cpu,
  HardDrive,
  History,
  Inbox,
  LayoutDashboard,
  Network,
  Package,
  Settings,
  Terminal,
} from "lucide-react";
import {
  Button,
  GlassSurface,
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
  Spinner,
} from "../ui/primitives";
import {
  engine,
  subscribeInbox,
  subscribeTrayQuickAction,
  type AdminStorageAction,
  type InboxRequest,
  type RuntimeHealth,
} from "../engine/client";
import type {
  RecordedRunRef,
  SpecialistDraft,
} from "../execution-drawer/ExecutionDrawer";
import { useTriage } from "../studios/useTriage";
import { AuditCacheProvider } from "../studios/AuditCacheContext";
import { usePreferences } from "./PreferencesContext";
import { useI18n } from "../i18n/useI18n";
import type { Language } from "../i18n/dict";
import type { Domain } from "../contracts/types";
import { AuroraBackdrop } from "./AuroraBackdrop";
import { AgentSlot, type AgentCommandBus, type AgentExtension } from "./AgentSlot";
import { WindowControls } from "./WindowControls";
import brandLogo from "../assets/brand-logo.png";

const TriageDeck = lazy(() => import("../studios/TriageDeck").then((m) => ({ default: m.TriageDeck })));
const ExecutionDrawer = lazy(() => import("../execution-drawer/ExecutionDrawer").then((m) => ({ default: m.ExecutionDrawer })));

const StorageStudio = lazy(() => import("../studios/StorageStudio").then((m) => ({ default: m.StorageStudio })));
const PerfPowerLab = lazy(() => import("../studios/PerfPowerLab").then((m) => ({ default: m.PerfPowerLab })));
const EnvDoctor = lazy(() => import("../studios/EnvDoctor").then((m) => ({ default: m.EnvDoctor })));
const NetworkMatrix = lazy(() => import("../studios/NetworkMatrix").then((m) => ({ default: m.NetworkMatrix })));
const AppBoxer = lazy(() => import("../studios/AppBoxer").then((m) => ({ default: m.AppBoxer })));
const AgentInbox = lazy(() => import("../studios/AgentInbox").then((m) => ({ default: m.AgentInbox })));
const TimeMachineVault = lazy(() => import("../studios/TimeMachineVault").then((m) => ({ default: m.TimeMachineVault })));
const SettingsStudio = lazy(() => import("../studios/SettingsStudio").then((m) => ({ default: m.SettingsStudio })));

export type View =
  | "triage"
  | "storage"
  | "network"
  | "apps"
  | "performance"
  | "environment"
  | "timeMachine"
  | "quarantine"
  | "inbox"
  | "settings";

interface NavItem {
  view: View;
  label: string;
  icon: ReactNode;
}

export interface AppShellProps {
  agentExtension?: AgentExtension | null;
}

export function AppShell({ agentExtension = null }: AppShellProps = {}) {
  const { t } = useI18n();
  const { language, setLanguage } = usePreferences();
  const [view, setView] = useState<View>("triage");
  const [draftPath, setDraftPath] = useState<string | null>(null);
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [inboxRequest, setInboxRequest] = useState<InboxRequest | null>(null);
  const [recordedRun, setRecordedRun] = useState<RecordedRunRef | null>(null);
  const [adminAction, setAdminAction] = useState<AdminStorageAction | null>(null);
  const [specialistPlan, setSpecialistPlan] = useState<SpecialistDraft | null>(null);
  const [agentSlotOpen, setAgentSlotOpen] = useState(false);
  const [inbox, setInbox] = useState<InboxRequest[]>([]);
  const [inboxProblem, setInboxProblem] = useState<string | null>(null);
  const [revisions, setRevisions] = useState<Partial<Record<Domain, number>>>(() => {
    try {
      const saved = JSON.parse(localStorage.getItem("wdo:audit-revisions") ?? "null");
      const revisions: Partial<Record<Domain, number>> = {};
      for (const domain of ["storage", "perf", "env", "network", "apps"] as const) {
        const value = saved?.[domain] ?? Number(localStorage.getItem("wdo:audit-revision"));
        if (Number.isSafeInteger(value) && value >= 0) revisions[domain] = value;
      }
      return revisions;
    } catch { return {}; }
  });
  const revision = Math.max(0, ...Object.values(revisions));
  const invalidateAudits = useCallback((domain: Domain) => setRevisions(values => ({
    ...values,
    [domain]: Math.max(Date.now(), Math.max(0, ...Object.values(values)) + 1),
  })), []);
  useEffect(() => {
    try { localStorage.setItem("wdo:audit-revisions", JSON.stringify(revisions)); } catch { /* cache is optional */ }
  }, [revisions]);
  const [closeToTray, setCloseToTray] = useState<boolean | null>(null);
  const [trayProblem, setTrayProblem] = useState<string | null>(null);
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

  const refreshInbox = useCallback(async () => {
    try {
      setInbox(await engine.listInbox());
      setInboxProblem(null);
    } catch (error) {
      setInboxProblem(String(error));
    }
  }, []);

  useEffect(() => {
    void refreshInbox();
    let active = true;
    let stop: (() => void) | undefined;
    void subscribeInbox(() => { if (active) void refreshInbox(); }).then(unlisten => {
      if (active) stop = unlisten;
      else unlisten();
    }).catch(error => { if (active) setInboxProblem(String(error)); });
    return () => { active = false; stop?.(); };
  }, [refreshInbox]);

  useEffect(() => {
    let active = true;
    void engine.closeToTray().then(value => { if (active) setCloseToTray(value); })
      .catch(error => { if (active) setTrayProblem(String(error)); });
    return () => { active = false; };
  }, []);

  const updateTray = useCallback(async (next: boolean) => {
    setTrayProblem(null);
    try {
      await engine.updateWindowSettings(language, next);
      setCloseToTray(next);
    } catch (error) {
      setTrayProblem(String(error));
    }
  }, [language]);

  const updateLanguage = useCallback((next: Language) => {
    setLanguage(next);
    if (closeToTray !== null) {
      void engine.updateWindowSettings(next, closeToTray).catch(error => setTrayProblem(String(error)));
    }
  }, [closeToTray, setLanguage]);

  const openDrawer = useCallback((path: string) => {
    setAdminAction(null);
    setInboxRequest(null);
    setRecordedRun(null);
    setSpecialistPlan(null);
    setDraftPath(path);
    setDrawerOpen(true);
  }, []);

  const openInbox = (request: InboxRequest) => {
    setAdminAction(null);
    setDraftPath(null);
    setRecordedRun(null);
    setSpecialistPlan(null);
    setInboxRequest(request);
    setDrawerOpen(true);
  };

  const openRecordedRun = (ref: RecordedRunRef) => {
    setAdminAction(null);
    setDraftPath(null);
    setInboxRequest(null);
    setSpecialistPlan(null);
    setRecordedRun(ref);
    setDrawerOpen(true);
  };

  const openAdmin = (action: AdminStorageAction) => {
    setDraftPath(null);
    setInboxRequest(null);
    setRecordedRun(null);
    setSpecialistPlan(null);
    setAdminAction(action);
    setDrawerOpen(true);
  };

  const openSpecialistPlan = useCallback((draft: SpecialistDraft) => {
    setAdminAction(null);
    setDraftPath(null);
    setInboxRequest(null);
    setRecordedRun(null);
    setSpecialistPlan(draft);
    setDrawerOpen(true);
  }, []);

  useEffect(() => {
    let active = true;
    let stop: (() => void) | undefined;
    void subscribeTrayQuickAction((action) => {
      if (!active) return;
      if (action.kind === "power_overlay") {
        setView("performance");
        openSpecialistPlan({
          domain: "perf",
          plan: {
            plan_name: `tray_power_${action.value.toLowerCase()}`,
            actions: [{ type: "set_power_overlay", power_source: "AC", target_overlay: action.value }],
          },
        });
      } else if (action.kind === "network_profile") {
        setView("network");
        openSpecialistPlan({
          domain: "network",
          plan: {
            actions: [{ type: "switch_profile", name: action.value }],
          },
        });
      }
    }).then((unlisten) => {
      if (active) stop = unlisten;
      else unlisten();
    }).catch(() => {});
    return () => { active = false; stop?.(); };
  }, [openSpecialistPlan]);

  const agentBus = useMemo<AgentCommandBus>(() => ({
    requestPreview: openSpecialistPlan,
  }), [openSpecialistPlan]);

  const changeDrawer = (open: boolean) => {
    setDrawerOpen(open);
    if (!open) {
      if (inboxRequest) void refreshInbox();
    }
  };

  const navItems: NavItem[] = [
    { view: "triage", label: t("nav.triage"), icon: <LayoutDashboard size={17} /> },
    { view: "storage", label: t("nav.storage"), icon: <HardDrive size={17} /> },
    { view: "network", label: t("nav.network"), icon: <Network size={17} /> },
    { view: "apps", label: t("nav.apps"), icon: <Package size={17} /> },
    { view: "performance", label: t("nav.performance"), icon: <Cpu size={17} /> },
    { view: "environment", label: t("nav.environment"), icon: <Terminal size={17} /> },
    { view: "timeMachine", label: t("nav.timeMachine"), icon: <History size={17} /> },
    { view: "quarantine", label: t("nav.quarantine"), icon: <Archive size={17} /> },
    { view: "inbox", label: t("nav.inbox"), icon: <Inbox size={17} /> },
  ];

  const currentViewLabel =
    view === "settings"
      ? t("nav.settings")
      : (navItems.find((item) => item.view === view)?.label ?? t("app.name"));

  return (
    <SidebarProvider className="h-screen overflow-hidden">
      <AuroraBackdrop />
      <Sidebar collapsible="icon">
        <SidebarHeader className="pt-3" data-tauri-drag-region>
          <div className="flex items-center justify-between gap-2 px-1" data-tauri-drag-region>
            <div className="flex min-w-0 items-center gap-2.5" data-tauri-drag-region>
              <img
                src={brandLogo}
                alt={t("app.name")}
                draggable={false}
                className="h-8 w-8 shrink-0 rounded-[8px] object-contain shadow-sm"
              />
              <div className="min-w-0 group-data-[collapsible=icon]:hidden" data-tauri-drag-region>
                <div className="truncate text-sm font-semibold leading-tight">{t("app.name")}</div>
                <div className="truncate text-[11px] text-[var(--lg-muted)]">{t("app.subtitle")}</div>
              </div>
            </div>
            <div data-tauri-drag-region="false">
              <SidebarTrigger aria-label={t("nav.triage")} />
            </div>
          </div>
        </SidebarHeader>

        <SidebarContent>
          <SidebarGroup>
            <SidebarGroupContent>
              <SidebarMenu>
                {navItems.map((item) => (
                  <SidebarMenuItem key={item.view}>
                    <SidebarMenuButton
                      isActive={item.view === view}
                      title={item.label}
                      onClick={() => setView(item.view)}
                    >
                      {item.icon}
                      <span>{item.label}</span>
                      {item.view === "inbox" && inbox.length > 0 && (
                        <span className="ml-auto rounded-full bg-amber-500/20 px-1.5 py-0.5 text-[11px] font-medium tabular-nums text-amber-400">
                          {inbox.length}
                        </span>
                      )}
                    </SidebarMenuButton>
                  </SidebarMenuItem>
                ))}
              </SidebarMenu>
            </SidebarGroupContent>
          </SidebarGroup>
        </SidebarContent>

        <SidebarFooter className="pb-2">
          <SidebarMenu>
            <SidebarMenuItem>
              <SidebarMenuButton
                isActive={view === "settings"}
                title={t("nav.settings")}
                onClick={() => setView("settings")}
              >
                <Settings size={17} />
                <span>{t("nav.settings")}</span>
              </SidebarMenuButton>
            </SidebarMenuItem>
          </SidebarMenu>
        </SidebarFooter>
      </Sidebar>

      <SidebarInset className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden">
        <header
          data-tauri-drag-region
          className="flex h-11 shrink-0 items-center justify-between gap-3 border-b border-current/10 px-5 select-none"
        >
          <div className="flex min-w-0 items-center gap-2" data-tauri-drag-region>
            <span className="truncate text-xs font-medium text-[var(--lg-muted)]">{currentViewLabel}</span>
            {health && !health.supported && (
              <span className="wdo-badge-yellow rounded-full px-2 py-0.5 text-[11px]">
                {t("runtime.missing")}
              </span>
            )}
          </div>
          <div className="flex shrink-0 items-center gap-1" data-tauri-drag-region="false">
            <button
              type="button"
              onClick={() => setAgentSlotOpen((open) => !open)}
              aria-label={t("agentSlot.toggle")}
              title={t("agentSlot.title")}
              className={`inline-flex h-8 w-8 items-center justify-center rounded-lg transition-colors ${agentSlotOpen ? "bg-sky-500/20 text-sky-400" : "hover:bg-current/10"}`}
            >
              <Bot size={15} />
            </button>
            <WindowControls />
          </div>
        </header>

        {health && !health.supported && view !== "settings" && (
          <GlassSurface variant="regular" className="wdo-card mx-6 mt-4 flex flex-wrap items-center justify-between gap-3 p-4">
            <div className="flex flex-col gap-0.5">
              <p className="text-sm font-medium">{t("runtime.missing")}</p>
              <p className="text-xs text-[var(--lg-muted)]">{t("runtime.installHint")}</p>
            </div>
            <Button size="sm" onClick={detect}>
              {t("runtime.redetect")}
            </Button>
          </GlassSurface>
        )}

        <div className="flex min-h-0 flex-1 overflow-hidden">
          <div className="min-h-0 flex-1 overflow-y-auto">
            <AuditCacheProvider revision={revision} revisions={revisions}>
              <Suspense fallback={<div className="flex justify-center p-8"><Spinner aria-label={t("common.running")} /></div>}>
                {view === "triage" && (
                  <TriageDeck
                    {...triage}
                    runtimeReady={health?.supported !== false}
                    onNavigate={setView}
                  />
                )}
                {view === "storage" && (
                  <StorageStudio
                    onDraftReady={openDrawer}
                    onAdminReady={openAdmin}
                    onNavigate={setView}
                  />
                )}
                {view === "performance" && <PerfPowerLab onPreviewPlan={openSpecialistPlan} />}
                {view === "environment" && <EnvDoctor onPreviewPlan={openSpecialistPlan} />}
                {view === "network" && <NetworkMatrix onPreviewPlan={openSpecialistPlan} />}
                {view === "apps" && <AppBoxer onPreviewPlan={openSpecialistPlan} />}
                {(view === "timeMachine" || view === "quarantine") && (
                  <TimeMachineVault
                    key={view}
                    quarantine={view === "quarantine"}
                    openRun={openRecordedRun}
                    revision={revision}
                    onMutation={() => invalidateAudits("storage")}
                  />
                )}
                {view === "inbox" && (
                  <AgentInbox requests={inbox} problem={inboxProblem} refresh={refreshInbox} open={openInbox}
                    openRun={runId => openRecordedRun({ domain: "storage", runId })} />
                )}
                {view === "settings" && (
                  <SettingsStudio
                    closeToTray={closeToTray}
                    trayProblem={trayProblem}
                    onChangeCloseToTray={(next) => void updateTray(next)}
                    onChangeLanguage={updateLanguage}
                    health={health}
                    healthProblem={healthProblem}
                    onRedetect={() => void detect()}
                  />
                )}
              </Suspense>
            </AuditCacheProvider>
          </div>
          <AgentSlot open={agentSlotOpen} onClose={() => setAgentSlotOpen(false)} bus={agentBus} extension={agentExtension} />
        </div>
      </SidebarInset>

      {drawerOpen && (
        <Suspense fallback={null}>
          <ExecutionDrawer
            key={draftPath ?? inboxRequest?.request_id ?? (recordedRun ? `${recordedRun.domain}-${recordedRun.runId}` : null) ?? adminAction?.type ?? (specialistPlan ? `${specialistPlan.domain}-${JSON.stringify(specialistPlan.plan)}` : null) ?? "closed"}
            open={drawerOpen}
            onOpenChange={changeDrawer}
            onMutation={invalidateAudits}
            draftPath={draftPath}
            inbox={inboxRequest}
            recordedRun={recordedRun}
            adminAction={adminAction}
            specialistPlan={specialistPlan}
          />
        </Suspense>
      )}
    </SidebarProvider>
  );
}
