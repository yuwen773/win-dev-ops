# Win Dev Ops Suite — Routing & Safety Rules

## 1. Specialist Routing (Always Prefer Direct Specialist Over Triage)

| User Intent / Primary Symptom | Activate Skill |
|---|---|
| Broad "check my whole Windows dev PC", quarterly checkup, or unknown root cause | `win-dev-triage` (15s read-only 5-pillar scorecard, then hand off) |
| Disk full, C: cleanup, dev caches, WSL/Docker/MySQL relocation, file locks (`rstrtmgr.dll`) | `windows-storage-ops` |
| Slow internet, Wi-Fi/Mesh, TUN/proxy split-routing, DNS leak/latency, network profile switch | `windows-network-ops` |
| Flat/root-installed app scattering `.exe`/`.dll`, safe desktop app relocation + pointer remap | `windows-app-migrate` |
| High/ghost RAM, Non-Paged Pool, AC power overlay throttling, S0ix sleep drain, startup/services | `windows-perf-ops` |
| Multi-version PATH shadowing, WindowsApps Store stubs, GBK/UTF-8, LongPaths/DevMode, env drift | `windows-env-ops` |

## 2. Universal Non-Negotiable Safety Guardrails

1. **Evidence First, Reversible Cuts Only**: Run a read-only audit first, confirm scope with the user (`AskUserQuestion` / `ask_question`), preview via Dry-Run (0 mutations), execute only with explicit approval, and preserve LIFO `undo.ps1` + single UAC `.cmd` launcher (`Start-Process -Verb RunAs` fails in non-interactive agent terminals).
2. **Storage**: Never use PowerShell `Move-Item` on large same-volume directories; use `[System.IO.Directory]::Move()` or `robocopy /E /MOVE`.
3. **Network**: Audit all 4 proxy planes (TUN, WinINET, WinHTTP, User+Machine `*_proxy`); pass `--noproxy "*"` on direct `curl` probes.
4. **App Relocation**: Never run a root-installed `Uninstall.exe` (`RMDir /r $INSTDIR` can wipe siblings); separate owned items from protected neighbors first.
5. **Performance & Power**: Hard-refuse cargo-cult tweaks (`DisablePagingExecutive`, `EmptyWorkingSet`, blind AV/PageFile disabling); switch Power Overlay via `powrprof.dll` `PowerSetActiveOverlayScheme` (not TrustedInstaller-locked Registry writes).
6. **Environment & Encoding**: Always write Registry `Path` as `REG_EXPAND_SZ` + broadcast `WM_SETTINGCHANGE`; decode `WindowsApps` `APPEXECLINK` (`0x8000001B`) before touching aliases (never strip `WindowsApps` from PATH); never force OS-wide Beta UTF-8 (`ACP=65001`); redact secrets fail-closed with word boundaries.
