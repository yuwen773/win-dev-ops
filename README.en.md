<sub>🌐 <a href="README.md">中文</a> · <b>English</b></sub>

<div align="center">

<img src="assets/logo.svg" alt="win-dev-ops logo" width="84" height="84" />

# Win Dev Ops Suite | All-in-One Windows 10/11 Developer Workstation Plugin

> *"One install for all 5 Windows developer workstation pillars — Storage, Network/TUN, App Boxing, Performance/Power, and Environment/PATH — fronted by a zero-admin read-only triage dashboard (25-second default probe budget) and lean shared safety rules. Native support for Antigravity, OpenAI Codex, Claude Code, and skills.sh."*

[![Plugin Suite](https://img.shields.io/badge/Plugin%20Suite-win--dev--ops-0ea5e9)](plugin.json)
[![skills.sh](https://skills.sh/b/yuwen773/win-dev-ops)](https://skills.sh/yuwen773/win-dev-ops)
[![Plugin CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml)
[![Runtimes](https://img.shields.io/badge/Runtime-Antigravity%20%7C%20Codex%20%7C%20Claude%20Code%20%7C%20Cursor-10b981)](plugin.json)
[![Zero API](https://img.shields.io/badge/API%20Key-Zero%20Required-brightgreen)](plugin.json)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

</div>

---

<img src="assets/demo.gif" alt="win-dev-ops read-only triage and Java recovery" width="100%" />
<sub>
<b>Demo</b> · The triage scorecard uses synthetic data. The toolchain case shows Java recovering from a failed launch to Corretto 21 LTS.<br/>
🎬 <a href="https://github.com/yuwen773/win-dev-ops/releases/download/v1.0.0/win-dev-ops-promo.mp4">Full five-act MP4 (28 seconds, 720p / 30 fps)</a> · Generated from the <a href="demo/promo/index.html">HTML stage</a> and <a href="demo/promo/record_promo.py">export script</a>.
</sub>

---

## What's Inside (1 Triage Dispatcher + 5 Specialists + Lean `rules/AGENTS.md`)

Supported moves and configuration changes can be rolled back. Permanent deletion is irreversible and requires separate confirmation.

| Skill | Role | Canonical Source Repo (Tag-Pinned) | Key Capability |
|---|---|---|---|
| **`win-dev-triage`** | **Read-Only Triage** | Native (`v1.0.1`) | Five-pillar scorecard with measured, unknown, and skipped states, followed by specialist selection |
| **`windows-storage-ops`** | **Storage** | [windows-storage-ops](https://github.com/yuwen773/windows-storage-ops) `@v1.1.2` | Deep disk audit, `rstrtmgr.dll` file-lock diagnosis, safe cache cleanup, WSL/Docker relocation |
| **`windows-network-ops`** | **Network** | [windows-network-ops](https://github.com/yuwen773/windows-network-ops) `@v1.0.0` | 4-plane proxy audit (TUN/WinINET/WinHTTP/Env), Wi-Fi/Mesh BSS IE, offline TUN-OFF baseline, profiles |
| **`windows-app-migrate`** | **App Boxing** | [windows-app-migrate](https://github.com/yuwen773/windows-app-migrate) `@v1.0.0` | 4-signal ownership attribution, root-installed `.exe`/`.dll` boxing, Win11 Sparse Appx & pointer remap |
| **`windows-perf-ops`** | **Perf & Power** | [windows-perf-ops](https://github.com/yuwen773/windows-perf-ops) `@v1.0.0` | Zero-WDK `NtQuerySystemInformation(22)` Non-Paged Pool tags, `powrprof.dll` overlay, S0ix sleep |
| **`windows-env-ops`** | **Environment** | [windows-env-ops](https://github.com/yuwen773/windows-env-ops) `@v1.0.0` | Zero-admin `APPEXECLINK` Store-stub decoder, PATH shadowing, GBK/LongPaths switches, fail-closed baseline |

---

## Install Across All 4 Runtimes

```bash
# Universal (skills.sh — Antigravity, Codex, Claude Code, Cursor, OpenCode)
npx skills add yuwen773/win-dev-ops

# Install skill files for Codex
npx skills add yuwen773/win-dev-ops -g -a codex -y

# Claude Code targeted install (also supports /plugin marketplace add yuwen773/win-dev-ops)
npx skills add yuwen773/win-dev-ops -g -a claude-code -y

# Antigravity native plugin (single toggle for all 6 skills + shared rules/AGENTS.md)
git clone https://github.com/yuwen773/win-dev-ops "$env:USERPROFILE\.gemini\config\plugins\win-dev-ops"
```

For native Codex plugin installation, run these commands from the downloaded bundle:

```powershell
codex plugin marketplace add .
codex plugin add win-dev-ops@win-dev-ops
```

First prompt to try:
```text
Run a read-only five-pillar health check. Show measured, unknown, and skipped results, then let me select a specialist. Temporary reports are fine. Leave system settings and target files untouched.
```

---

## Single Source of Truth & Verification

The sync verifies both the release tag and full commit in [sync-manifest.json](sync-manifest.json). It stages and verifies all payloads before replacing the skills directory.

```powershell
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-plugin.ps1
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\sync-skills.ps1 -SourceMode Remote -Check
```

CI checks Codex and Claude Code native installation separately from skills.sh. Model routing runs when credentials are available. Release acceptance also covers the Antigravity desktop and clean Windows 10 and 11 environments, including English and Chinese locales, non-admin operation, UAC cancellation, and disconnected recovery.

---

## License

[MIT](LICENSE)
