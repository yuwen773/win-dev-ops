<sub>🌐 <a href="README.md">中文</a> · <b>English</b> · 🚀 <a href="https://yuwen773.github.io/win-dev-ops/">Interactive Homepage (GitHub Pages)</a></sub>

<div align="center">

<img src="assets/logo.svg" alt="win-dev-ops logo" width="84" height="84" />

# Win Dev Ops

### Deterministic Windows 10/11 Developer Workstation Cockpit & Multi-Runtime Agent Plugin

> One PowerShell 7 deterministic engine delivered in two native forms — a **Tauri v2 Liquid Glass desktop app** and a **four-runtime Agent Plugin Suite** — covering Storage, Wi-Fi/TUN Network, Flat-App Boxing, Memory/Power, and PATH/Encoding with zero-admin triage, Dry-Run previews, single-UAC elevation, Time Machine LIFO rollback, and a 7-day Quarantine Vault.

[![Project Site](https://img.shields.io/badge/Homepage-yuwen773.github.io%2Fwin--dev--ops-38bdf8)](https://yuwen773.github.io/win-dev-ops/)
[![Desktop Preview](https://img.shields.io/badge/Desktop-v1.0.0%20Preview%201-a855f7)](https://github.com/yuwen773/win-dev-ops/releases/tag/desktop-v1.0.0-preview.1)
[![skills.sh](https://skills.sh/b/yuwen773/win-dev-ops)](https://skills.sh/yuwen773/win-dev-ops)
[![Plugin CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml)
[![Desktop CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-ci.yml)
[![Desktop Release](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-release.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-release.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

[**Homepage**](https://yuwen773.github.io/win-dev-ops/) · [**Two Form Factors**](#two-form-factors-desktop-app--agent-plugin) · [**Download Desktop Preview**](#win-dev-ops-desktop-v100-preview-1) · [**Install Agent Plugin**](#install-the-agent-plugin-4-runtimes) · [**6 Built-in Capabilities**](#six-capabilities-1-triage--5-specialists) · [**Verification & Scope**](#development-verification--release-scope)

</div>

---

<img src="assets/demo.gif" alt="win-dev-ops read-only triage and Java recovery" width="100%" />
<sub>
<b>Demo</b> · The triage scorecard uses synthetic data; the toolchain case shows Java recovering to Corretto 21 LTS.<br/>
🌐 <a href="https://yuwen773.github.io/win-dev-ops/">Explore the interactive Desktop-style landing page</a> · 🎬 <a href="https://github.com/yuwen773/win-dev-ops/releases/download/v1.0.0/win-dev-ops-promo.mp4">Full five-act MP4 (28s, 720p / 30 fps)</a>
</sub>

---

## Two Form Factors: Desktop App + Agent Plugin

Diagnostics, thresholds, Dry-Run previews, split-privilege execution, and LIFO rollbacks all live in the same PowerShell 7 engine:

| Form Factor | Best For | Highlights | Get It |
|---|---|---|---|
| **Win Dev Ops Desktop** | Visual five-pillar health checks, directory size drill-down, diff review & one-click undo | Tauri v2 + React 19 + Glisse Liquid Glass cockpit, live Rust telemetry capsules, Execution Drawer, Time Machine & 7-day Quarantine Vault | [Download v1.0.0 Preview 1](https://github.com/yuwen773/win-dev-ops/releases/tag/desktop-v1.0.0-preview.1) |
| **Agent Plugin Suite** | Natural-language diagnosis and safe remediation inside AI coding agents | 1 zero-admin triage dispatcher + 5 specialist skills + lean `rules/AGENTS.md`; drafted plans can be sent to the Desktop **AI Inbox** for approval | `npx skills add yuwen773/win-dev-ops` |

---

## Win Dev Ops Desktop (v1.0.0 Preview 1)

- **Unified Five-Pillar Cockpit**: `TriageDeck`, `StorageStudio`, `NetworkMatrix`, `AppBoxer`, `PerfPowerLab`, and `EnvDoctor` share live telemetry capsules, run history, AI Inbox, and tray quick actions.
- **Four-Stage Execution Drawer**: Read-only audit → structured Dry-Run bound to a plan digest → split normal-user and single-UAC phases → Time Machine LIFO Undo (caches go to a 7-day same-volume Quarantine Vault; permanent deletes require double confirmation).
- **Native Footprint**: `zh-CN` / `en-US`, Dark Aurora / Light Glass themes, Reduce Transparency mode, and a **2.74 MB** NSIS installer.

### Unsigned Preview Downloads (Windows x64)

| Package | Size | Notes | Download |
|---|---:|---|---|
| **NSIS Per-User Installer** | 2.74 MB | Uses online WebView2 bootstrapper when missing | [`Win.Dev.Ops.Desktop_1.0.0_x64-setup.exe`](https://github.com/yuwen773/win-dev-ops/releases/download/desktop-v1.0.0-preview.1/Win.Dev.Ops.Desktop_1.0.0_x64-setup.exe) |
| **Portable ZIP** | 3.86 MB | Extract-and-run (89 files); requires system WebView2 | [`win-dev-ops-desktop-portable-x64.zip`](https://github.com/yuwen773/win-dev-ops/releases/download/desktop-v1.0.0-preview.1/win-dev-ops-desktop-portable-x64.zip) |
| **SHA-256 Manifest** | 209 B | Re-verified against GitHub Release downloads | [`SHA256SUMS.txt`](https://github.com/yuwen773/win-dev-ops/releases/download/desktop-v1.0.0-preview.1/SHA256SUMS.txt) |

> **Runtime & Preview Notice**: This is an **unsigned preview release** (`NotSigned`) requiring PowerShell 7 (when missing, the app guides installation via `winget install Microsoft.PowerShell` and supports in-window redetection). Verify integrity after download:
> ```powershell
> Get-FileHash .\Win.Dev.Ops.Desktop_1.0.0_x64-setup.exe -Algorithm SHA256
> ```

---

## Install the Agent Plugin (4 Runtimes)

Zero external API keys required. Ships native manifests for Antigravity, OpenAI Codex, Claude Code, and `skills.sh`:

```bash
# Universal (skills.sh — Antigravity, Codex, Claude Code, Cursor, OpenCode)
npx skills add yuwen773/win-dev-ops

# Targeted skill installs
npx skills add yuwen773/win-dev-ops -g -a codex -y
npx skills add yuwen773/win-dev-ops -g -a claude-code -y

# Antigravity native plugin (single toggle for all 6 skills + shared rules/AGENTS.md)
git clone https://github.com/yuwen773/win-dev-ops "$env:USERPROFILE\.gemini\config\plugins\win-dev-ops"
```

For native Codex or Claude Code marketplace installs:

```powershell
# OpenAI Codex (from repo or downloaded bundle root)
codex plugin marketplace add .
codex plugin add win-dev-ops@win-dev-ops

# Claude Code
/plugin marketplace add yuwen773/win-dev-ops
/plugin install win-dev-ops@win-dev-ops
```

First prompt to try:

```text
Run a read-only five-pillar health check. Show measured, unknown, and skipped results, then let me select a specialist. Temporary reports are fine. Leave system settings and target files untouched.
```

---

## Six Capabilities (1 Triage + 5 Specialists)

| Skill | Role | Canonical Source Repo (Tag-Pinned) | Core Mechanism & Guardrails |
|---|---|---|---|
| **`win-dev-triage`** | **Read-Only Triage** | Native (`v1.0.1`) | Zero-admin 5-pillar scorecard reporting measured, unknown, and skipped states without system mutations |
| **`windows-storage-ops`** | **Storage** | [windows-storage-ops](https://github.com/yuwen773/windows-storage-ops) `@v1.1.2` | `rstrtmgr.dll` file-lock diagnosis, atomic `[IO.Directory]::Move` / `robocopy` migration, 7-day Quarantine Vault |
| **`windows-network-ops`** | **Network** | [windows-network-ops](https://github.com/yuwen773/windows-network-ops) `@v1.0.0` | 4-plane proxy audit (TUN/WinINET/WinHTTP/Env), Wi-Fi BSS IE, `--noproxy "*"` direct probes & profile switching |
| **`windows-app-migrate`** | **App Boxing** | [windows-app-migrate](https://github.com/yuwen773/windows-app-migrate) `@v1.0.0` | 4-signal ownership attribution, blocks unsafe root `Uninstall.exe`, Win11 Sparse Appx & pointer remapping |
| **`windows-perf-ops`** | **Perf & Power** | [windows-perf-ops](https://github.com/yuwen773/windows-perf-ops) `@v1.0.0` | Zero-WDK `NtQuerySystemInformation(22)` Non-Paged Pool tags, `powrprof.dll` Power Overlay, anti-snake-oil guard |
| **`windows-env-ops`** | **Environment** | [windows-env-ops](https://github.com/yuwen773/windows-env-ops) `@v1.0.0` | `APPEXECLINK (0x8000001B)` Store-stub decoder, preserves `REG_EXPAND_SZ`, rejects forced OS Beta UTF-8, redacted baseline |

---

## Single Source of Truth Architecture

Each specialist maintains its own canonical repository; [sync-manifest.json](sync-manifest.json) locks exact release tags and full commit SHAs, verified by [scripts/sync-skills.ps1](scripts/sync-skills.ps1) before staging.

```text
win-dev-ops/
├── desktop/                            # Tauri v2 + React 19 + Glisse desktop cockpit (see desktop/README.md)
│   ├── src/                            # Five-pillar cockpit, execution drawer, preference shell
│   └── src-tauri/                      # Rust native telemetry and PowerShell 7 engine orchestration
├── site/                               # Static GitHub Pages landing site (deployed to yuwen773.github.io/win-dev-ops)
├── skills/                             # 1 native triage dispatcher + 5 tag-pinned specialists
├── rules/AGENTS.md                     # Lean routing table + 6 cross-domain guardrails (<= 45 lines)
├── plugin.json                         # Multi-runtime manifests (+ .codex-plugin & .claude-plugin)
├── scripts/                            # desktop-run.ps1 / sync-skills.ps1 / verify-plugin.ps1
└── sync-manifest.json                  # Exact tag + commit lockfile
```

---

## Development, Verification & Release Scope

```powershell
# Desktop dev mode (Node 22, PowerShell 7, Rust stable, MSVC)
cd desktop; npm ci; npm run tauri dev

# Offline desktop packaging (NSIS, Portable ZIP, SHA256SUMS.txt)
pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\desktop\scripts\package-release.ps1 -Offline

# Desktop frontend gate (typecheck, Glisse isolation, Vitest, build, bundle size)
npm --prefix .\desktop run verify

# Plugin suite verification gate & remote pin check
pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-plugin.ps1
pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\scripts\sync-skills.ps1 -SourceMode Remote -Check
```

| Verification Area | Status | Evidence & Notes |
|---|---|---|
| Desktop CI, Plugin CI, Tag Packaging & SHA-256 | **Verified** | All three workflows pass on `main` and `desktop-v1.0.0-preview.1`; Release assets re-downloaded and hash-verified |
| Clean Windows Non-Admin & Multi-Machine Matrix ([#9](https://github.com/yuwen773/win-dev-ops/issues/9)) | **Pending** | Clean-VM NSIS install/launch/uninstall, Portable launch, real missing PowerShell 7 recovery, Win10, English Win11, low-RAM, real UAC/Undo |
| Signed V1.0 GA (Authenticode + Tauri Updater) | **Planned** | Requires Authenticode cert/timestamp, Tauri updater signing keys/channel, and upgrade/tamper-rejection checks |

---

## License

[MIT](LICENSE)
