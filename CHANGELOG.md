# Changelog

All notable changes to the `win-dev-ops` plugin suite will be documented in this file.

## [1.0.0] - 2026-12-03

### Added
- **Multi-Runtime Plugin Package** supporting **Antigravity** (`plugin.json`), **OpenAI Codex** (`.codex-plugin/plugin.json`), **Claude Code** (`.claude-plugin/plugin.json` + `.claude-plugin/marketplace.json`), and **`skills.sh` / universal `skills/`** (`npx skills add yuwen773/win-dev-ops`) from a single repository.
- **15-Second Read-Only 5-Pillar Triage (`skills/win-dev-triage`)**:
  - Zero-admin, zero-mutation fast health check across Storage, Network (4 proxy planes), App Hygiene, Performance/Power (`psapi.dll` + `powrprof.dll` + locale-independent `powercfg /q`), and Environment/Toolchains (directly reuses sibling `windows-env-ops/scripts/env-audit.ps1`).
  - Produces a RED/YELLOW/GREEN scorecard and hands off all edits to the matching specialist skill.
- **Lean Shared Routing & Safety Rules (`rules/AGENTS.md`)**:
  - 24-line context-budgeted rule file bundling the 5-pillar routing table and universal Windows safety red lines.
- **Tag-Pinned Automated Sync (`scripts/sync-skills.ps1`, `sync-manifest.json`)**:
  - Keeps the 5 canonical specialist repos (`windows-storage-ops@v1.1.2`, `windows-network-ops@v1.0.0`, `windows-app-migrate@v1.0.0`, `windows-perf-ops@v1.0.0`, `windows-env-ops@v1.0.0`) as the single source of truth with SHA256 drift verification.
- **Multi-Runtime Verification Gate & Reproducible Showcase**:
  - `scripts/verify-plugin.ps1`, `.github/workflows/ci.yml`, `assets/logo.svg`, and reproducible `assets/demo.gif`.
