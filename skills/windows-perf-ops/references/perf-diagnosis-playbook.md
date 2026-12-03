# Windows Performance & Power Diagnosis Playbook

Evidence-first rubrics and real-host Windows 10/11 instrumentation traps for `windows-perf-ops`.

---

## 1. Ghost RAM & Kernel Pool Attribution

On developer workstations, Task Manager "Memory 95%" frequently diverges from the sum of visible
process Working Sets. Always split memory into four orthogonal layers using `psapi.dll`
`GetPerformanceInfo`:

| Layer | Healthy Baseline (16–32 GB Host) | Warning Threshold | Primary Suspects |
|---|---|---|---|
| **Physical RAM InUse %** | `< 80%` | `>= 85%` + `Pages/sec > 200` | Multi-browser/Electron stack, WSL2/Docker, orphaned dev servers |
| **Commit Charge / Peak** | `< 75%` of CommitLimit | `Peak >= 95%` of CommitLimit | Silent OOM risk; inspect paged-out high-Private processes (e.g., forgotten `vite`/`webpack` with `1.5 GB` Private but `20 MB` WorkingSet) |
| **Kernel Non-Paged Pool** | `0.3 – 0.7 GB` | `>= 1.2 GB` (cannot page out!) | Kernel drivers, accumulated `FILE_OBJECT` handles (`File`), ETW buffers (`EtwB`), GPU/virtual display drivers, FS filter drivers |
| **OS Total Handles** | `< 150,000` | `>= 250,000` or single process `> 5,000` | Audio/vendor helper leaks (e.g., `NahimicSvc64`), browser/IDE tab churn, multi-day uptime |

### Common Non-Paged Pool Tags (`NtQuerySystemInformation(22)`)

`perf-audit.ps1` queries `SystemPoolTagInformation (22)` directly in user mode (no WDK, no
`poolmon.exe`, no UAC):

| Tag | Subsystem | Interpretation |
|---|---|---|
| `File` | I/O Manager `FILE_OBJECT` | High MB (`> 250 MB`, `> 500k` net allocs) = heavy file-watcher/indexer/AV filter accumulation over multi-day uptime; clears cleanly on reboot |
| `EtwB` | Event Tracing for Windows | Kernel trace session buffers (`> 150 MB` suggests active/stale ETW sessions or vendor telemetry) |
| `smNp` / `smCB` / `smBt` | Store Manager (`SysMain` / Memory Compression) | Normal under RAM pressure — **do NOT blindly disable `SysMain`** |
| `NVRM` / `DAL3` / `GVM_` | NVIDIA / AMD / Virtual Display GPU drivers | Elevated when multiple physical + virtual display adapters (`Sharing Monitor`, remote virtual displays) are active |
| `Thre` / `Proc` / `ObNm` | Kernel threads/processes/object names | High count indicates handle/thread churn |
| `MINI` | File System Minifilter | Antivirus / backup / sync minifilter overhead |

---

## 2. Power Mode Overlays & Unattended Lab / Remote-Control Rules

Windows 10/11 separates the legacy **Power Plan** (usually `Balanced`, `381b4222-f694-41f0-9685-ff5bb260df2e`)
from the **Effective Power Mode Overlay**:

| Overlay GUID | Meaning | Impact on Dev Workstations |
|---|---|---|
| `961cc777-2547-4f9d-8174-7d86181b8a7a` | **Best Power Efficiency** | Aggressive EcoQoS throttling on background terminals/builds; **P0 bottleneck if stuck on AC** |
| `00000000-0000-0000-0000-000000000000` | **Balanced** | Recommended AC default for responsiveness without excess fan noise |
| `ded574b5-45a0-4f42-8737-46345c09c238` | **Best Performance** | Max turbo responsiveness; higher fan acoustics |

### Win11 PowerSchemes ACL Trap
- `HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes` is protected by TrustedInstaller
  ACL — raw `Set-ItemProperty` fails with `PermissionDenied` **even in an elevated Admin shell**.
- Always switch overlays via `powrprof.dll` `PowerSetActiveOverlayScheme(ref Guid)` (routes cleanly
  through the Power Service RPC with return code `0`).

### Unattended Agent & Remote-Control Safety Checklist
Before changing sleep or wake settings, ALWAYS verify:
1. **Remote Control / Wake-on-LAN**: Keep Ethernet/Wi-Fi wake (`Realtek`/`Intel` NIC) enabled and
   leave remote-desktop services untouched. Disarm only accidental desk-bump wake devices (HID mice).
2. **Unattended Background Agents on AC**: Under Modern Standby (`S0ix`), `STANDBYIDLE` on AC
   suspends background CLI/AI agents once idle timeout hits unless an explicit `SYSTEM`/`EXECUTION`
   power request is held. For AC-plugged lab machines, keep **AC Screen-Off (`VIDEOIDLE`) = 15–30m**
   for display longevity while setting **AC Sleep (`STANDBYIDLE`) = 0 (Never)** and keeping **DC Sleep**
   unchanged.
3. **Active Dev Server Check**: Before killing any high-memory `node`/`vite`/`python` process,
   inspect `CreationDate`, `ParentProcessId`, and `Get-NetTCPConnection` (`Established`/`Listen`).

---

## 3. Non-Admin vs Admin Capability Map

| Capability | Non-Admin User Mode | Requires Single UAC |
|---|---|---|
| `GetPerformanceInfo` (RAM, Commit, Kernel Pools) | Yes | — |
| `NtQuerySystemInformation(22)` Pool Tag attribution | Yes | — |
| `Win32_PerfFormattedData_*` (CPU, DPC, Disk, Pages/s) | Yes | — |
| `powercfg /getactivescheme`, `/availablesleepstates`, `/devicequery wake_armed`, `/q` | Yes | — |
| `powercfg /batteryreport /xml` (health & cycles) | Yes | — |
| `HKCU StartupApproved\Run` read & reversible disable (`0x03`) | Yes | — |
| `System` Event Log (`Kernel-Power` 506/507, `Kernel-Processor-Power` 37) | Yes | — |
| `powercfg /sleepstudy`, `/requests`, `/waketimers` | Blocked | **Yes** |
| `MSAcpi_ThermalZoneTemperature` (`root/wmi`) | Blocked (`Access Denied`) | **Yes** |
| `PowerSetActiveOverlayScheme`, `powercfg /setacvalueindex`, `/devicedisablewake` | — | **Yes** |
| `sc.exe config start= demand` & `Stop-Service` & protected Scheduled Tasks | — | **Yes** |

---

## 4. Real-Host Windows Instrumentation Traps (Do Not Re-Hit)

1. **Hybrid System/UI Locale (`System=zh-CN`, `UI=en-US`)**: `powercfg` outputs localized strings
   while `Get-Counter` uses UI language. Never parse localized text; parse 32-bit hex indices
   (last two `0x????????` tokens in `powercfg /q` are AC then DC) and XML/CIM/Win32 APIs.
2. **Third-Party AV Breaks Defender Cmdlets**: When third-party AV replaces Windows Defender,
   `Get-MpComputerStatus` / `Get-MpPreference` throw provider-load errors. Query
   `root/SecurityCenter2` `AntiVirusProduct` + running AV services first.
3. **Fake `HiberbootEnabled=1`**: Registry `HiberbootEnabled` stays `1` even when Hibernate is
   disabled (`powercfg /availablesleepstates` is the source of truth).
4. **Event ID 37 False Positives**: Always include `ProviderName='Microsoft-Windows-Kernel-Processor-Power'`
   so `Microsoft-Windows-Time-Service` ID 37 events are never misclassified as CPU throttling.
5. **EC `BatteryStaticData` WMI Failures**: Some laptop ECs fail `root/wmi` `BatteryStaticData`
   with generic failure; use `powercfg /batteryreport /xml` instead (works without Admin).
6. **PowerShell 5.1 `Measure-Object`**: Scriptblocks inside `Measure-Object { ... } -Sum` fail on
   PS 5.1 (`GenericMeasurePropertyNotFound`); always pre-project properties or sum explicitly.

---

## 5. Anti-Snake-Oil Red Lines (Hard Refused)

`invoke-perf-plan.ps1` rejects the following on sight:
- `DisablePagingExecutive` / `LargeSystemCache` / `ClearPageFileAtShutdown` registry myths
- Working-set trimming / "RAM cleaner" loops (`EmptyWorkingSet`) — causes immediate page-fault storms
- Disabling PageFile (`pagefile.sys`) — breaks Commit Limit and causes silent crashes
- Blindly disabling `SysMain` or `WSearch` without verified disk-queue saturation evidence
- Disabling or stopping protected OS/networking/security services (`WinDefend`, `HipsDaemon`,
  `Dhcp`, `Dnscache`, `BFE`, `MpsSvc`, `EventLog`, `RpcSs`, `Schedule`, etc.)
