/* ==========================================================================
   Win Dev Ops — Interactive Desktop Preview & Bilingual Site Controller
   ========================================================================== */

(() => {
  "use strict";

  const I18N = {
    "zh-CN": {
      "brand.sub": "确定性运维工作台",
      "meta.title": "Win Dev Ops — Windows 开发者工作站确定性运维工作台",
      "meta.description": "Win Dev Ops 将 Tauri v2 液态玻璃桌面工作台与多端 Agent Plugin 融为一体，覆盖磁盘空间、Wi-Fi/TUN 网络、散装软件装箱、内存与功耗、PATH 与编码五大维度，支持只读总检、Dry-Run、单次 UAC 与 LIFO 回滚。",
      "aria.mainNav": "主导航",
      "aria.switchLang": "切换语言",
      "aria.toggleTheme": "切换主题",
      "nav.cockpit": "桌面预览",
      "nav.safety": "安全闭环",
      "nav.specialists": "五大专科",
      "nav.install": "下载与安装",
      "nav.readiness": "发布边界",
      "nav.download": "下载预览版",
      "theme.light": "浅色玻璃",
      "theme.dark": "深色极光",
      "hero.title": "Windows 开发者工作站\n确定性运维工作台",
      "hero.lead":
        "一个仓库交付两套形态：Tauri v2 液态玻璃桌面应用与四端原生 Agent Plugin 套件。所有诊断规则、Dry-Run 预览、分权单次 UAC 与 LIFO 回滚由同一套 PowerShell 7 引擎驱动。",
      "hero.meta1": "桌面预发布 v1.0.0 Preview 1（NSIS 2.74 MB / Portable 3.86 MB）",
      "hero.meta2": "1 零管理员五维总检 + 5 标签锁定专科",
      "hero.meta3": "无签名预览构建 · 附 SHA256SUMS.txt",
      "hero.ctaPrimary": "下载 Desktop 预览版",
      "hero.ctaGithub": "查看 GitHub 仓库",
      "cockpit.engineReady": "引擎就绪",
      "cockpit.demoTag": "可交互仿真界面 · 点击左侧切换模块",
      "drawer.title": "执行抽屉",
      "drawer.close": "关闭",
      "safety.heading": "每一步系统改动，都走同一套四阶段安全闭环",
      "safety.lead":
        "拒绝黑盒“一键优化”。从只读采集到可验证撤销，每个阶段产出结构化 JSON 契约，AI 与桌面 UI 共享完全一致的护栏。",
      "safety.s1Title": "只读实测审计",
      "safety.s1Body":
        "零管理员权限完成五维探针采集，明确区分已测量、缺测与跳过状态，不凭空猜测，也不改任何注册表或文件。",
      "safety.s1Proof": "triage-v2 / storage-audit-v1",
      "safety.s2Title": "Dry-Run 预览与摘要锁定",
      "safety.s2Body":
        "逐条列出变更前后对比、风险等级、可逆性与前置校验。永久删除必须经过显式二次确认，受保护路径在预览阶段即被拦截。",
      "safety.s2Proof": "SHA-256 Plan Digest Gate",
      "safety.s3Title": "分权执行与单次 UAC",
      "safety.s3Body":
        "普通用户阶段与管理员阶段严格拆分，仅按需触发一次 UAC 启动器，并实时回报步骤进度与原子移动状态。",
      "safety.s3Proof": "Split User + Single UAC Launcher",
      "safety.s4Title": "时光机回滚与 7 天隔离舱",
      "safety.s4Body":
        "所有可恢复运行均写入时光机账本并支持 LIFO 逆序一键撤销；缓存与冗余文件默认先进入同卷 7 天隔离舱，随时无损还原。",
      "safety.s4Proof": "LIFO undo.ps1 + 7-Day Quarantine",
      "spec.heading": "五个标签锁定的 Windows 底层专科",
      "spec.lead":
        "每个专科独立维护真源仓库并通过 sync-manifest.json 精确锁定 Tag 与 Commit SHA，针对 Windows 10/11 真实工程痛点设计。",
      "install.heading": "桌面工作台或 Agent 插件，按习惯二选一或协同使用",
      "install.lead":
        "AI 助手生成的修复计划可以直接投递至桌面端 AI 收件箱，由你在执行抽屉中审阅差异后再批准执行。",
      "install.desktopTitle": "Win Dev Ops Desktop（v1.0.0 Preview 1）",
      "install.desktopDesc":
        "Windows x64 原生 Tauri v2 构建，直接从 GitHub Releases 下载并核对 SHA-256。",
      "install.nsisName": "NSIS 单用户安装包",
      "install.portableName": "Portable 便携版 ZIP",
      "install.req1": "依赖 PowerShell 7（缺失时应用会展示 winget 安装命令并在原窗口重新探测）。",
      "install.req2": "Portable 需要系统已安装 WebView2；NSIS 缺少 WebView2 时使用在线引导。",
      "install.shaLink": "查看完整 SHA256SUMS.txt 清单",
      "install.pluginTitle": "四大 Agent Runtime 原生插件套件",
      "install.pluginDesc":
        "零外部 API Key，一条命令装齐 1 个分诊台 + 5 个专科 Skill + 精简共享安全红线。",
      "install.starterLabel": "装完后的第一句话（只读总检）",
      "ready.heading": "透明的预发布验收边界",
      "ready.lead":
        "工程工具不夸大成熟度。以下如实列出 v1.0.0 Preview 1 已通过的验证项，以及正式签名 V1.0 前仍待补齐的验收项。",
      "ready.colScope": "验收项",
      "ready.colStatus": "当前状态",
      "ready.colNotes": "实测证据与说明",
      "footer.acceptance": "多机验收跟踪 #9",
      "common.copy": "复制",
      "common.copied": "已复制",
    },
    "en-US": {
      "brand.sub": "Deterministic Ops Cockpit",
      "meta.title": "Win Dev Ops — Deterministic operations workbench for Windows developers",
      "meta.description": "Win Dev Ops combines a Tauri v2 liquid-glass desktop workbench with multi-runtime Agent Plugins across storage, Wi-Fi/TUN networking, app boxing, memory/power, and PATH/encoding: read-only triage, dry-run, single UAC, and LIFO rollback.",
      "aria.mainNav": "Main navigation",
      "aria.switchLang": "Switch language",
      "aria.toggleTheme": "Toggle theme",
      "nav.cockpit": "Preview",
      "nav.safety": "Safety",
      "nav.specialists": "Specialists",
      "nav.install": "Install",
      "nav.readiness": "Status",
      "nav.download": "Download",
      "theme.light": "Light Glass",
      "theme.dark": "Dark Aurora",
      "hero.title": "Deterministic Operations Cockpit for Windows Dev Workstations",
      "hero.lead":
        "One repository, two native surfaces: a Tauri v2 Liquid Glass desktop cockpit and a four-runtime Agent Plugin Suite. Diagnostics, Dry-Run previews, single-UAC execution, and LIFO rollback all run on the same PowerShell 7 engine.",
      "hero.meta1": "Desktop v1.0.0 Preview 1 (NSIS 2.74 MB / Portable 3.86 MB)",
      "hero.meta2": "1 Zero-Admin 5-Pillar Triage + 5 Tag-Pinned Specialists",
      "hero.meta3": "Unsigned Preview Build · Verified SHA256SUMS.txt",
      "hero.ctaPrimary": "Download Desktop Preview",
      "hero.ctaGithub": "View on GitHub",
      "cockpit.engineReady": "Engine Ready",
      "cockpit.demoTag": "Interactive preview · Click sidebar modules",
      "drawer.title": "Execution Drawer",
      "drawer.close": "Close",
      "safety.heading": "Every System Mutation Follows One Four-Stage Safety Loop",
      "safety.lead":
        "No black-box one-click optimizers. Every stage emits structured JSON contracts so desktop UI and AI agents enforce identical guardrails.",
      "safety.s1Title": "Read-Only Measured Audit",
      "safety.s1Body":
        "Zero-admin five-pillar telemetry explicitly reports measured, unknown, and skipped probes without touching files or registry keys.",
      "safety.s1Proof": "triage-v2 / storage-audit-v1",
      "safety.s2Title": "Dry-Run & Plan Digest Lock",
      "safety.s2Body":
        "Inspect exact before/after diffs, risk levels, reversibility, and preconditions. Permanent deletes require explicit double opt-in; protected targets fail closed.",
      "safety.s2Proof": "SHA-256 Plan Digest Gate",
      "safety.s3Title": "Split Privilege & Single UAC",
      "safety.s3Body":
        "User-scope mutations run separately from a single elevated UAC launcher invoked only when needed, streaming verified step status.",
      "safety.s3Proof": "Split User + Single UAC Launcher",
      "safety.s4Title": "Time Machine & 7-Day Quarantine",
      "safety.s4Body":
        "Reversible runs write LIFO undo receipts to Time Machine; caches move to a same-volume 7-day Quarantine Vault before any permanent purge.",
      "safety.s4Proof": "LIFO undo.ps1 + 7-Day Quarantine",
      "spec.heading": "Five Tag-Pinned Windows Systems Specialists",
      "spec.lead":
        "Each specialist keeps its own canonical source repo pinned by exact Release Tag and Commit SHA in sync-manifest.json.",
      "install.heading": "Desktop App or Agent Plugin — Standalone or Paired",
      "install.lead":
        "Plans drafted by your AI coding agent can land directly in the Desktop AI Inbox for visual diff review before execution.",
      "install.desktopTitle": "Win Dev Ops Desktop (v1.0.0 Preview 1)",
      "install.desktopDesc":
        "Native Windows x64 Tauri v2 builds directly from GitHub Releases with verifiable SHA-256 digests.",
      "install.nsisName": "NSIS Per-User Installer",
      "install.portableName": "Portable x64 ZIP",
      "install.req1": "Requires PowerShell 7 (missing runtime triggers an in-window winget install prompt and redetect action).",
      "install.req2": "Portable requires system WebView2; NSIS uses the online WebView2 bootstrapper when missing.",
      "install.shaLink": "Inspect full SHA256SUMS.txt manifest",
      "install.pluginTitle": "Multi-Runtime Agent Plugin Suite",
      "install.pluginDesc":
        "Zero external API keys. Install 1 triage dispatcher, 5 specialist skills, and lean shared safety rules in one command.",
      "install.starterLabel": "First Prompt (Read-Only Triage)",
      "ready.heading": "Transparent Preview Verification Boundary",
      "ready.lead":
        "Honest engineering boundaries: what is verified in v1.0.0 Preview 1 versus what remains before signed V1.0 GA.",
      "ready.colScope": "Verification Area",
      "ready.colStatus": "Current State",
      "ready.colNotes": "Evidence & Remaining Work",
      "footer.acceptance": "Multi-Machine Acceptance #9",
      "common.copy": "Copy",
      "common.copied": "Copied",
    },
  };

  const ICONS = {
    triage: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="7" height="9" rx="1.5"/><rect x="14" y="3" width="7" height="5" rx="1.5"/><rect x="14" y="12" width="7" height="9" rx="1.5"/><rect x="3" y="16" width="7" height="5" rx="1.5"/></svg>`,
    storage: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><line x1="22" y1="12" x2="2" y2="12"/><path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"/><line x1="6" y1="16" x2="6.01" y2="16"/><line x1="10" y1="16" x2="10.01" y2="16"/></svg>`,
    network: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="16" y="16" width="6" height="6" rx="1"/><rect x="2" y="16" width="6" height="6" rx="1"/><rect x="9" y="2" width="6" height="6" rx="1"/><path d="M5 16v-3a1 1 0 0 1 1-1h12a1 1 0 0 1 1 1v3"/><path d="M12 12V8"/></svg>`,
    apps: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="m7.5 4.27 9 5.15"/><path d="M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16Z"/><path d="m3.3 7 8.7 5 8.7-5"/><path d="M12 22V12"/></svg>`,
    performance: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="4" width="16" height="16" rx="2"/><rect x="9" y="9" width="6" height="6"/><path d="M15 2v2M15 20v2M2 15h2M2 9h2M20 15h2M20 9h2M9 2v2M9 20v2"/></svg>`,
    environment: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="4 17 10 11 4 5"/><line x1="12" y1="19" x2="20" y2="19"/></svg>`,
    timeMachine: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/><path d="M12 7v5l4 2"/></svg>`,
    quarantine: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect width="20" height="5" x="2" y="3" rx="1"/><path d="M4 8v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8"/><path d="M10 12h4"/></svg>`,
    inbox: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="22 12 16 12 14 15 10 15 8 12 2 12"/><path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"/></svg>`,
    sun: `<svg class="icon-svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"/></svg>`,
    moon: `<svg class="icon-svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/></svg>`,
    spinner: `<svg class="icon-svg icon-spin" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M21 12a9 9 0 1 1-6.219-8.56"/></svg>`,
  };

  const state = {
    lang: "zh-CN",
    theme: "light",
    view: "triage",
    specialistKey: "storage",
    runtimeKey: "skills-sh",
    fixedPillars: {
      environment: false,
      storage: false,
    },
    triageRunning: false,
    triageElapsed: 9.4,
    drawer: {
      open: false,
      scenario: "environment", // "environment" | "storage" | "inbox"
      phase: "preview", // "preview" | "executing" | "done" | "undone"
    },
  };

  function getPillarStatuses() {
    return {
      storage: state.fixedPillars.storage ? "GREEN" : "YELLOW",
      network: "GREEN",
      apps: "YELLOW",
      performance: "GREEN",
      environment: state.fixedPillars.environment ? "GREEN" : "RED",
    };
  }

  const SPECIALISTS = [
    {
      key: "storage",
      tag: "@v1.1.2",
      repo: "yuwen773/windows-storage-ops",
      name: { "zh-CN": "Storage · 磁盘与隔离舱", "en-US": "Storage · Disk & Quarantine" },
      brief: { "zh-CN": "深度盘符审计、文件锁排查与同卷安全隔离", "en-US": "Disk audits, file-lock attribution, same-volume quarantine" },
      problem: {
        "zh-CN": "开发机 C 盘被 npm/pnpm/uv/Playwright 缓存、Docker VHDX 与残留 Git worktree 悄悄吞噬；直接清理常撞上 260 字符 MAX_PATH 或静默进程占用锁。",
        "en-US": "Dev C: drives silently fill with npm/pnpm/uv/Playwright caches, Docker VHDX, and forgotten Git worktrees, while naive cleanup hits 260-char MAX_PATH or opaque file locks.",
      },
      mechanism: {
        "zh-CN": "结合 rstrtmgr.dll（Restart Manager）定位精确锁文件进程，采用 [IO.Directory]::Move 原子移动或 robocopy /E /MOVE 迁移，并内置 7 天同卷隔离舱与原生配置兜底校验。",
        "en-US": "Uses rstrtmgr.dll (Restart Manager) to pinpoint exact locking PIDs, atomic [IO.Directory]::Move or robocopy /E /MOVE transfers, a 7-day same-volume Quarantine Vault, and native cache config audits.",
      },
      redline: {
        "zh-CN": "严禁对同卷大目录使用 PowerShell Move-Item（中途遇锁或 ACL 错误会导致半分裂）；永久删除必须经独立二次确认。",
        "en-US": "Never runs PowerShell Move-Item on large same-volume directories (partial split risk on ACL/lock failures); permanent purges require separate confirmation.",
      },
      apis: ["rstrtmgr.dll", "[IO.Directory]::Move", "robocopy /E /MOVE", "storage-audit-v1", "7-Day Quarantine"],
    },
    {
      key: "network",
      tag: "@v1.0.0",
      repo: "yuwen773/windows-network-ops",
      name: { "zh-CN": "Network · 四平面代理与 Wi-Fi", "en-US": "Network · 4-Plane Proxy & Wi-Fi" },
      brief: { "zh-CN": "TUN/WinINET/WinHTTP/Env 全栈排查与场景切换", "en-US": "TUN/WinINET/WinHTTP/Env audit & profile switching" },
      problem: {
        "zh-CN": "Windows 上代理、TUN 虚拟网卡、WinHTTP 与环境变量互相打架，导致浏览器通而 CLI 超时、DNS 泄露或 Mesh 漫游频宽跌落。",
        "en-US": "TUN virtual adapters, WinINET, WinHTTP, and shell *_proxy variables silently conflict—breaking CLI tools, leaking DNS, or dropping Wi-Fi/Mesh channel width.",
      },
      mechanism: {
        "zh-CN": "串行只读审计全部 4 个代理平面、WlanScan BSS IE（频宽与 802.11k/v/r）、L2 ARP 与 --noproxy 直连测速，支持离线 TUN-OFF 基线与校园网/实验室多配置一键切换。",
        "en-US": "Audits all 4 proxy planes serially alongside WlanScan BSS IE (channel width & 802.11k/v/r), L2 ARP, and --noproxy direct probes, with offline TUN-OFF baselines and switchable profiles.",
      },
      redline: {
        "zh-CN": "物理直连探测必须强制携带 --noproxy \"*\"；原始网络日志读取前校验二进制/NUL 并执行凭据脱敏。",
        "en-US": "Direct physical probes always enforce --noproxy \"*\"; network logs are inspected for binary data and redacted before export.",
      },
      apis: ["WlanScan BSS IE", "Get-DnsClientServerAddress", "Get-NetRoute", "4-Plane Proxy Matrix", "Offline TUN-OFF"],
    },
    {
      key: "apps",
      tag: "@v1.0.0",
      repo: "yuwen773/windows-app-migrate",
      name: { "zh-CN": "Apps · 散装软件无损装箱", "en-US": "Apps · Flat-App Boxing & Remap" },
      brief: { "zh-CN": "四信号归属分离、安全装箱与全指针重映射", "en-US": "4-signal ownership split, safe boxing & pointer remap" },
      problem: {
        "zh-CN": "软件直接散装到共享根目录（如 D:\\Apps）把 .exe/.dll 与相邻软件混在一起；运行自带 Uninstall.exe 可能触发 NSIS RMDir /r 清空整目录。",
        "en-US": "Apps installed flat into a shared folder scatter .exe/.dll beside sibling apps—where running Uninstall.exe can trigger NSIS RMDir /r and wipe neighbors.",
      },
      mechanism: {
        "zh-CN": "通过 rstrtmgr.dll 锁、HKLM/HKCU 注册表、URL 协议、.lnk 快捷方式、Win11 Sparse Appx ExternalLocation 与防火墙规则四信号归属分离，再按单次 UAC 搬迁并重映射指针。",
        "en-US": "Separates owned files from protected siblings via 4-signal attribution (locks, HKLM/HKCU, URL protocols, .lnk, Win11 Sparse Appx ExternalLocation, Firewall), then relocates and remaps pointers with LIFO undo.",
      },
      redline: {
        "zh-CN": "绝不盲目调用散装根目录的 Uninstall.exe；迁移 Sparse Appx 前强制执行 Remove-AppxPackage 以规避 0x80073D0B。",
        "en-US": "Never executes a flat-root Uninstall.exe; Win11 Sparse Appx relocations remove prior registration before Add-AppxPackage -ExternalLocation (0x80073D0B).",
      },
      apis: ["4-Signal Attribution", "Sparse Appx ExternalLocation", "HKLM/HKCU Pointer Remap", "Firewall Rules", "LIFO undo.ps1"],
    },
    {
      key: "performance",
      tag: "@v1.0.0",
      repo: "yuwen773/windows-perf-ops",
      name: { "zh-CN": "Performance · 内核内存与功耗", "en-US": "Performance · Memory & Power Lab" },
      brief: { "zh-CN": "零 WDK 非分页池归因、电源覆层与 S0ix 排障", "en-US": "Zero-WDK pool tags, Power Overlay & S0ix standby" },
      problem: {
        "zh-CN": "幽灵内存（内核 Non-Paged Pool 泄漏）、插电仍被 AC 电源覆层限频、Modern Standby (S0ix) 夜间掉电或误唤醒难以定位。",
        "en-US": "Ghost RAM (kernel Non-Paged Pool bloat), AC power-overlay CPU throttling, and Modern Standby (S0ix) overnight drain are invisible to Task Manager.",
      },
      mechanism: {
        "zh-CN": "零管理员零 WDK 调用 NtQuerySystemInformation(22) 抓取非分页池 Tag 归因，使用 powrprof.dll PowerSetActiveOverlayScheme 切换真实电源覆层并解析电池/S0ix 报告。",
        "en-US": "Calls zero-admin, zero-WDK NtQuerySystemInformation(22) for pool-tag attribution, switches power overlays via powrprof.dll PowerSetActiveOverlayScheme, and audits S0ix standby XML.",
      },
      redline: {
        "zh-CN": "硬拒绝一切伪科学调优（DisablePagingExecutive、EmptyWorkingSet、盲关安全软件或虚拟内存）；修改前校验父进程与活跃 TCP 套接字。",
        "en-US": "Hard-refuses snake-oil tweaks (DisablePagingExecutive, EmptyWorkingSet, disabling AV/PageFile) and inspects parent PID + active TCP sockets first.",
      },
      apis: ["NtQuerySystemInformation(22)", "powrprof.dll Overlay", "psapi.dll Memory", "S0ix SleepStudy", "Anti-Snake-Oil Guard"],
    },
    {
      key: "environment",
      tag: "@v1.0.0",
      repo: "yuwen773/windows-env-ops",
      name: { "zh-CN": "Environment · PATH 与编码漂移", "en-US": "Environment · PATH & Encoding" },
      brief: { "zh-CN": "APPEXECLINK 空壳解码、阴影冲突与脱敏基线", "en-US": "APPEXECLINK stub decode, PATH shadows & redacted baseline" },
      problem: {
        "zh-CN": "Microsoft Store python 空壳劫持真实解释器、Machine PATH 覆盖 User PATH、GBK/CP936 乱码与 260 字符长路径反复破坏本地构建。",
        "en-US": "Microsoft Store python stubs hijack real interpreters, Machine PATH silently shadows User PATH, and GBK/CP936 or MAX_PATH break daily builds.",
      },
      mechanism: {
        "zh-CN": "通过 FSCTL_GET_REPARSE_POINT 解码 IO_REPARSE_TAG_APPEXECLINK (0x8000001B)，精准区分商店空壳与真实 MSIX（pwsh/wt/winget），以 ExpandString 写回注册表并广播 WM_SETTINGCHANGE。",
        "en-US": "Decodes IO_REPARSE_TAG_APPEXECLINK (0x8000001B) via FSCTL_GET_REPARSE_POINT to separate Store stubs from real MSIX apps (pwsh/wt/winget), writes REG_EXPAND_SZ, and broadcasts WM_SETTINGCHANGE.",
      },
      redline: {
        "zh-CN": "绝不将 WindowsApps 整体移出 PATH，绝不强制开启系统 Beta UTF-8（ACP=65001），基线导出采用词边界 Fail-Closed 密钥脱敏。",
        "en-US": "Never strips WindowsApps wholesale from PATH, never forces OS Beta UTF-8 (ACP=65001), and redacts secrets fail-closed using word-boundary rules.",
      },
      apis: ["FSCTL_GET_REPARSE_POINT", "APPEXECLINK 0x8000001B", "REG_EXPAND_SZ", "WM_SETTINGCHANGE", "PYTHONUTF8=1"],
    },
  ];

  const RUNTIMES = {
    "skills-sh": {
      label: "skills.sh CLI",
      cmd: {
        "zh-CN": `# 一行全装 6 个 Skill（通用）
npx skills add yuwen773/win-dev-ops

# 定向装入 Codex 或 Claude Code
npx skills add yuwen773/win-dev-ops -g -a codex -y
npx skills add yuwen773/win-dev-ops -g -a claude-code -y`,
        "en-US": `# Install all 6 skills universally
npx skills add yuwen773/win-dev-ops

# Targeted install for Codex or Claude Code
npx skills add yuwen773/win-dev-ops -g -a codex -y
npx skills add yuwen773/win-dev-ops -g -a claude-code -y`,
      },
    },
    antigravity: {
      label: "Antigravity",
      cmd: {
        "zh-CN": `# 原生 Plugin：一键启停 6 Skill + 共享 rules/AGENTS.md
git clone https://github.com/yuwen773/win-dev-ops "$env:USERPROFILE\\.gemini\\config\\plugins\\win-dev-ops"`,
        "en-US": `# Native Plugin: single toggle for all 6 skills + rules/AGENTS.md
git clone https://github.com/yuwen773/win-dev-ops "$env:USERPROFILE\\.gemini\\config\\plugins\\win-dev-ops"`,
      },
    },
    codex: {
      label: "OpenAI Codex",
      cmd: {
        "zh-CN": `# 在仓库或安装包根目录注册本地 Marketplace 并安装
codex plugin marketplace add .
codex plugin add win-dev-ops@win-dev-ops`,
        "en-US": `# Register local marketplace from repo/bundle root & install
codex plugin marketplace add .
codex plugin add win-dev-ops@win-dev-ops`,
      },
    },
    claude: {
      label: "Claude Code",
      cmd: {
        "zh-CN": `/plugin marketplace add yuwen773/win-dev-ops
/plugin install win-dev-ops@win-dev-ops`,
        "en-US": `/plugin marketplace add yuwen773/win-dev-ops
/plugin install win-dev-ops@win-dev-ops`,
      },
    },
  };

  const STARTER_PROMPTS = {
    "zh-CN":
      "先帮我做一次 Windows 开发机五维只读体检。请保留实测、缺测和跳过的状态，再让我选一个专科。可以生成临时报告，请勿修改系统配置或目标文件。",
    "en-US":
      "Run a read-only five-pillar health check. Show measured, unknown, and skipped results, then let me select a specialist. Temporary reports are fine. Leave system settings and target files untouched.",
  };

  const READINESS = [
    {
      scope: { "zh-CN": "主干 CI、前端门禁与 Rust 引擎测试", "en-US": "Main CI, Frontend Gates & Rust Engine Tests" },
      badge: "green",
      status: { "zh-CN": "已通过", "en-US": "Verified" },
      notes: {
        "zh-CN": "Desktop CI（typecheck / Glisse 隔离 / Vitest / 生产构建 / Cargo check & tests）与 Plugin CI（四端清单 / 5 专科 / 隐私扫描）全绿。",
        "en-US": "Desktop CI (typecheck, Glisse isolation, Vitest, bundle build, Cargo check/tests) and Plugin CI (4 runtimes, 5 specialists, privacy OCR) pass on main.",
      },
    },
    {
      scope: { "zh-CN": "NSIS & Portable ZIP 产物与 SHA-256 复验", "en-US": "NSIS & Portable ZIP + SHA-256 Re-Verification" },
      badge: "green",
      status: { "zh-CN": "已通过", "en-US": "Verified" },
      notes: {
        "zh-CN": "desktop-v1.0.0-preview.1 两个 Windows x64 产物从 Release 页重新下载并逐一核对 SHA256SUMS.txt 一致，Portable 解压完整（89 文件）。",
        "en-US": "Both Windows x64 artifacts re-downloaded from desktop-v1.0.0-preview.1 and verified byte-for-byte against SHA256SUMS.txt (Portable extracts 89 files).",
      },
    },
    {
      scope: { "zh-CN": "干净 Windows 普通用户与多机矩阵验收 (#9)", "en-US": "Clean Windows VM & Multi-Machine Matrix (#9)" },
      badge: "yellow",
      status: { "zh-CN": "待实机验收", "en-US": "Pending" },
      notes: {
        "zh-CN": "干净 Windows 普通用户下的 NSIS 安装/启动/卸载、Portable 启动、真实缺少 PowerShell 7 引导与重探测、Win10 / 英文 Win11 / 低内存 / 真实单次 UAC 与 Undo 仍在 #9 跟踪。",
        "en-US": "Clean non-admin NSIS install/launch/uninstall, Portable launch, real missing PowerShell 7 recovery, Win10, English Win11, low-RAM, and real single-UAC/Undo tracked in issue #9.",
      },
    },
    {
      scope: { "zh-CN": "正式签名 V1.0（Authenticode + Tauri Updater）", "en-US": "Signed V1.0 GA (Authenticode + Tauri Updater)" },
      badge: "yellow",
      status: { "zh-CN": "待接通凭据", "en-US": "Planned" },
      notes: {
        "zh-CN": "Preview 1 为 NotSigned 无签名预览。正式 V1.0 需接入 Authenticode 证书与时间戳、Tauri updater 密钥/公钥/更新频道并完成篡改拒绝测试。",
        "en-US": "Preview 1 is explicitly NotSigned. Official V1.0 requires Authenticode + timestamping, Tauri updater signing keys/channel, and tamper-rejection verification.",
      },
    },
  ];

  function t(key) {
    return (I18N[state.lang] && I18N[state.lang][key]) || key;
  }

  function statusLabel(status) {
    if (state.lang === "en-US") {
      return status === "GREEN" ? "Healthy" : status === "YELLOW" ? "Attention" : "Critical";
    }
    return status === "GREEN" ? "健康" : status === "YELLOW" ? "关注" : "需处理";
  }

  function statusBadgeClass(status) {
    return status === "GREEN" ? "badge-green" : status === "YELLOW" ? "badge-yellow" : "badge-red";
  }

  function statusColorVar(status) {
    return status === "GREEN"
      ? "var(--wdo-status-green)"
      : status === "YELLOW"
        ? "var(--wdo-status-yellow)"
        : "var(--wdo-status-red)";
  }

  function applyStaticI18n() {
    document.documentElement.lang = state.lang;
    document.title = I18N[state.lang]["meta.title"];
    document.querySelector('meta[name="description"]')?.setAttribute("content", I18N[state.lang]["meta.description"]);
    document.querySelector('meta[property="og:title"]')?.setAttribute("content", I18N[state.lang]["meta.title"]);
    document.querySelector('meta[property="og:description"]')?.setAttribute("content", I18N[state.lang]["meta.description"]);
    document.querySelector(".nav-bar")?.setAttribute("aria-label", I18N[state.lang]["aria.mainNav"]);
    document.getElementById("lang-toggle")?.setAttribute("aria-label", I18N[state.lang]["aria.switchLang"]);
    document.getElementById("theme-toggle")?.setAttribute("aria-label", I18N[state.lang]["aria.toggleTheme"]);
    document.querySelectorAll("[data-i18n]").forEach((el) => {
      const key = el.getAttribute("data-i18n");
      if (key && I18N[state.lang][key]) {
        el.textContent = I18N[state.lang][key];
      }
    });

    const langBtn = document.getElementById("lang-toggle");
    if (langBtn) langBtn.textContent = state.lang === "zh-CN" ? "EN" : "中文";

    const themeIcon = document.getElementById("theme-icon");
    const themeLabel = document.getElementById("theme-label");
    if (themeIcon && themeLabel) {
      if (state.theme === "dark") {
        themeIcon.innerHTML = ICONS.sun;
        themeLabel.textContent = t("theme.light");
      } else {
        themeIcon.innerHTML = ICONS.moon;
        themeLabel.textContent = t("theme.dark");
      }
    }
  }

  function renderDesktopSidebar() {
    const navEl = document.getElementById("desktop-nav");
    if (!navEl) return;
    const statuses = getPillarStatuses();
    const isZh = state.lang === "zh-CN";

    const items = [
      { id: "triage", label: isZh ? "五维总检" : "Triage Deck", icon: ICONS.triage },
      { id: "storage", label: "Storage", icon: ICONS.storage, dot: statuses.storage },
      { id: "network", label: "Network", icon: ICONS.network, dot: statuses.network },
      { id: "apps", label: "Apps", icon: ICONS.apps, dot: statuses.apps },
      { id: "performance", label: "Performance", icon: ICONS.performance, dot: statuses.performance },
      { id: "environment", label: "Environment", icon: ICONS.environment, dot: statuses.environment },
      { divider: true },
      { id: "timeMachine", label: isZh ? "时光机" : "Time Machine", icon: ICONS.timeMachine },
      { id: "quarantine", label: isZh ? "隔离舱" : "Quarantine", icon: ICONS.quarantine },
      { id: "inbox", label: isZh ? "AI 收件箱" : "AI Inbox", icon: ICONS.inbox, badge: state.fixedPillars.storage ? null : "1" },
    ];

    navEl.innerHTML = items
      .map((item) => {
        if (item.divider) return `<div class="sidebar-divider" aria-hidden="true"></div>`;
        const current = state.view === item.id ? 'aria-current="page"' : "";
        const trailing = item.badge
          ? `<span class="sidebar-badge tabular">${item.badge}</span>`
          : item.dot
            ? `<span class="sidebar-status-dot" style="background:${statusColorVar(item.dot)}" title="${statusLabel(item.dot)}" aria-label="${statusLabel(item.dot)}"></span>`
            : "";
        return `<button type="button" class="sidebar-item" data-view="${item.id}" ${current}>${item.icon}<span>${item.label}</span>${trailing}</button>`;
      })
      .join("");

    const active = items.find((i) => i.id === state.view);
    const titlebarLabel = document.getElementById("titlebar-view-label");
    if (titlebarLabel && active) titlebarLabel.textContent = active.label;

    navEl.querySelectorAll("[data-view]").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.view = btn.getAttribute("data-view");
        renderDesktopCockpit();
      });
    });
  }

  function renderMetricCapsules() {
    const el = document.getElementById("metric-capsules");
    if (!el) return;
    const isZh = state.lang === "zh-CN";
    const statuses = getPillarStatuses();
    const freeDisk = state.fixedPillars.storage ? "78.4 GB" : "64.2 GB";

    const capsules = [
      { label: isZh ? "内存" : "RAM", val: "54%", color: statusColorVar(statuses.performance) },
      { label: isZh ? "提交量" : "Commit", val: "19.8 GB", color: statusColorVar(statuses.performance) },
      { label: isZh ? "非分页池" : "Non-Paged", val: "0.48 GB", color: statusColorVar(statuses.performance) },
      { label: isZh ? "C:\\ 可用" : "C:\\ Free", val: freeDisk, color: statusColorVar(statuses.storage) },
      { label: isZh ? "隧道网卡" : "TUN", val: "1", color: statusColorVar(statuses.network) },
      { label: isZh ? "电源" : "Power", val: isZh ? "最佳性能" : "Best Perf", color: statusColorVar(statuses.performance) },
    ];

    el.innerHTML = capsules
      .map(
        (c) =>
          `<li class="capsule-chip"><span class="capsule-label">${c.label}</span><span class="capsule-val" style="color:${c.color}">${c.val}</span></li>`
      )
      .join("");
  }

  function buildRadarSvg(statuses) {
    const isZh = state.lang === "zh-CN";
    const dims = [
      { key: "storage", label: isZh ? "存储" : "Storage" },
      { key: "network", label: isZh ? "网络" : "Network" },
      { key: "apps", label: isZh ? "应用" : "Apps" },
      { key: "performance", label: isZh ? "性能" : "Perf" },
      { key: "environment", label: isZh ? "环境" : "Env" },
    ];
    const radii = { RED: 0.34, YELLOW: 0.67, GREEN: 1.0 };
    const cx = 160;
    const cy = 112;
    const rMax = 72;

    const pt = (i, frac) => {
      const angle = (i * Math.PI * 2) / dims.length - Math.PI / 2;
      return [cx + Math.cos(angle) * rMax * frac, cy + Math.sin(angle) * rMax * frac];
    };

    const ringPoly = (frac) =>
      dims.map((_, i) => pt(i, frac).map((n) => n.toFixed(1)).join(",")).join(" ");

    const dataPts = dims.map((d, i) => pt(i, radii[statuses[d.key]] || 0.5));
    const dataPoly = dataPts.map((p) => p.map((n) => n.toFixed(1)).join(",")).join(" ");

    const axes = dims
      .map((d, i) => {
        const [ex, ey] = pt(i, 1);
        const [lx, ly] = pt(i, 1.28);
        return `
          <line x1="${cx}" y1="${cy}" x2="${ex.toFixed(1)}" y2="${ey.toFixed(1)}" stroke="var(--wdo-graph-grid)" stroke-width="1"/>
          <text x="${lx.toFixed(1)}" y="${ly.toFixed(1)}" text-anchor="middle" dominant-baseline="middle" fill="var(--wdo-graph-text)" font-size="11.5" font-weight="600">${d.label}</text>
        `;
      })
      .join("");

    const dots = dims
      .map((d, i) => {
        const [x, y] = dataPts[i];
        return `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="4.5" fill="${statusColorVar(statuses[d.key])}" stroke="var(--wdo-canvas)" stroke-width="1.5"/>`;
      })
      .join("");

    return `
      <svg class="radar-svg" viewBox="0 0 320 224" aria-hidden="true">
        <polygon points="${ringPoly(1 / 3)}" fill="none" stroke="var(--wdo-graph-grid)" stroke-width="1"/>
        <polygon points="${ringPoly(2 / 3)}" fill="none" stroke="var(--wdo-graph-grid)" stroke-width="1"/>
        <polygon points="${ringPoly(1)}" fill="none" stroke="var(--wdo-graph-grid)" stroke-width="1"/>
        ${axes}
        <polygon points="${dataPoly}" fill="var(--wdo-graph-fill)" stroke="var(--wdo-accent-sky)" stroke-width="1.8"/>
        ${dots}
      </svg>
    `;
  }

  function renderStudioViewport() {
    const vp = document.getElementById("studio-viewport");
    if (!vp) return;
    const isZh = state.lang === "zh-CN";
    const statuses = getPillarStatuses();

    if (state.view === "triage") {
      const redCount = Object.values(statuses).filter((s) => s === "RED").length;
      const yellowCount = Object.values(statuses).filter((s) => s === "YELLOW").length;
      const verdictText =
        redCount > 0
          ? isZh
            ? `发现 ${redCount} 项高优先级异常、${yellowCount} 项建议关注`
            : `${redCount} critical issue and ${yellowCount} attention items detected`
          : yellowCount > 0
            ? isZh
              ? `无高危阻断 · ${yellowCount} 项建议优化`
              : `No critical blockers · ${yellowCount} attention items`
            : isZh
              ? "全部 5 个维度健康，无需系统改动"
              : "All 5 pillars healthy — no mutations required";

      const cards = [
        {
          id: "storage",
          name: "Storage",
          status: statuses.storage,
          summary: state.fixedPillars.storage
            ? isZh
              ? "14.2 GB 缓存已转入 7 天隔离舱"
              : "14.2 GB caches moved to 7-day vault"
            : isZh
              ? "C:\\ 可用 64.2 GB · 14.2 GB 可安全隔离"
              : "C:\\ 64.2 GB free · 14.2 GB reclaimable",
          meta: "rstrtmgr.dll · 0 locks",
        },
        {
          id: "network",
          name: "Network",
          status: statuses.network,
          summary: isZh ? "4 平面一致 · Wi-Fi 160 MHz 正常" : "4 proxy planes clean · 160 MHz",
          meta: "TUN split-route OK",
        },
        {
          id: "apps",
          name: "Apps",
          status: statuses.apps,
          summary: isZh ? "检测到 1 个散装根目录待归拢" : "1 flat-installed root detected",
          meta: "4-signal audit ready",
        },
        {
          id: "performance",
          name: "Performance",
          status: statuses.performance,
          summary: isZh ? "非分页池 0.48 GB · AC 最佳性能" : "Non-Paged 0.48 GB · AC Best Perf",
          meta: "S0ix drain < 1.2%/hr",
        },
        {
          id: "environment",
          name: "Environment",
          status: statuses.environment,
          summary: state.fixedPillars.environment
            ? isZh
              ? "Store python 空壳已解绑 · REG_EXPAND_SZ 完整"
              : "Store stub cleared · REG_EXPAND_SZ intact"
            : isZh
              ? "发现 Microsoft Store python 空壳劫持 PATH"
              : "Store python stub hijacks User PATH",
          meta: "APPEXECLINK 0x8000001B",
        },
      ];

      const trendRows = [
        { name: "Storage", hist: ["YELLOW", "YELLOW", "YELLOW", "YELLOW", "YELLOW", statuses.storage] },
        { name: "Network", hist: ["YELLOW", "GREEN", "GREEN", "GREEN", "GREEN", statuses.network] },
        { name: "Apps", hist: ["YELLOW", "YELLOW", "YELLOW", "YELLOW", "YELLOW", statuses.apps] },
        { name: "Perf", hist: ["RED", "YELLOW", "GREEN", "GREEN", "GREEN", statuses.performance] },
        { name: "Env", hist: ["RED", "RED", "RED", "RED", "RED", statuses.environment] },
      ];

      vp.innerHTML = `
        <div class="studio-head">
          <div>
            <h2 class="studio-title">${isZh ? "五维总控台" : "Five-Pillar Triage Deck"}</h2>
            <p class="studio-desc">${isZh ? "五个维度各跑一次零管理员只读审计，给出红/黄/绿与优先修复入口。" : "Zero-admin read-only probes across all five workstation pillars with prioritized specialist handoff."}</p>
          </div>
          <div class="studio-actions">
            <button type="button" class="mini-btn" id="btn-demo-drawer">${isZh ? "体验执行抽屉" : "Preview Execution Drawer"}</button>
            <button type="button" class="mini-btn mini-btn-primary" id="btn-run-triage" ${state.triageRunning ? 'disabled aria-busy="true"' : ""}>${state.triageRunning ? `${ICONS.spinner}<span>${isZh ? "采集中…" : "Probing…"}</span>` : (isZh ? "运行总检" : "Run Triage")}</button>
          </div>
        </div>

        <div class="verdict-bar" aria-live="polite">
          <div>
            <div class="verdict-headline">${verdictText}</div>
            <div class="verdict-meta tabular">${isZh ? `覆盖率 5/5 已测量 · 耗时 ${state.triageElapsed.toFixed(1)} 秒 · 只读无写入` : `Coverage 5/5 measured · ${state.triageElapsed.toFixed(1)}s · Read-only`}</div>
          </div>
          <div class="studio-actions">
            ${
              !state.fixedPillars.environment
                ? `<button type="button" class="mini-btn" data-open-drawer="environment">${isZh ? "预览 Environment 修复" : "Preview Env Fix"}</button>`
                : ""
            }
            ${
              !state.fixedPillars.storage
                ? `<button type="button" class="mini-btn" data-open-drawer="storage">${isZh ? "预览 Storage 隔离" : "Preview Storage Quarantine"}</button>`
                : ""
            }
          </div>
        </div>

        <div class="pillar-grid">
          ${cards
            .map(
              (c) => `
            <button type="button" class="pillar-tile" data-jump-view="${c.id}">
              <div class="pillar-tile-top">
                <span class="pillar-tile-name">${c.name}</span>
                <span class="status-pill ${statusBadgeClass(c.status)}">${statusLabel(c.status)}</span>
              </div>
              <p class="pillar-tile-summary">${c.summary}</p>
              <span class="pillar-tile-meta mono">${c.meta}</span>
            </button>
          `
            )
            .join("")}
        </div>

        <div class="triage-lower">
          <div class="sub-glass">
            <div class="sub-glass-title">
              <span>${isZh ? "五维状态分布" : "Five-Pillar Radar"}</span>
              <span style="font-size:11.5px;color:var(--wdo-muted);" class="tabular">triage-v2</span>
            </div>
            <div class="radar-wrap">${buildRadarSvg(statuses)}</div>
          </div>

          <div class="sub-glass">
            <div class="sub-glass-title">
              <span>${isZh ? "分诊趋势" : "Triage Trend"}</span>
              <span style="font-size:11.5px;color:var(--wdo-muted);" class="tabular">${isZh ? "最近 6 份总检" : "Last 6 runs"}</span>
            </div>
            <div class="trend-rows">
              ${trendRows
                .map(
                  (r) => `
                <div class="trend-row">
                  <span>${r.name}</span>
                  <div class="trend-bars">
                    ${r.hist.map((st) => `<span class="trend-seg" style="background:${statusColorVar(st)}"></span>`).join("")}
                  </div>
                </div>
              `
                )
                .join("")}
            </div>
          </div>
        </div>
      `;

      vp.querySelectorAll("[data-jump-view]").forEach((btn) => {
        btn.addEventListener("click", () => {
          state.view = btn.getAttribute("data-jump-view");
          renderDesktopCockpit();
        });
      });

      vp.querySelectorAll("[data-open-drawer]").forEach((btn) => {
        btn.addEventListener("click", () => openDrawer(btn.getAttribute("data-open-drawer")));
      });

      const demoDrawerBtn = document.getElementById("btn-demo-drawer");
      if (demoDrawerBtn) {
        demoDrawerBtn.addEventListener("click", () =>
          openDrawer(state.fixedPillars.environment ? "storage" : "environment")
        );
      }

      const runBtn = document.getElementById("btn-run-triage");
      if (runBtn) {
        runBtn.addEventListener("click", () => {
          if (state.triageRunning) return;
          state.triageRunning = true;
          renderStudioViewport();
          window.setTimeout(() => {
            state.triageRunning = false;
            state.triageElapsed = 8.7 + Math.random() * 1.4;
            renderDesktopCockpit();
          }, 650);
        });
      }
      return;
    }

    if (state.view === "storage") {
      const fixed = state.fixedPillars.storage;
      vp.innerHTML = `
        <div class="studio-head">
          <div>
            <h2 class="studio-title">${isZh ? "Storage 工作台" : "Storage Studio"}</h2>
            <p class="studio-desc">${isZh ? "磁盘卷监控、rstrtmgr.dll 锁排查、原生配置兜底与 7 天同卷隔离舱。" : "Volume telemetry, rstrtmgr.dll lock attribution, native cache configs, and 7-day same-volume quarantine."}</p>
          </div>
          <button type="button" class="mini-btn mini-btn-primary" id="btn-storage-preview">${fixed ? (isZh ? "查看已执行回执" : "Inspect Receipt") : (isZh ? "生成 Dry-Run 隔离预览" : "Preview Quarantine Plan")}</button>
        </div>
        <div class="studio-detail-grid">
          <div class="sub-glass">
            <div class="sub-glass-title"><span>${isZh ? "可安全回收发现项" : "Reclaimable Findings"}</span><span class="status-pill ${fixed ? "badge-green" : "badge-yellow"}">${fixed ? (isZh ? "已隔离" : "Quarantined") : "14.2 GB"}</span></div>
            <div class="finding-list">
              <div class="finding-row">
                <div>
                  <div class="finding-title mono">%LOCALAPPDATA%\\ms-playwright</div>
                  <div class="finding-detail">${isZh ? "旧版 Chromium 浏览器缓存 · 同卷隔离可逆 · 0 锁进程" : "Stale Chromium cache · Reversible same-volume move · 0 locks"}</div>
                </div>
                <span class="tabular" style="font-size:12.5px;font-weight:600;">8.6 GB</span>
              </div>
              <div class="finding-row">
                <div>
                  <div class="finding-title mono">%LOCALAPPDATA%\\uv\\cache</div>
                  <div class="finding-detail">${isZh ? "建议迁移并写入 uv.toml 原生兜底配置" : "Reclaimable wheel cache · Backed by uv.toml config"}</div>
                </div>
                <span class="tabular" style="font-size:12.5px;font-weight:600;">5.6 GB</span>
              </div>
            </div>
          </div>
          <div class="sub-glass">
            <div class="sub-glass-title"><span>${isZh ? "卷容量分布" : "Drive Volumes"}</span></div>
            <div class="finding-list tabular">
              <div>
                <div style="display:flex;justify-content:space-between;font-size:12.5px;"><strong>C:\\ (NVMe OS)</strong><span>${fixed ? "76.1%" : "82.4%"}</span></div>
                <div class="disk-bar-track"><div class="disk-bar-fill" style="width:${fixed ? "76.1%" : "82.4%"};background:${fixed ? "var(--wdo-accent-sky)" : "var(--wdo-status-yellow)"}"></div></div>
                <div style="font-size:11.5px;color:var(--wdo-muted);">${fixed ? "78.4 GB" : "64.2 GB"} ${isZh ? "可用 / 476 GB" : "free / 476 GB"}</div>
              </div>
              <div>
                <div style="display:flex;justify-content:space-between;font-size:12.5px;"><strong>D:\\ (Dev & Cache)</strong><span>48.2%</span></div>
                <div class="disk-bar-track"><div class="disk-bar-fill" style="width:48.2%;background:var(--wdo-accent-sky)"></div></div>
                <div style="font-size:11.5px;color:var(--wdo-muted);">962 GB ${isZh ? "可用 / 1.86 TB" : "free / 1.86 TB"}</div>
              </div>
            </div>
          </div>
        </div>
      `;
      document.getElementById("btn-storage-preview")?.addEventListener("click", () => openDrawer("storage"));
      return;
    }

    if (state.view === "environment") {
      const fixed = state.fixedPillars.environment;
      vp.innerHTML = `
        <div class="studio-head">
          <div>
            <h2 class="studio-title">${isZh ? "Environment 诊断台" : "Env Doctor"}</h2>
            <p class="studio-desc">${isZh ? "零管理员解码 WindowsApps APPEXECLINK (0x8000001B)，保护真实 MSIX 并保留 REG_EXPAND_SZ。" : "Zero-admin APPEXECLINK (0x8000001B) reparse decoding, PATH shadow detection, and REG_EXPAND_SZ safety."}</p>
          </div>
          <button type="button" class="mini-btn mini-btn-primary" id="btn-env-preview">${fixed ? (isZh ? "查看运行与撤销" : "Inspect Run / Undo") : (isZh ? "预览安全修复计划" : "Preview Safe Fix")}</button>
        </div>
        <div class="finding-list">
          <div class="finding-row">
            <div>
              <div class="finding-title">${isZh ? "Store python.exe 空壳重定向" : "Microsoft Store python.exe Stub"}</div>
              <div class="finding-detail mono">AppInstallerPythonRedirector.exe → ${fixed ? (isZh ? "已解绑别名（保留 pwsh/wt/winget）" : "Alias disabled (pwsh/wt/winget preserved)") : (isZh ? "劫持 User PATH 优先级" : "Hijacking User PATH lookup")}</div>
            </div>
            <span class="status-pill ${fixed ? "badge-green" : "badge-red"}">${fixed ? statusLabel("GREEN") : "P0"}</span>
          </div>
          <div class="finding-row">
            <div>
              <div class="finding-title">REG_EXPAND_SZ &amp; UTF-8 Guard</div>
              <div class="finding-detail">${isZh ? "PYTHONUTF8=1 与 Git core.quotepath=false 生效 · 未强制开启系统 Beta UTF-8 (ACP=65001)" : "PYTHONUTF8=1 & Git core.quotepath=false active · OS Beta UTF-8 (ACP=65001) untouched"}</div>
            </div>
            <span class="status-pill badge-green">${statusLabel("GREEN")}</span>
          </div>
        </div>
      `;
      document.getElementById("btn-env-preview")?.addEventListener("click", () => openDrawer("environment"));
      return;
    }

    if (state.view === "network") {
      vp.innerHTML = `
        <div class="studio-head">
          <div>
            <h2 class="studio-title">${isZh ? "Network 矩阵" : "Network Matrix"}</h2>
            <p class="studio-desc">${isZh ? "4 平面代理审计（TUN / WinINET / WinHTTP / Env）+ Wi-Fi BSS IE 频宽与多场景切换。" : "4-plane proxy audit (TUN / WinINET / WinHTTP / Env), Wi-Fi BSS IE telemetry, and profile switcher."}</p>
          </div>
          <span class="status-pill badge-green">${isZh ? "4 平面一致" : "All 4 Planes Clean"}</span>
        </div>
        <div class="finding-list">
          <div class="finding-row"><div><div class="finding-title">TUN / WinINET / WinHTTP / *_proxy</div><div class="finding-detail mono">TUN: active (split-route) · WinINET: direct · WinHTTP: direct · Env: clean</div></div><span class="status-pill badge-green">OK</span></div>
          <div class="finding-row"><div><div class="finding-title">Wi-Fi 6E BSS IE &amp; Direct Probe</div><div class="finding-detail mono">160 MHz · 802.11k/v/r enabled · curl --noproxy "*" 11.4 ms</div></div><span class="status-pill badge-green">OK</span></div>
        </div>
      `;
      return;
    }

    if (state.view === "apps") {
      vp.innerHTML = `
        <div class="studio-head">
          <div>
            <h2 class="studio-title">${isZh ? "Apps 装箱台" : "App Boxer"}</h2>
            <p class="studio-desc">${isZh ? "四信号归属分离散装根目录文件，绝不盲调 Uninstall.exe，全指针重映射。" : "4-signal ownership separation for flat-installed roots without unsafe Uninstall.exe invocations."}</p>
          </div>
          <span class="status-pill badge-yellow">${isZh ? "1 个待归拢目标" : "1 Flat Root Found"}</span>
        </div>
        <div class="finding-list">
          <div class="finding-row"><div><div class="finding-title mono">D:\\Tools\\ (flat install detected)</div><div class="finding-detail">${isZh ? "归属归类：37 个目标文件 / 14 个相邻受保护文件已隔离保护" : "Attribution: 37 owned files separated from 14 protected neighbor files"}</div></div><span class="status-pill badge-yellow">Tier 2</span></div>
          <div class="finding-row"><div><div class="finding-title">Win11 Sparse Appx ExternalLocation</div><div class="finding-detail">${isZh ? "检测到上下文菜单注册，搬迁前自动执行 Remove-AppxPackage 防 0x80073D0B" : "Context-menu package detected; pre-removes registration to avoid 0x80073D0B"}</div></div><span class="status-pill badge-green">Guarded</span></div>
        </div>
      `;
      return;
    }

    if (state.view === "performance") {
      vp.innerHTML = `
        <div class="studio-head">
          <div>
            <h2 class="studio-title">${isZh ? "Performance 实验室" : "Perf & Power Lab"}</h2>
            <p class="studio-desc">${isZh ? "零 WDK 非分页池 Tag 归因、powrprof.dll 电源覆层与反伪科学调优护栏。" : "Zero-WDK Non-Paged Pool tags, powrprof.dll Power Overlay control, and anti-snake-oil guardrails."}</p>
          </div>
          <span class="status-pill badge-green">${isZh ? "内核内存健康" : "Kernel Pool Healthy"}</span>
        </div>
        <div class="finding-list">
          <div class="finding-row"><div><div class="finding-title">NtQuerySystemInformation(22) Top Pool Tags</div><div class="finding-detail mono">Total Non-Paged: 0.48 GB (Threshold 1.20 GB) · Top: Irp / Ntfn / FMfn</div></div><span class="status-pill badge-green">OK</span></div>
          <div class="finding-row"><div><div class="finding-title">AC Power Overlay (powrprof.dll)</div><div class="finding-detail mono">ded574b5-45a0-4f42-8737-46345c09c238 (Best Performance)</div></div><span class="status-pill badge-green">AC</span></div>
        </div>
      `;
      return;
    }

    if (state.view === "timeMachine" || state.view === "quarantine") {
      const isQ = state.view === "quarantine";
      vp.innerHTML = `
        <div class="studio-head">
          <div>
            <h2 class="studio-title">${isQ ? (isZh ? "7 天同卷隔离舱" : "7-Day Quarantine Vault") : (isZh ? "时光机运行账本" : "Time Machine Vault")}</h2>
            <p class="studio-desc">${isQ ? (isZh ? "默认不直接删除，文件先在同卷隔离保留 7 天，支持一键恢复原路径。" : "Files move to a same-volume quarantine for 7 days with one-click restoration before purge.") : (isZh ? "集中记录每次分权执行结果，支持按 LIFO 逆序一键撤销。" : "Every recorded run stores a manifest with LIFO undo receipts.")}</p>
          </div>
          <button type="button" class="mini-btn" id="btn-vault-drawer">${isZh ? "打开执行抽屉" : "Open Drawer"}</button>
        </div>
        <div class="finding-list">
          <div class="finding-row">
            <div>
              <div class="finding-title mono">run-20261207-env-01 · ${isZh ? "Environment Store 空壳解绑" : "Env Store Stub Fix"}</div>
              <div class="finding-detail">${state.fixedPillars.environment ? (isZh ? "已执行 · 可逆（LIFO undo.ps1 就绪）" : "Executed · Reversible (LIFO undo.ps1 ready)") : (isZh ? "尚未执行 · 点击右侧抽屉体验完整闭环" : "Not yet run · Open drawer to simulate full loop")}</div>
            </div>
            <span class="status-pill ${state.fixedPillars.environment ? "badge-green" : "badge-yellow"}">${state.fixedPillars.environment ? (isZh ? "可撤销" : "Undoable") : (isZh ? "待预览" : "Draft")}</span>
          </div>
          <div class="finding-row">
            <div>
              <div class="finding-title mono">quarantine-ms-playwright · 8.6 GB</div>
              <div class="finding-detail">${state.fixedPillars.storage ? (isZh ? "已隔离 · 7 天后可永久清除或随时还原" : "Quarantined · Eligible for purge in 7 days or restore anytime") : (isZh ? "等待 Storage 隔离计划批准" : "Waiting for Storage quarantine plan approval")}</div>
            </div>
            <span class="status-pill ${state.fixedPillars.storage ? "badge-green" : "badge-yellow"}">${state.fixedPillars.storage ? "TTL 7d" : (isZh ? "待处理" : "Pending")}</span>
          </div>
        </div>
      `;
      document.getElementById("btn-vault-drawer")?.addEventListener("click", () => openDrawer("environment"));
      return;
    }

    // AI Inbox
    vp.innerHTML = `
      <div class="studio-head">
        <div>
          <h2 class="studio-title">${isZh ? "AI 收件箱" : "AI Agent Inbox"}</h2>
          <p class="studio-desc">${isZh ? "Antigravity / Codex / Claude Code 生成的运维计划可投递至此，经桌面执行抽屉人工审阅后再执行。" : "Plans drafted by Antigravity, Codex, or Claude Code arrive here for visual diff review before execution."}</p>
        </div>
      </div>
      <div class="finding-list">
        <div class="finding-row">
          <div>
            <div class="finding-title">${isZh ? "来源：Agent Plan · 隔离 14.2 GB 开发缓存至同卷隔离舱" : "Source: Agent Plan · Quarantine 14.2 GB Dev Caches"}</div>
            <div class="finding-detail mono">sha256:9f2ab09c… · disposition: quarantine (reversible) · UAC: not required</div>
          </div>
          <button type="button" class="mini-btn mini-btn-primary" id="btn-inbox-review">${isZh ? "审阅计划" : "Review Plan"}</button>
        </div>
      </div>
    `;
    document.getElementById("btn-inbox-review")?.addEventListener("click", () => openDrawer("storage"));
  }

  function openDrawer(scenario) {
    state.drawer.open = true;
    state.drawer.scenario = scenario;
    const isFixed = state.fixedPillars[scenario];
    state.drawer.phase = isFixed ? "done" : "preview";
    renderDrawer();
  }

  function closeDrawer() {
    state.drawer.open = false;
    renderDrawer();
  }

  function renderDrawer() {
    const backdrop = document.getElementById("drawer-backdrop");
    const sub = document.getElementById("drawer-subtitle");
    const body = document.getElementById("drawer-body");
    const footer = document.getElementById("drawer-footer");
    if (!backdrop || !sub || !body || !footer) return;

    backdrop.classList.toggle("open", state.drawer.open);
    backdrop.setAttribute("aria-hidden", String(!state.drawer.open));
    if (!state.drawer.open) return;

    const isZh = state.lang === "zh-CN";
    const isEnv = state.drawer.scenario === "environment";
    const phase = state.drawer.phase;

    sub.textContent = isEnv
      ? isZh
        ? "Environment · Plan Digest sha256:e41b8d2c"
        : "Environment · Plan Digest sha256:e41b8d2c"
      : isZh
        ? "Storage · Plan Digest sha256:9f2ab09c"
        : "Storage · Plan Digest sha256:9f2ab09c";

    const beforeText = isEnv
      ? "python → %LOCALAPPDATA%\\Microsoft\\WindowsApps\\python.exe (Store Stub)"
      : "C:\\Users\\DevUser\\AppData\\Local\\ms-playwright + uv\\cache (14.2 GB)";
    const afterText = isEnv
      ? "python → D:\\environment\\Python312\\python.exe (REG_EXPAND_SZ preserved)"
      : "Same-volume 7-Day Quarantine Vault (+14.2 GB C:\\ reclaimable, 1-click restore)";

    const stepStatus = (idx) => {
      if (phase === "preview") return isZh ? "待批准" : "Pending";
      if (phase === "executing") return idx === 1 ? (isZh ? "执行中…" : "Running…") : isZh ? "排队" : "Queued";
      if (phase === "done") return isZh ? "已核验" : "Verified";
      return isZh ? "已逆序撤销" : "Rolled Back";
    };

    const stepBadge = (idx) => {
      if (phase === "done") return "badge-green";
      if (phase === "undone") return "badge-yellow";
      if (phase === "executing" && idx === 1) return "badge-yellow";
      return "badge-yellow";
    };

    body.innerHTML = `
      <div style="display:flex;flex-wrap:wrap;gap:6px;">
        <span class="status-pill badge-green">${isZh ? "可审批 · 可逆" : "Approvable · Reversible"}</span>
        <span class="status-pill badge-yellow">${isEnv ? (isZh ? "分权：仅用户态" : "Scope: User Only") : (isZh ? "同卷原子隔离" : "Same-Volume Atomic")}</span>
      </div>

      <div class="drawer-diff mono">
        <div style="color:var(--wdo-status-red);">- ${beforeText}</div>
        <div style="color:var(--wdo-status-green);">+ ${afterText}</div>
      </div>

      <div class="drawer-step-list">
        <div class="drawer-step">
          <span>1. ${isZh ? "重新校验目标与计划摘要" : "Re-verify target & plan digest"}</span>
          <span class="status-pill ${stepBadge(1)}">${stepStatus(1)}</span>
        </div>
        <div class="drawer-step">
          <span>2. ${isEnv ? (isZh ? "禁用 Store 空壳并广播 WM_SETTINGCHANGE" : "Disable Store stub & broadcast WM_SETTINGCHANGE") : (isZh ? "原子移入 7 天同卷隔离舱" : "Atomic move to 7-day Quarantine Vault")}</span>
          <span class="status-pill ${stepBadge(2)}">${stepStatus(2)}</span>
        </div>
        <div class="drawer-step">
          <span>3. ${isZh ? "生成 LIFO undo.ps1 回滚收据" : "Write LIFO undo.ps1 rollback receipt"}</span>
          <span class="status-pill ${stepBadge(3)}">${stepStatus(3)}</span>
        </div>
      </div>
    `;

    if (phase === "preview" || phase === "undone") {
      footer.innerHTML = `
        <button type="button" class="mini-btn mini-btn-primary" id="drawer-exec-btn">${isZh ? "批准并执行（仿真）" : "Approve & Execute (Demo)"}</button>
        <button type="button" class="mini-btn" id="drawer-cancel-btn">${isZh ? "取消" : "Cancel"}</button>
      `;
      document.getElementById("drawer-exec-btn")?.addEventListener("click", () => {
        state.drawer.phase = "executing";
        renderDrawer();
        window.setTimeout(() => {
          state.fixedPillars[state.drawer.scenario] = true;
          state.drawer.phase = "done";
          renderDesktopCockpit();
          renderDrawer();
        }, 520);
      });
      document.getElementById("drawer-cancel-btn")?.addEventListener("click", closeDrawer);
    } else if (phase === "executing") {
      footer.innerHTML = `<span style="font-size:12.5px;color:var(--wdo-muted);">${isZh ? "正在执行结构化计划并生成回滚收据…" : "Executing structured plan & recording rollback receipt…"}</span>`;
    } else {
      footer.innerHTML = `
        <button type="button" class="mini-btn" id="drawer-undo-btn">${isZh ? "一键撤销本次运行 (LIFO Undo)" : "Undo This Run (LIFO)"}</button>
        <button type="button" class="mini-btn mini-btn-primary" id="drawer-done-btn">${isZh ? "完成并查看雷达图变化" : "Done — View Updated Radar"}</button>
      `;
      document.getElementById("drawer-undo-btn")?.addEventListener("click", () => {
        state.fixedPillars[state.drawer.scenario] = false;
        state.drawer.phase = "undone";
        renderDesktopCockpit();
        renderDrawer();
      });
      document.getElementById("drawer-done-btn")?.addEventListener("click", closeDrawer);
    }
  }

  function renderDesktopCockpit() {
    renderDesktopSidebar();
    renderMetricCapsules();
    renderStudioViewport();
  }

  function renderSpecialists() {
    const rail = document.getElementById("specialist-rail");
    const dossier = document.getElementById("specialist-dossier");
    if (!rail || !dossier) return;
    const isZh = state.lang === "zh-CN";

    rail.innerHTML = SPECIALISTS.map(
      (sp) => `
      <button type="button" class="rail-tab" role="tab" aria-selected="${sp.key === state.specialistKey}" data-spec="${sp.key}">
        <span class="rail-tab-head">
          <span class="rail-tab-name-wrap">${ICONS[sp.key] || ""}<span class="rail-tab-name">${sp.name[state.lang]}</span></span>
          <span class="rail-tab-tag mono">${sp.tag}</span>
        </span>
        <span class="rail-tab-brief">${sp.brief[state.lang]}</span>
      </button>
    `
    ).join("");

    rail.querySelectorAll("[data-spec]").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.specialistKey = btn.getAttribute("data-spec");
        renderSpecialists();
      });
    });

    const active = SPECIALISTS.find((s) => s.key === state.specialistKey) || SPECIALISTS[0];
    dossier.innerHTML = `
      <div class="dossier-header">
        <h3 class="dossier-title">${active.name[state.lang]}</h3>
        <a class="dossier-repo mono" href="https://github.com/${active.repo}" target="_blank" rel="noopener noreferrer">${active.repo} ${active.tag}</a>
      </div>

      <div class="dossier-grid">
        <div class="dossier-block">
          <h4 class="dossier-block-title">${isZh ? "解决的真实工程痛点" : "Real Workstation Pain Point"}</h4>
          <p>${active.problem[state.lang]}</p>
        </div>
        <div class="dossier-block">
          <h4 class="dossier-block-title">${isZh ? "Windows 底层诊断与执行机制" : "Windows Diagnostic & Execution Mechanism"}</h4>
          <p>${active.mechanism[state.lang]}</p>
        </div>
      </div>

      <div class="dossier-redline">
        <strong>${isZh ? "不可逾越的安全红线：" : "Non-Negotiable Safety Guardrail: "}</strong>
        ${active.redline[state.lang]}
      </div>

      <div class="dossier-apis">
        ${active.apis.map((api) => `<span class="api-chip mono">${api}</span>`).join("")}
      </div>
    `;
  }

  function renderInstallTabs() {
    const tabsEl = document.getElementById("runtime-tabs");
    const cmdEl = document.getElementById("runtime-cmd");
    const promptEl = document.getElementById("starter-prompt");
    if (!tabsEl || !cmdEl || !promptEl) return;

    tabsEl.innerHTML = Object.entries(RUNTIMES)
      .map(
        ([key, rt]) =>
          `<button type="button" class="runtime-tab" role="tab" aria-selected="${key === state.runtimeKey}" data-rt="${key}">${rt.label}</button>`
      )
      .join("");

    tabsEl.querySelectorAll("[data-rt]").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.runtimeKey = btn.getAttribute("data-rt");
        renderInstallTabs();
      });
    });

    const runtimeLabelEl = document.getElementById("runtime-cmd-label");
    if (runtimeLabelEl) runtimeLabelEl.textContent = RUNTIMES[state.runtimeKey].label;
    cmdEl.textContent = RUNTIMES[state.runtimeKey].cmd[state.lang];
    promptEl.textContent = STARTER_PROMPTS[state.lang];
  }

  function renderReadiness() {
    const tbody = document.getElementById("readiness-body");
    if (!tbody) return;
    tbody.innerHTML = READINESS.map(
      (row) => `
      <tr>
        <td style="font-weight:600;">${row.scope[state.lang]}</td>
        <td><span class="status-pill ${row.badge === "green" ? "badge-green" : "badge-yellow"}">${row.status[state.lang]}</span></td>
        <td style="color:var(--wdo-ink-secondary);">${row.notes[state.lang]}</td>
      </tr>
    `
    ).join("");
  }

  function bindGlobalControls() {
    document.getElementById("theme-toggle")?.addEventListener("click", () => {
      state.theme = state.theme === "dark" ? "light" : "dark";
      document.documentElement.setAttribute("data-theme", state.theme);
      try {
        localStorage.setItem("wdo-site-theme-v2", state.theme);
      } catch (_) {}
      applyStaticI18n();
    });

    document.getElementById("lang-toggle")?.addEventListener("click", () => {
      state.lang = state.lang === "zh-CN" ? "en-US" : "zh-CN";
      try {
        localStorage.setItem("wdo-site-lang", state.lang);
      } catch (_) {}
      renderAll();
    });

    document.getElementById("drawer-close")?.addEventListener("click", closeDrawer);
    document.getElementById("drawer-backdrop")?.addEventListener("click", (ev) => {
      if (ev.target === ev.currentTarget) closeDrawer();
    });

    document.addEventListener("keydown", (ev) => {
      if (ev.key === "Escape" && state.drawer.open) closeDrawer();
    });

    document.querySelectorAll("[data-copy-target]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const target = document.getElementById(btn.getAttribute("data-copy-target"));
        if (!target) return;
        try {
          await navigator.clipboard.writeText(target.textContent || "");
          btn.textContent = t("common.copied");
          window.setTimeout(() => {
            btn.textContent = t("common.copy");
          }, 1500);
        } catch (_) {}
      });
    });
  }

  function renderAll() {
    applyStaticI18n();
    renderDesktopCockpit();
    if (state.drawer.open) renderDrawer();
    renderSpecialists();
    renderInstallTabs();
    renderReadiness();
  }

  function bindScrollEnhancements() {
    const progressEl = document.getElementById("scroll-progress");
    const updateProgress = () => {
      if (!progressEl) return;
      const doc = document.documentElement;
      const scrollable = doc.scrollHeight - doc.clientHeight;
      const pct = scrollable > 0 ? Math.min(100, Math.max(0, (window.scrollY / scrollable) * 100)) : 0;
      progressEl.style.width = `${pct.toFixed(2)}%`;
    };
    window.addEventListener("scroll", updateProgress, { passive: true });
    updateProgress();

    const navLinks = Array.from(document.querySelectorAll(".nav-link[href^='#']"));
    const sections = navLinks
      .map((a) => document.querySelector(a.getAttribute("href")))
      .filter(Boolean);
    if (!sections.length || typeof IntersectionObserver === "undefined") return;

    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((e) => e.isIntersecting)
          .sort((a, b) => b.intersectionRatio - a.intersectionRatio)[0];
        if (!visible) return;
        const activeId = `#${visible.target.id}`;
        navLinks.forEach((a) => a.classList.toggle("is-active", a.getAttribute("href") === activeId));
      },
      { rootMargin: "-20% 0px -60% 0px", threshold: [0.1, 0.4] }
    );
    sections.forEach((sec) => observer.observe(sec));
  }

  function init() {
    try {
      const savedTheme = localStorage.getItem("wdo-site-theme-v2");
      if (savedTheme === "light" || savedTheme === "dark") state.theme = savedTheme;
      const savedLang = localStorage.getItem("wdo-site-lang");
      if (savedLang === "zh-CN" || savedLang === "en-US") {
        state.lang = savedLang;
      } else {
        const preferred = (navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language])
          .map((tag) => String(tag).toLowerCase());
        state.lang = preferred.some((tag) => tag.startsWith("zh-hans") || tag === "zh-cn" || tag === "zh-sg" || tag === "zh") ? "zh-CN" : "en-US";
      }
    } catch (_) {}

    document.documentElement.setAttribute("data-theme", state.theme);
    bindGlobalControls();
    bindScrollEnhancements();
    renderAll();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
