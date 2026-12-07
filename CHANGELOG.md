# Changelog

All notable changes to the `win-dev-ops` plugin suite will be documented in this file.

## [Unreleased]

- Include examples and test fixtures in the tag-pinned payload, check skill links and release metadata, and validate specialist packaging and routing in CI (#2, #3, #5, #8).
- Score all fixed drives, scan first-level data-drive folders, and read WinHTTP and AC sleep settings without depending on localized command output (#6).
- Reject protected Storage deletion paths in preview and execution. Produce an interactive Network administrator launcher with an explicit pending state (#4, #7).
- Use synthetic data in the checked-in triage replay and keep live captures in a temporary directory by default (#9).

## [1.0.1] - 2026-12-06

- Triage schema v2: every pillar now reports `coverage` (`measured`/`partial`/`unavailable`/`skipped`) and a `reason`, the scorecard prints a coverage line, and the environment sub-audit starts concurrently inside a configurable `-BudgetSeconds` window (default 25s) instead of consuming the leftover budget. The verification gate now rejects an incomplete scorecard unless `-MinMeasuredPillars` is relaxed.
- Add `<5ms` cross-pillar `pagefile.sys` bloat detection to `win-dev-triage` (`>=16 GB` and exceeding physical RAM downgrades Storage to `YELLOW` with a `windows-perf-ops` handoff hint).
- Report unavailable and skipped triage checks explicitly. Bound the environment subprocess to the remaining triage budget and retain native performance readings when CIM is unavailable.
- Persist undo steps before executing storage, environment, and performance changes. Quarantine storage cleanup targets by default, sweep live-locked caches via `Remove-FilesBestEffort` under authorized permanent disposition (`clean_cache_best_effort`), and report failed batches with a nonzero exit.
- Harden `windows-storage-ops` from live workstation field ops: fix `git worktree list --porcelain` parsing (`CLEAN`/`DIRTY`/`MISSING_PRUNABLE`/`LOCKED`/`UNREADABLE`), add C-drive cache backflow detection, native config backstop checks (`uv.toml`/`pip.ini`/`.npmrc`/`pnpm\config\rc`/`settings.xml`), Windows Storage Sense policy audit, AI agent footprint & VHDX/7-day backup TTL discovery, upgrade `quarterly-audit.ps1` into a zero-hardcoded Drift Sentinel with an opt-in silent weekly scheduler (`install-drift-sentinel.ps1`), and add reusable single-UAC Admin optimizer (`invoke-admin-storage-ops.ps1` for PageFile capping with exact-state rollback, `Optimize-VHD`/`diskpart` VHDX compaction, and bundled SMART/DO/VSS diagnostics).
- Keep IPv4 address changes in profile preview while DNS changes use a saved adapter snapshot and a durable rollback.
- Decode `netsh`/`arp`/`ping`/`tracert` output from raw bytes (strict UTF-8 first, OEM code page fallback) so localized network audits no longer produce mojibake in redirected or CI shells. Write machine-readable perf snapshots as UTF-8 without BOM.
- Emit `structured_findings[]` from `perf-audit.ps1` with evidence, remediation class, suggested reversible actions, and review-only candidates. Add `plan-from-audit.ps1` to draft an `invoke-perf-plan.ps1` plan from automatic findings only, plus parameter-level safety guards and an audit-to-plan Dry-Run regression test.
- Verify pinned commits, staged skill contents, package privacy, and separate install routes. Run PowerShell invocations with `pwsh.exe`.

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
