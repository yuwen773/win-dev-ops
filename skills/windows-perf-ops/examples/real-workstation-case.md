# Real Workstation Case Study (Anonymized)

## Host Context
- **Hardware**: 16 GB RAM (`15.18 GB` usable) Windows 11 Build 26200 developer laptop (8C/16T CPU + dGPU + iGPU + 2 virtual display adapters), hybrid locale (`System=zh-CN`, `UI=en-US`), 5d 9h uptime, plugged into AC power.
- **Usage Pattern**: Heavy multi-AI-agent + IDE + dual-browser + WSL2/Docker development, plus unattended overnight AC runs and remote desktop access.

## Stage 1 Findings (100% Read-Only, Non-Admin)
1. **P0 — Physical RAM Starvation & 1.97 GB Non-Paged Pool**:
   - `14.67 / 15.18 GB` (`96.6%`) physical RAM in use, `0.51 GB` available, `669–996 Pages/sec`.
   - Commit Charge `36.13 / 51.18 GB`, **Peak `52.01 GB`** (hit Commit Limit ceiling!).
   - Zero-admin `NtQuerySystemInformation(22)` revealed top Non-Paged Pool consumers:
     `File` (`425.6 MB`, 1.11M unfreed file objects), `EtwB` (`229.5 MB`), `smNp`/`smCB`/`smBt` (`133 MB`), `NVRM`+`DAL3` (`115 MB`), `cckT` (`105.7 MB`).
   - Inspection of a `1.64 GB` Private `node`/`vite` process showed it was started 55 min earlier by an active coding agent with an `Established` TCP connection on `:5173` — **correctly preserved untouched**.
2. **P0 — AC Power Mode Stuck on Best Power Efficiency**:
   - Even while plugged into AC at 100% battery (`92.5%` health, 46 cycles via non-admin `powercfg /batteryreport /xml`), `ActiveOverlayAcPowerScheme` was `961cc777-2547-4f9d-8174-7d86181b8a7a` (`Best Power Efficiency`).
3. **P1 — S0ix Wake Churn & Unattended AC Sleep Conflict**:
   - 77 Modern Standby exits (`Kernel-Power` ID 507) in 7 days, including accidental `Input Mouse` wakeups.
   - `AC STANDBYIDLE` was `1800s` (30 min), conflicting with unattended AC coding-agent runs.
   - 2.5GbE Ethernet wake and remote desktop service were **explicitly preserved** for remote access.
4. **P1 — Background Service & Startup Tax**:
   - 16 third-party auto-start running services (including EOL Flash Helper, dual vendor updaters, unused VMware USB arbitration, PC Manager burning `2,503s` CPU), 13 enabled HKCU startup items, 18 non-MS scheduled tasks.

## Stage 2–4 Execution & 12-Metric Verified Result
- User-mode actions (`3` HKCU `StartupApproved\Run` entries) executed first with `undo.ps1`.
- Admin actions (`14`, including `powercfg /export` backup, AC overlay switch via `powrprof.dll`, AC sleep timeout = `0s`, mouse-only wake disarm, 6 services → `Manual` + stop, 3 updater scheduled tasks disabled, and read-only `sleepstudy`/`requests`/`waketimers`/`thermals` deep audit) ran in **ONE** UAC confirmation with pre-generated `undo_admin.ps1`.

| Metric | Before | After | Delta |
|---|---|---|---|
| AC Power Mode Overlay | Best Power Efficiency | **Balanced** | **CHANGED** (`API rc=0`) |
| AC Sleep Timeout (sec) | `1800` | **`0` (Never)** | **`-1800s`** (30m screen-off & DC sleep preserved) |
| Wake-Armed Devices | `5` | **`3`** | **`-2`** (mice disarmed; keyboards + 2.5GbE preserved) |
| 3rd-Party Running Services | `16` | **`10`** | **`-6`** |
| Total Running Services | `132` | **`126`** | **`-6`** |
| HKCU Enabled Startup Items | `13` | **`10`** | **`-3`** |
| Non-MS Enabled Scheduled Tasks | `18` | **`15`** | **`-3`** |
| Commit Charge Total | `36.13 GB` | **`35.12 GB`** | **`-1.01 GB`** |
| Kernel Non-Paged Pool | `1.97 GB` | **`1.84 GB`** | **`-0.13 GB`** |
| OS Total Handles | `311,876` | **`307,835`** | **`-4,041`** |

## Key Live-Host Engineering Lessons Encoded into v1.0.0
1. **Win11 `PowerSchemes` Registry ACL**: Raw `Set-ItemProperty` fails with `PermissionDenied` even as Admin; calling `powrprof.dll` `PowerSetActiveOverlayScheme` succeeded cleanly (`rc=0`).
2. **Honest Physical RAM Reporting**: Under extreme Commit pressure (`35+ GB` on `16 GB` RAM), freeing `1.01 GB` Commit lets active foreground apps pull pages back from pagefile into physical RAM; the remaining multi-day `File`/`EtwB` Non-Paged Pool clears cleanly on next planned reboot.
3. **Deep Audit Insight**: `powercfg /requests` revealed a campus-network guard service already holding a `SYSTEM` power request (`Screen Off` sessions in `sleepstudy.xml`), while `AC STANDBYIDLE = 0` ensures deterministic unattended runs regardless of third-party services.
