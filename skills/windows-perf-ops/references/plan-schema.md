# Performance Plan JSON Schema (`invoke-perf-plan.ps1`)

Every remediation run is driven by a declarative JSON plan validated before Dry-Run or Execution.

## Top-Level Structure

```json
{
  "plan_name": "workstation_tuning",
  "description": "Human-readable summary of approved reversible tweaks",
  "actions": [ ... ]
}
```

## Generated Drafts (`plan-from-audit.ps1`)

`perf-audit.ps1 -OutJson` writes a machine-readable `structured_findings[]` array next to the
legacy human-readable `findings[]` strings. Each entry follows this shape:

```json
{
  "code": "P0_AC_POWER_OVERLAY_EFFICIENCY",
  "severity": "P0",
  "title": "AC power is pinned to Best Power Efficiency",
  "remediation_class": "automatic",
  "evidence": { "ac_overlay_guid": "961cc777-..." },
  "suggested_actions": [ { "type": "set_power_overlay", "power_source": "AC", "target_overlay": "best_performance" } ],
  "candidates": [],
  "rationale": "Switch via powrprof.dll; undo_admin.ps1 restores the prior overlay."
}
```

- `remediation_class: automatic` — safe, reversible actions that may be drafted.
- `remediation_class: manual` — requires human judgement; only `candidates` are provided
  (service/task/process options) and they are never auto-applied.
- `remediation_class: informational` — no action.

`plan-from-audit.ps1 -AuditPath <audit.json> -OutPlan <plan.json>` converts automatic findings
into an `invoke-perf-plan.ps1` draft. The draft adds `source_audit`, `generated_by`,
`generated_at`, and `skipped_findings[]`. Generation is read-only with respect to the system;
the draft MUST still go through the default Dry-Run and explicit user approval. If no automatic
actions exist, the script exits `3` and writes nothing.


## Supported Action Types

### User-Mode Plane (Executed First, Reverted by `undo.ps1`)

#### 1. `disable_startup_hkcu`
Reversibly disables an `HKCU` logon entry via `StartupApproved\Run` (`0x03` binary flag — identical
to Task Manager Disable, preserving the original `Run` command string).
```json
{
  "type": "disable_startup_hkcu",
  "entry_name": "ExampleUpdater",
  "registry_root": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run"
}
```
- `registry_root` is optional (defaults to `HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run`; used by sandbox CI tests).

#### 2. `set_wslconfig`
Backs up existing `%USERPROFILE%\.wslconfig` to `backup\wslconfig.bak` and writes UTF-8 (no BOM) config.
```json
{
  "type": "set_wslconfig",
  "wslconfig_path": "",
  "content": "[wsl2]\nmemory=4GB\nswap=2GB\n\n[experimental]\nautoMemoryReclaim=gradual\nsparseVhd=true\n"
}
```
- `wslconfig_path` is optional (defaults to `%USERPROFILE%\.wslconfig`).

---

### Admin Plane (Packaged into ONE UAC `.cmd` Launcher, Reverted by `undo_admin.ps1`)

#### 3. `set_power_overlay`
Exports the active power scheme (`powercfg /export`), then switches AC or DC Effective Power Mode
Overlay cleanly via `powrprof.dll` `PowerSetActiveOverlayScheme` (avoids Win11 TrustedInstaller
registry ACL errors).
```json
{
  "type": "set_power_overlay",
  "power_source": "AC",
  "target_overlay": "balanced"
}
```
- `target_overlay`: `balanced`, `best_power_efficiency`, `best_performance`, or exact GUID.

#### 4. `set_power_idle_timeout`
Updates AC or DC screen-off or sleep timeout via `powercfg /setacvalueindex` or `/setdcvalueindex`
and activates `SCHEME_CURRENT`.
```json
{
  "type": "set_power_idle_timeout",
  "subgroup": "SUB_SLEEP",
  "setting": "STANDBYIDLE",
  "power_source": "AC",
  "seconds": 0
}
```
- Use `seconds: 0` for "Never" (e.g., AC sleep = Never while keeping `SUB_VIDEO`/`VIDEOIDLE` = 1800s).

#### 5. `disable_wake_device`
Disarms a wake-enabled device via `powercfg /devicedisablewake`. Reverted via `/deviceenablewake`.
```json
{
  "type": "disable_wake_device",
  "device_name": "HID-compliant mouse"
}
```

#### 6. `set_service_manual`
Changes a non-protected service to `Manual` via `sc.exe config "<name>" start= demand` (never deletes
or uninstalls) and optionally stops it (`stop_now: true`). Preserves exact prior `auto` vs
`delayed-auto` and running state for `undo_admin.ps1`.
```json
{
  "type": "set_service_manual",
  "service_name": "ExampleUpdaterService",
  "stop_now": true
}
```
- **Hard Guard**: Protected OS, networking, and security services are rejected before execution.

#### 7. `disable_scheduled_task`
Disables a non-Microsoft scheduled task via `Disable-ScheduledTask`. Reverted via `Enable-ScheduledTask`.
```json
{
  "type": "disable_scheduled_task",
  "task_path": "\\",
  "task_name": "ExampleUpdateTask"
}
```

#### 8. `admin_deep_audit`
Strictly read-only elevated collection inside the same single UAC prompt: writes `sleepstudy.xml`,
`sleepstudy.html`, `power_requests.txt`, `wake_timers.txt`, and `thermals.txt` into `<runDir>\deep_audit\`.
```json
{
  "type": "admin_deep_audit"
}
```

## Hard-Blocked Types (Safety Guard)
Any plan containing `disable_paging_executive`, `clear_pagefile_shutdown`, `empty_working_set`,
`ram_cleaner`, `disable_defender`, `disable_pagefile`, or `registry_booster` exits non-zero before
touching the system.
