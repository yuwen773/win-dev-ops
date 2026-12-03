<sub>🌐 <a href="README.md">中文</a> · <b>English</b></sub>

<div align="center">

<img src="assets/logo.svg" alt="win-dev-ops logo" width="84" height="84" />

# Win Dev Ops Suite | All-in-One Windows 10/11 Developer Workstation Plugin

> *"One install for all 5 Windows developer workstation pillars — Storage, Network/TUN, App Boxing, Performance/Power, and Environment/PATH — fronted by a 10-second zero-admin read-only triage dashboard and lean shared safety rules. Native support for Antigravity, OpenAI Codex, Claude Code, and skills.sh."*

[![Plugin Suite](https://img.shields.io/badge/Plugin%20Suite-win--dev--ops-0ea5e9)](plugin.json)
[![skills.sh](https://skills.sh/b/yuwen773/win-dev-ops)](https://skills.sh/yuwen773/win-dev-ops)
[![Plugin CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml)
[![Runtimes](https://img.shields.io/badge/Runtime-Antigravity%20%7C%20Codex%20%7C%20Claude%20Code%20%7C%20Cursor-10b981)](plugin.json)
[![Zero API](https://img.shields.io/badge/API%20Key-Zero%20Required-brightgreen)](plugin.json)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

</div>

---

<img src="assets/demo.gif" alt="win-dev-ops live verified demo" width="100%" />
<sub>Live verified replay (9.8s zero-admin 5-pillar read-only scorecard → tag-pinned SHA256 sync check across all 5 canonical repos → 4-runtime manifest bundle). Reproducible via <a href="demo/capture-triage-demo.ps1">demo/capture-triage-demo.ps1</a> and <a href="demo/render_demo_gif.py">demo/render_demo_gif.py</a>.</sub>

---

## What's Inside (1 Triage Dispatcher + 5 Specialists + Lean `rules/AGENTS.md`)

| Skill | Role | Canonical Source Repo (Tag-Pinned) | Key Capability |
|---|---|---|---|
| **`win-dev-triage`** | **Read-Only Triage** | Native (`v1.0.0`) | ~10s zero-admin 5-pillar RED/YELLOW/GREEN scorecard; zero mutations, hands off to specialists |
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

# OpenAI Codex targeted install (also ships native .codex-plugin/plugin.json)
npx skills add yuwen773/win-dev-ops -g -a codex -y

# Claude Code targeted install (also supports /plugin marketplace add yuwen773/win-dev-ops)
npx skills add yuwen773/win-dev-ops -g -a claude-code -y

# Antigravity native plugin (single toggle for all 6 skills + shared rules/AGENTS.md)
git clone https://github.com/yuwen773/win-dev-ops "$env:USERPROFILE\.gemini\config\plugins\win-dev-ops"
```

First prompt to try:
```text
Run a 15-second read-only 5-pillar health check on my Windows dev workstation (do not modify anything), show the RED/YELLOW/GREEN scorecard across Storage, Network, App Hygiene, Performance, and Environment, and let me pick which specialist to run next.
```

---

## Single Source of Truth & Verification

All 5 specialist skills remain canonically maintained in their standalone GitHub repositories and are synced into `win-dev-ops` by exact release tag via [sync-manifest.json](sync-manifest.json) and [scripts/sync-skills.ps1](scripts/sync-skills.ps1) with SHA256 verification.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-plugin.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\sync-skills.ps1 -SourceMode Remote -Check
```

---

## License

[MIT](LICENSE)
