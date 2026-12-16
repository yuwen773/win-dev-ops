---
name: win-dev-triage
description: >-
  Windows 开发机 五维只读总检与分诊入口 (Win Dev Triage) — Strictly read-only,
  zero-admin health check across all 5 Windows 10/11 developer workstation
  pillars (Storage, Network/Proxy, App Hygiene, Performance/Power, Environment/PATH),
  producing a RED/YELLOW/GREEN scorecard and handing off to the right specialist skill
  for deep audit and reversible remediation. Use ONLY when the user asks for a broad
  whole-workstation health check, quarterly checkup, new-PC acceptance check, or does
  not know which subsystem is causing trouble. Triggers: 全面体检, 五维体检, 开发机体检,
  工作站巡检, 电脑综合体检, 全面检查一下电脑, workstation health check, full Windows triage,
  5-pillar checkup. Do NOT trigger when the user already names a single specific domain
  (disk cleanup -> windows-storage-ops, Wi-Fi/TUN -> windows-network-ops, flat-app
  boxing -> windows-app-migrate, Ghost RAM/sleep -> windows-perf-ops, PATH/encoding ->
  windows-env-ops) — route directly to that specialist instead.
---

# Win Dev Triage — Windows 开发机 五维只读分诊台

> 回复语言：始终使用用户提问所用的语言（中文提问用中文回复，English question -> English answer）。

A **100% read-only, zero-admin triage dispatcher (25-second default probe budget)** for the `win-dev-ops` suite.
It NEVER modifies files, Registry, services, network settings, or environment variables.
Its sole job is to score all 5 workstation pillars quickly and route the user to the
highest-priority specialist skill for deep diagnostics and reversible fixes.

---

## Core Guardrails (Non-Negotiable)

1. **Strictly Read-Only (Zero Mutations, Zero UAC)**:
   `workstation-triage.ps1` performs zero writes and requires zero Admin privileges.
   Never perform ad-hoc fixes inside triage — always hand off mutations to the matching
   specialist skill (`windows-storage-ops`, `windows-network-ops`, `windows-app-migrate`,
   `windows-perf-ops`, or `windows-env-ops`) so full Dry-Run, backup, and LIFO rollback apply.
2. **Direct-to-Specialist Priority**:
   If the user already states a single specific problem (e.g., "C drive full", "python3 opens Store",
   "Wi-Fi jitter"), skip `win-dev-triage` and invoke that specialist directly.
3. **Zero Heavy Crawls in Triage**:
   Triage never walks full drive trees or runs external speed tests; it samples fast OS signals
   and starts `windows-env-ops/scripts/env-audit.ps1` concurrently so it shares the whole
   `-BudgetSeconds` window (default 25s) instead of running after the other four pillars.

Every pillar reports both a `status` and a `coverage` value (`measured` / `partial` /
`unavailable` / `skipped`). A `GREEN`/`YELLOW`/`RED` status is only trusted when the pillar
was actually measured; the scorecard prints a coverage line so an incomplete run is never
mistaken for an all-green workstation.

---

## 2-Step Triage & Handoff Workflow

Resolve `<SKILL_DIR>` to the directory containing this `SKILL.md`.

### Step 1: Run Read-Only 5-Pillar Scorecard (default 25s budget)
```powershell
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\workstation-triage.ps1" -OutJson "<TEMP>\workstation_triage.json"
```
Pass `-BudgetSeconds <5-120>` to tighten or relax the wall-clock budget. The sibling environment
audit starts concurrently, so on a warm machine the run typically completes in ~10s; on a cold
machine the extra headroom prevents a spurious `Environment=UNKNOWN`.
This collects fast read-only signals across all 5 pillars:
- **Storage**: Score every fixed drive by free GB and percentage. Flag drives below 15 GB or 10% as RED and below 30 GB or 18% as YELLOW. Also flag a system pagefile of at least 16 GB that exceeds physical RAM.
- **Network**: All 4 proxy planes (TUN adapters, WinINET, WinHTTP, User/Machine `*_proxy`), default gateway, and DNS servers.
- **App Hygiene**: Check non-system drive roots and their first-level directories for loose `.exe` and `.dll` files. Report partial coverage when enumeration exhausts its time budget or a directory is inaccessible.
- **Performance & Power**: `psapi.dll` `GetPerformanceInfo` (RAM %, Available GB, Commit GB, Kernel Non-Paged Pool GB), AC Power Overlay GUID, and AC Sleep timeout.
- **Environment & Toolchains**: Reuses sibling `windows-env-ops/scripts/env-audit.ps1` for exact P0/P1/P2 counts (broken toolchains, Store stubs, `LongPathsEnabled`, Developer Mode, `PYTHONUTF8`, dead env vars, with fail-closed secret redaction).

### Step 2: Present Scorecard & Hand Off via `AskUserQuestion`
1. Display all five pillars with their reported status and evidence. **RED / YELLOW / GREEN** describe
   measured results, **UNKNOWN** means essential data was unavailable, and **SKIPPED** means the check
   was intentionally omitted. Reserve an all-green result for five measured green pillars.
2. **STOP** and use `AskUserQuestion` / `ask_question` to offer a specialist. Present measured
   RED/YELLOW findings first, followed by UNKNOWN areas that need verification. If the question tool
   is unavailable, offer the choices in text and wait for a reply.
   - **Storage** → activate `windows-storage-ops`
   - **Network** → activate `windows-network-ops`
   - **App Hygiene** → activate `windows-app-migrate`
   - **Performance & Power** → activate `windows-perf-ops`
   - **Environment & Toolchains** → activate `windows-env-ops`
