---
name: windows-perf-ops
description: >-
  Windows 性能与功耗运维大师 (Windows Perf Ops) — Evidence-first, anti-snake-oil Windows 10/11
  performance, memory, power-mode, Modern Standby (S0ix), and background-tax diagnostician
  and reversible tuner. Use when diagnosing high or ghost RAM, kernel Non-Paged Pool bloat,
  AC power-overlay throttling, S0ix phantom wakeups/drain, startup/service bloat, or
  unattended lab/remote-control sleep conflicts. Workflow: (1) zero-admin 6-phase audit
  (psapi.dll memory, zero-WDK NtQuerySystemInformation(22) pool tags, Power Overlay GUIDs,
  battery XML, SecurityCenter2 AV); (2) AskUserQuestion/ask_question gate; (3) Dry-Run,
  power backup, split-privilege single UAC launcher, optional sleepstudy audit & LIFO undo;
  (4) 12-metric before/after comparison. Triggers: 性能诊断, 内存占用高, 幽灵内存, 非分页池,
  电脑卡顿, 睡眠掉电, S0ix待机, 误唤醒, 电源模式, 后台服务降噪, 开机自启清理, 无人值守防休眠,
  diagnose Windows performance, ghost RAM, Non-Paged Pool, Modern Standby.
  Do NOT use for Linux/macOS, BIOS overclocking, registry boosters, RAM cleaners, or disabling AV.
---

# Windows Perf Ops — Windows 性能与功耗运维大师

> 回复语言：始终使用用户提问所用的语言（中文提问用中文回复，English question -> English answer）。

An evidence-first, anti-snake-oil Windows 10/11 performance and power operations skill.
It combines **locale-independent read-only diagnostics** (including **zero-admin, zero-WDK
kernel Non-Paged Pool tag attribution**), **remote-control & unattended-agent safety guards**,
**Dry-Run + single-UAC reversible execution with LIFO rollback**, and **12-metric before/after
quantified verification**.

---

## Core Safety & Interaction Rules (Non-Negotiable)

1. **Anti-Snake-Oil Red Lines (Hard Refused)**:
   NEVER apply cargo-cult Windows "boosters": `DisablePagingExecutive`, `LargeSystemCache`,
   `ClearPageFileAtShutdown`, working-set RAM cleaners (`EmptyWorkingSet`), blind disabling
   of `SysMain`/`WSearch`/PageFile, or disabling active antivirus (`WinDefend`, third-party AV
   daemons). [invoke-perf-plan.ps1](./scripts/invoke-perf-plan.ps1) hard-blocks these in code.
2. **Read-Only Discovery First & Locale-Independent Telemetry**:
   Always run [perf-audit.ps1](./scripts/perf-audit.ps1) before proposing any mutation.
   Never parse localized `powercfg` text or assume English `Get-Counter` names on hybrid-locale
   Windows (`System=zh-CN` + `UI=en-US`). Rely on `psapi.dll` `GetPerformanceInfo`,
   `ntdll.dll` `NtQuerySystemInformation(22)`, `Win32_PerfFormattedData_*`, Power Overlay GUIDs,
   and `powercfg /batteryreport /xml`.
3. **Unattended Agent, Dev Server & Remote-Control Guardrails**:
   - Never kill a high-memory dev process (`node`, `vite`, `python`, `java`) without inspecting
     its **parent process, creation time, and active TCP `Established` connections** first.
   - Never disarm Ethernet/Wi-Fi Wake-on-LAN (`powercfg /devicedisablewake`) if the user relies
     on remote control or remote wake — disarm only accidental bump devices (mice) unless
     explicitly instructed otherwise.
   - Distinguish **AC Screen-Off (`VIDEOIDLE`)** from **AC Sleep (`STANDBYIDLE`)**: under
     Modern Standby (`S0ix`), AC sleep suspends unattended background AI agents/builds.
4. **Mandatory `AskUserQuestion` Checkpoints & Dual-Switch Authorization Gate**:
   - Use the host runtime's structured choice tool (`ask_question` / `AskUserQuestion`) to let
     the user select exact tweaks and approve execution.
   - Always preview via default **Dry-Run** first (0 mutations); execute ONLY with
     `-Execute -ConfirmedByUser` after explicit imperative approval.
5. **Split Privilege Planes, Single UAC Launcher & LIFO Rollback**:
   - Execute user-mode actions (`HKCU StartupApproved\Run`, `.wslconfig`) first and generate
     `undo.ps1`.
   - Package all elevated actions (Power Overlay via `powrprof.dll` `PowerSetActiveOverlayScheme`,
     `powercfg` timeouts/wake devices, `sc.exe config start= demand`, Scheduled Tasks, and
     optional read-only `sleepstudy`/`requests`/`waketimers` deep audit) into **ONE** elevated
     launcher via [new-admin-launcher.ps1](./scripts/new-admin-launcher.ps1), with pre-generated
     `active_power_scheme.pow` backup and `undo_admin.ps1` / `run_undo_admin.cmd`.
   - **Win11 PowerSchemes ACL Trap**: NEVER write `HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes`
     directly via `Set-ItemProperty` (fails with `PermissionDenied` even as Admin due to
     TrustedInstaller ACL); always call `powrprof.dll` `PowerSetActiveOverlayScheme`.

---

## End-to-End 4-Stage Workflow

Resolve `<SKILL_DIR>` to the directory containing this `SKILL.md`.

### Stage 1: Zero-Admin 6-Phase Read-Only Audit
1. Load [perf-diagnosis-playbook.md](./references/perf-diagnosis-playbook.md) for Ghost RAM
   attribution, kernel Pool Tag decoding, Power Overlay GUIDs, S0ix rules, and privilege boundaries.
2. Run [perf-audit.ps1](./scripts/perf-audit.ps1) and capture the **Before** JSON baseline:
   ```powershell
   pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\perf-audit.ps1" -OutJson "<TEMP>\perf_before.json"
   ```
   Collects 100% read-only without requiring Admin:
   - **Host & Privilege**: `IsAdmin`, OS build, `System`/`UI` locales, CPU/GPUs, AC/DC status, uptime.
   - **Memory & Ghost RAM**: `GetPerformanceInfo` (Physical, Commit/Peak, Kernel Paged & Non-Paged),
     `Pages/sec`, Process WS/Private sums vs OS InUse delta, **Top Non-Paged Pool Tags via
     `NtQuerySystemInformation(22)`**, PageFile usage, WSL2 `vmmem` & `.wslconfig`, Top process groups.
   - **CPU, DPC & Power Mode**: Active power scheme, AC/DC Power Mode Overlay GUIDs, AC/DC Video &
     Sleep idle timeouts, DPC/Interrupt %, Disk queue/busy %, Top cumulative CPU burners.
   - **Sleep, Wake & Battery**: `S0ix` detection, `wake_armed` device list, non-admin
     `powercfg /batteryreport /xml` health/cycles (fallback when `BatteryStaticData` WMI fails).
   - **Background Tax & Events**: `HKCU StartupApproved\Run`, non-System32 running services,
     enabled non-Microsoft Scheduled Tasks, `Kernel-Power` ID 507 S0ix exits (7d), and
     provider-scoped `Kernel-Processor-Power` ID 37 throttle events (7d).
   - **Security Center AV**: `root/SecurityCenter2` active AV check before touching Defender cmdlets.
   - **Restricted shells**: If CIM access is denied, use the available native memory and power
     readings. Report `unavailable_probes` and treat null metrics as unobserved.
3. Present ranked P0/P1/P2 findings and **STOP** — use `AskUserQuestion` to let the user select
   remediation items (always verifying remote-control / unattended-agent needs before proposing
   network wake disarm or sleep timeout changes).

### Stage 2: Build Reversible Plan & Dry-Run Preview
0. Generate a draft plan from the audit's machine-readable `structured_findings`. Only
   `remediation_class: automatic` findings become actions; `manual` findings are listed under
   `skipped_findings` and their review-only candidates stay in the audit JSON:
   ```powershell
   pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\plan-from-audit.ps1" -AuditPath "<TEMP>\perf_before.json" -OutPlan "<PLAN_JSON>"
   ```
   Review and trim the draft before proceeding. Never convert manual service/task candidates
   into actions without an explicit user selection.
1. Construct a structured JSON plan per [plan-schema.md](./references/plan-schema.md) targeting
   only user-selected items. Optionally include `admin_deep_audit` to collect `powercfg /sleepstudy`,
   `/requests`, `/waketimers`, and thermal zones inside the same single UAC prompt.
2. Run default **Dry-Run** preview (zero mutations):
   ```powershell
   pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\invoke-perf-plan.ps1" -PlanPath "<PLAN_JSON>"
   ```
3. Present the exact Dry-Run action list, side effects, and rollback coverage via `AskUserQuestion`
   for explicit imperative execution approval.

### Stage 3: Split-Privilege Authorized Execution & Single UAC Launcher
After explicit approval, run with both authorization switches:
```powershell
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\invoke-perf-plan.ps1" -PlanPath "<PLAN_JSON>" -Execute -ConfirmedByUser
```
- User-mode actions execute immediately and generate `<runDir>\undo.ps1`.
- Elevated actions package into `<runDir>\run_admin_perf.cmd` (plus `<runDir>\run_undo_admin.cmd`).
- Hand `<runDir>\run_admin_perf.cmd` to the user for a single UAC confirmation and wait for
  `=== ADMIN APPLY COMPLETE ===`.

### Stage 4: 12-Metric Before/After Quantified Verification
1. Capture the **After** JSON snapshot and generate the quantified delta table:
   ```powershell
   pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\perf-audit.ps1" -OutJson "<TEMP>\perf_after.json"
   pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\compare-perf.ps1" -BeforeJson "<TEMP>\perf_before.json" -AfterJson "<TEMP>\perf_after.json"
   ```
2. If `admin_deep_audit` ran, inspect `<runDir>\deep_audit\power_requests.txt`, `wake_timers.txt`,
   `thermals.txt`, and `sleepstudy.xml` to surface hidden `SYSTEM` sleep blockers or battery drain.
3. Report honest physical-RAM interpretation (e.g., freed Commit/handles on a RAM-constrained host
   may let active apps pull pages back from pagefile, while accumulated kernel pool clears cleanly
   on next reboot) alongside exact backup and LIFO undo script paths.

---

## Reference Index

- [perf-diagnosis-playbook.md](./references/perf-diagnosis-playbook.md) — Ghost RAM formulas, Pool Tag meanings, Power Overlay GUIDs, S0ix & unattended-agent rules, Win11 traps, anti-snake-oil list
- [plan-schema.md](./references/plan-schema.md) — JSON action schema for `invoke-perf-plan.ps1`
- [real-workstation-case.md](./examples/real-workstation-case.md) — Verified anonymized 16 GB developer laptop before/after case study
