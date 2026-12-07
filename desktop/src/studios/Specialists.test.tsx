import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { PreferencesProvider } from "../shell/PreferencesContext";
import { AuditCacheProvider } from "./AuditCacheContext";
import { StorageStudio } from "./StorageStudio";
import { PerfPowerLab } from "./PerfPowerLab";
import { EnvDoctor } from "./EnvDoctor";
import { NetworkMatrix } from "./NetworkMatrix";
import { AppBoxer } from "./AppBoxer";
import { TimeMachineVault } from "./TimeMachineVault";
import { AgentSlot } from "../shell/AgentSlot";
import { engine } from "../engine/client";
import { readFixture } from "../test/fixtures";

vi.mock("../engine/client", () => ({
  engine: {
    runStorageAudit: vi.fn(),
    createPlanDraft: vi.fn(),
    auditSpecialist: vi.fn(),
    perfPlanFromAudit: vi.fn(),
    envExportBaseline: vi.fn(),
    envCompareSnapshots: vi.fn(),
    listRuns: vi.fn(),
    readLegacyLog: vi.fn(),
    quarantineAction: vi.fn(),
  },
}));

vi.mock("./DirectorySizes", () => ({
  DirectorySizes: () => <div data-testid="directory-sizes" />,
}));

vi.mock("../ui/primitives", () => ({
  GlassSurface: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  Button: ({ children, onClick, disabled }: React.ComponentProps<"button">) => (
    <button type="button" onClick={onClick} disabled={disabled}>{children}</button>
  ),
  Checkbox: ({ checked, onCheckedChange }: { checked?: boolean; onCheckedChange?: (v: boolean) => void }) => (
    <input type="checkbox" checked={Boolean(checked)} onChange={(e) => onCheckedChange?.(e.currentTarget.checked)} />
  ),
  Input: ({ onValueChange, ...props }: React.ComponentProps<"input"> & { onValueChange?: (value: string) => void }) => (
    <input {...props} onChange={(e) => onValueChange?.(e.currentTarget.value)} />
  ),
  Segmented: ({ items, onValueChange }: { items: { value: string; label: string }[]; onValueChange?: (v: string) => void }) => (
    <div>
      {items.map((item) => (
        <button key={item.value} type="button" onClick={() => onValueChange?.(item.value)}>{item.label}</button>
      ))}
    </div>
  ),
  Spinner: ({ "aria-label": label }: { "aria-label"?: string }) => <div role="status" aria-label={label} />,
  Modal: ({ children }: { children?: React.ReactNode }) => <div>{children}</div>,
  ModalHeader: ({ children }: { children?: React.ReactNode }) => <div>{children}</div>,
  ModalBody: ({ children }: { children?: React.ReactNode }) => <div>{children}</div>,
  ModalFooter: ({ children }: { children?: React.ReactNode }) => <div>{children}</div>,
  ModalTitle: ({ children }: { children?: React.ReactNode }) => <h2>{children}</h2>,
  ModalClose: () => <button type="button" aria-label="Close" />,
}));

const mocked = vi.mocked(engine);

function wrap(ui: React.ReactNode) {
  return (
    <PreferencesProvider>
      <AuditCacheProvider revision={0}>{ui}</AuditCacheProvider>
    </PreferencesProvider>
  );
}

describe("M2 & M3 specialist studios and V2 AgentSlot", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    window.localStorage.clear();
  });

  it("drops malformed and unsupported saved audits without crashing the studios", () => {
    window.localStorage.setItem("wdo:specialist-audits:v1", JSON.stringify({
      storage: { revision: 0, cachedAt: "2026-12-06T20:00:00Z", data: { schema_version: 1, findings: [null] } },
      perf: { revision: 0, cachedAt: "2026-12-06T20:00:00Z", data: { schema_version: 2, metrics: {} } },
      apps: { revision: 0, cachedAt: "2026-12-06T20:00:00Z", data: { Tier: 1, ProtectedNeighbors: [null] } },
    }));
    render(wrap(<>
      <StorageStudio onDraftReady={vi.fn()} onAdminReady={vi.fn()} />
      <PerfPowerLab onPreviewPlan={vi.fn()} />
      <AppBoxer onPreviewPlan={vi.fn()} />
    </>));
    expect(screen.getByRole("button", { name: /运行审计|Run audit/ })).toBeTruthy();
    expect(screen.getByRole("button", { name: /运行性能审计|Run perf audit/ })).toBeTruthy();
    expect(screen.getByRole("button", { name: /运行归属审计|Run attribution audit/ })).toBeTruthy();
  });

  it("PerfPowerLab renders pool tags and routes AC Power Overlay switch to preview", async () => {
    mocked.auditSpecialist.mockResolvedValue({
      exit_code: 0,
      message: null,
      document: {
        schema_version: 1,
        tool: "windows-perf-ops",
        captured_at: "2026-12-06T20:00:00Z",
        is_admin: false,
        host: { os_build: "26200", system_locale: "zh-CN", ui_locale: "zh-CN", uptime_hours: 10, ac_online: true, gpu_count: 1 },
        metrics: {
          ram_total_gb: 16, ram_in_use_gb: 12, ram_in_use_pct: 75, ram_available_gb: 4,
          commit_total_gb: 18, commit_limit_gb: 32, commit_peak_gb: 22,
          kernel_nonpaged_gb: 1.4, kernel_paged_gb: 0.8, pages_per_sec: 50,
          handle_count: 120000, process_count: 210,
          ac_overlay_guid: "00000000-0000-0000-0000-000000000000", ac_overlay_label: "Balanced",
          dc_overlay_guid: "00000000-0000-0000-0000-000000000000",
          ac_sleep_idle_sec: 0, ac_video_idle_sec: 1800,
          wake_armed_count: 1, wake_armed_devices: ["HID-compliant mouse"],
          running_services_total: 100, running_services_3p: 5,
          hkcu_startup_enabled: 4, non_ms_tasks_enabled: 4,
          s0ix_exits_7d: 5, cpu_throttle_events_7d: 0, battery_health_pct: 90, battery_cycles: 20,
        },
        top_pool_tags: [{ Tag: "EtwB", NonPagedMB: 199.55, PagedMB: 0.2, NonPagedAllocs: 100, NonPagedFrees: 10, NonPagedNetAllocs: 90 }],
        top_mem_groups: [{ Name: "msedge", Count: 10, PrivGB: 2.5, WorkGB: 1.8, Handles: 5000, CPU_s: 120 }],
        findings: [],
        structured_findings: [],
        unavailable_probes: [],
      },
    });
    const onPreview = vi.fn();
    render(wrap(<PerfPowerLab onPreviewPlan={onPreview} />));
    fireEvent.click(screen.getByRole("button", { name: /运行性能审计|Run perf audit/ }));
    await waitFor(() => expect(screen.getByText("EtwB")).toBeTruthy());
    fireEvent.click(screen.getByRole("button", { name: "Best Performance" }));
    expect(onPreview).toHaveBeenCalledWith(expect.objectContaining({
      domain: "perf",
      plan: expect.objectContaining({
        actions: [expect.objectContaining({ type: "set_power_overlay", target_overlay: "BestPerformance" })],
      }),
    }));
  });

  it("EnvDoctor visualizes Machine-shadows-User conflict and Store stubs", async () => {
    mocked.auditSpecialist.mockResolvedValue({
      exit_code: 0,
      message: null,
      document: {
        schema_version: 1,
        tool_version: "1.0.0",
        timestamp: "2026-12-06T20:00:00Z",
        host: { is_admin: false, os_caption: "Win11", os_build: "26200", system_locale: "zh-CN", ui_locale: "zh-CN", system_acp: 936, system_oemcp: 936, ps_default_cp: 65001 },
        switches: { long_paths_enabled: 1, dev_mode_enabled: 1, pythonutf8_user: "1", pythonutf8_machine: null, pythonioencoding: null, lang_user: null },
        git: { installed: true, version: "2.47", core_autocrlf: "true", core_longpaths: "true", core_quotepath: "false", http_sslbackend: "schannel", http_sslcainfo: null, sslcainfo_exists: false },
        path_topology: {
          machine: { scope: "Machine", registry_kind: "ExpandString", raw_length: 100, entry_count: 1, dead_count: 0, duplicate_count: 0, entries: [{ index: 1, raw: "C:\\Windows\\System32", expanded: "C:\\Windows\\System32", exists: true, duplicate: false, protected: true, has_vars: false }] },
          user: { scope: "User", registry_kind: "ExpandString", raw_length: 50, entry_count: 1, dead_count: 0, duplicate_count: 0, entries: [{ index: 1, raw: "D:\\Tools", expanded: "D:\\Tools", exists: true, duplicate: false, protected: false, has_vars: false }] },
        },
        command_resolution: [{
          command: "python",
          distinct_dir_count: 1,
          is_shadowed: false,
          primary_path: "C:\\Users\\u\\AppData\\Local\\Microsoft\\WindowsApps\\python.exe",
          primary_plane: "User",
          primary_class: "STORE_REDIRECTOR_STUB",
          candidates: [{ file: "C:\\Users\\u\\AppData\\Local\\Microsoft\\WindowsApps\\python.exe", plane: "User", classification: "STORE_REDIRECTOR_STUB", reparse_target: "AppInstallerPythonRedirector.exe", sibling_count: 1 }],
        }],
        store_stubs: { primary: ["python"], secondary: [] },
        machine_overrides_user: [{ command: "python", winner: "D:\\anaconda\\python.exe", shadowed: ["D:\\py313\\python.exe"] }],
        toolchains: {},
        env_hygiene: { dead_env_vars: [], malformed_env_vars: [], redacted_secret_counts: { Machine: 0, User: 3 } },
        metrics: {},
        findings: [],
      },
    });
    const onPreview = vi.fn();
    render(wrap(<EnvDoctor onPreviewPlan={onPreview} />));
    fireEvent.click(screen.getByRole("button", { name: /运行环境审计|Run env audit/ }));
    await waitFor(() => expect(screen.getByText("D:\\anaconda\\python.exe")).toBeTruthy());
    fireEvent.click(screen.getByRole("button", { name: /禁用空壳|Disable stub/ }));
    expect(onPreview).toHaveBeenCalledWith(expect.objectContaining({
      domain: "env",
      plan: expect.objectContaining({
        actions: [{ type: "disable_windowsapps_python_stub", alias_name: "python.exe" }],
      }),
    }));
  });

  it("NetworkMatrix renders 4 proxy planes, Wi-Fi BSS IE rows, and routes profile switch", async () => {
    mocked.auditSpecialist.mockResolvedValue({
      exit_code: 0,
      message: null,
      document: {
        schema_version: 1,
        captured_at: "2026-12-06T20:00:00Z",
        tun_adapters: [{ Name: "Mihomo", InterfaceDescription: "Meta Tunnel", Status: "Up" }],
        wininet: { enabled: true, proxy_configured: true, pac_configured: false },
        winhttp: "Direct access (no proxy server).",
        proxy_variables: { User: [], Machine: [] },
        adapters: [],
        wifi_scan: "Total BSS entries: 1\r\nSSID=CampusWiFi | BSSID=16:81:d4:f6:fe:99 | 5GHz | Ch=149 | 40MHz | -42dBm(92%) | WiFi6 | 11kvr=kv-",
        profiles: ["campus", "lab"],
      },
    });
    const onPreview = vi.fn();
    render(wrap(<NetworkMatrix onPreviewPlan={onPreview} />));
    fireEvent.click(screen.getByRole("button", { name: /运行网络快照|Run network snapshot/ }));
    await waitFor(() => expect(screen.getByText("CampusWiFi")).toBeTruthy());
    expect(screen.getByText(/Active planes: 2\/4/)).toBeTruthy();
    fireEvent.click(screen.getAllByRole("button", { name: /预览切换|Preview switch/ })[0]);
    expect(onPreview).toHaveBeenCalledWith({
      domain: "network",
      plan: { actions: [{ type: "switch_profile", name: "campus" }] },
    });
  });

  it("AppBoxer blocks Tier 3 and routes Tier 1 boxing to preview", async () => {
    mocked.auditSpecialist.mockResolvedValue({
      exit_code: 0,
      message: null,
      document: {
        SourceDir: "D:\\FlatApps",
        TargetExe: "",
        Keyword: "SampleApp",
        IsAdmin: false,
        IsFlatInstall: true,
        ManifestPath: "",
        AttributedFiles: [{ Name: "sample.exe", Type: "File", Score: 100, Reasons: "TargetExe" }],
        AttributedDirs: [],
        AmbiguousItems: [],
        ProtectedNeighbors: [{ Name: "Sibling.exe", Type: "File", Score: 0, Reasons: "" }],
        RunningProcesses: [],
        HandleLockers: [],
        UninstallEntries: [],
        StartupRunEntries: [],
        HkcuClasses: [],
        Shortcuts: [],
        SparseAppx: [],
        FirewallRules: [],
        Services: [],
        ScheduledTasks: [],
        Tier: "Tier 1 (Portable / Low-Coupling)",
        TierReason: "Safe portable app",
      },
    });
    const onPreview = vi.fn();
    render(wrap(<AppBoxer onPreviewPlan={onPreview} />));
    fireEvent.change(screen.getByLabelText(/源目录或目标|Source directory/), { target: { value: "D:\\FlatApps" } });
    fireEvent.click(screen.getByRole("button", { name: /运行归属审计|Run attribution audit/ }));
    await waitFor(() => expect(screen.getByText("Tier 1 (Portable / Low-Coupling)")).toBeTruthy());
    fireEvent.click(screen.getByRole("button", { name: /预览装箱迁移|Preview relocation/ }));
    expect(onPreview).toHaveBeenCalledWith(expect.objectContaining({
      domain: "apps",
      plan: expect.objectContaining({
        moveFiles: ["sample.exe"],
        protectedNeighbors: ["Sibling.exe"],
      }),
    }));
  });

  it("AgentSlot mounts a V2 extension and routes commands exclusively through CommandBus", () => {
    const requestPreview = vi.fn();
    render(
      wrap(
        <AgentSlot
          open
          onClose={() => {}}
          bus={{ requestPreview }}
          extension={{
            id: "test-agent",
            title: "Test Copilot",
            render: (bus) => (
              <button
                type="button"
                onClick={() => bus.requestPreview({ domain: "perf", plan: { actions: [{ type: "admin_deep_audit" }] } })}
              >
                Suggest Deep Audit
              </button>
            ),
          }}
        />,
      ),
    );
    expect(screen.getByText("Test Copilot")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Suggest Deep Audit" }));
    expect(requestPreview).toHaveBeenCalledWith({
      domain: "perf",
      plan: { actions: [{ type: "admin_deep_audit" }] },
    });
  });

  it("TimeMachineVault routes held-item recovery through the recorded run instead of a direct item restore", async () => {
    const runId = "0123456789abcdef0123456789abcdef";
    mocked.listRuns.mockResolvedValue([{
      domain: "storage",
      id: runId,
      recorded_at: "2026-12-06T09:00:00+00:00",
      manifest: readFixture("run-uac-cancelled-after-user"),
      logs: [],
    }]);
    const openRun = vi.fn();
    render(wrap(
      <TimeMachineVault
        quarantine
        openRun={openRun}
        revision={0}
        onMutation={vi.fn()}
      />,
    ));
    fireEvent.click(await screen.findByRole("button", { name: /撤销本次运行|Undo this run/ }));
    expect(openRun).toHaveBeenCalledWith({ domain: "storage", runId });
    expect(mocked.quarantineAction).not.toHaveBeenCalled();
  });

  it("TimeMachineVault exposes purge resume and uses interrupted item accounting", async () => {
    const runId = "0123456789abcdef0123456789abcdef";
    const manifest = structuredClone(readFixture("run-uac-cancelled-after-user"));
    const item = (manifest.quarantine_items as Array<Record<string, unknown>>)[0];
    item.state = "purge_interrupted";
    item.residual_size_bytes = 5;
    item.purged_bytes = 7;
    mocked.listRuns.mockResolvedValue([{
      domain: "storage",
      id: runId,
      recorded_at: "2026-12-06T09:00:00+00:00",
      manifest,
      logs: [],
    }]);
    const openRun = vi.fn();
    render(wrap(
      <TimeMachineVault
        quarantine
        openRun={openRun}
        revision={0}
        onMutation={vi.fn()}
      />,
    ));

    expect(await screen.findByText(/Purge interrupted|清除已中断/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: /撤销本次运行|Undo this run/ })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: /永久清除|Permanently purge/ }));
    expect(await screen.findByRole("heading", { name: /确认永久清除|Confirm permanent purge/ })).toBeTruthy();
    expect(openRun).not.toHaveBeenCalled();
  });

  it("StorageStudio caches audit across remounts and triggers one-click cache-dir quarantine", async () => {
    mocked.runStorageAudit.mockResolvedValue({
      exit_code: 0,
      message: null,
      document: {
        schema_version: 1,
        collected_at: "2026-12-06T20:00:00Z",
        volumes: [{ drive_letter: "C", total_bytes: 300e9, available_bytes: 100e9, collection_status: "measured" }],
        findings: [{
          type: "updater_cache",
          severity: "warning",
          parameters: { name: "antigravity-updater", size_gib: 0.32, path: "C:\\Users\\yuwen\\AppData\\Local\\antigravity-updater" },
        }],
        coverage: { volumes: "measured", cache_backflow: "measured", native_config: "measured", git_worktrees: "measured" },
        native_configs: [],
        worktrees: [],
      },
    });
    mocked.createPlanDraft.mockResolvedValue("C:\\tmp\\draft.json");

    const onDraft = vi.fn();
    const { unmount } = render(wrap(<StorageStudio onDraftReady={onDraft} onAdminReady={vi.fn()} />));
    fireEvent.click(screen.getByRole("button", { name: /运行审计|Run audit/ }));
    await waitFor(() => expect(screen.getByText("antigravity-updater")).toBeTruthy());

    fireEvent.click(screen.getByRole("button", { name: /移入隔离舱|Quarantine Cache/ }));
    await waitFor(() =>
      expect(mocked.createPlanDraft).toHaveBeenCalledWith([
        {
          path: "C:\\Users\\yuwen\\AppData\\Local\\antigravity-updater",
          disposition: "quarantine",
          action_type: "quarantine_cache_dir",
        },
      ]),
    );
    expect(onDraft).toHaveBeenCalledWith("C:\\tmp\\draft.json");

    // Simulate switching tabs and coming back: cached audit must render immediately without re-running engine
    unmount();
    render(wrap(<StorageStudio onDraftReady={onDraft} onAdminReady={vi.fn()} />));
    expect(screen.getByText("antigravity-updater")).toBeTruthy();
    expect(mocked.runStorageAudit).toHaveBeenCalledTimes(1);
  });
});
