<sub>🌐 <b>中文</b> · <a href="README.en.md">English</a> · 🚀 <a href="https://yuwen773.github.io/win-dev-ops/">在线产品首页 (GitHub Pages)</a></sub>

<div align="center">

<img src="assets/logo.svg" alt="win-dev-ops logo" width="84" height="84" />

# Win Dev Ops

### Windows 10/11 开发者工作站确定性运维工作台与多端 Agent 插件套件

> 把**磁盘空间、Wi-Fi/TUN 网络、散装软件装箱、幽灵内存与功耗、PATH/编码漂移**五大维度，连同零管理员只读总检、结构化 Dry-Run、分权单次 UAC、时光机 LIFO 回滚与 7 天同卷隔离舱，收拢进同一套 PowerShell 7 引擎。

[![Project Site](https://img.shields.io/badge/Homepage-yuwen773.github.io%2Fwin--dev--ops-38bdf8)](https://yuwen773.github.io/win-dev-ops/)
[![Desktop Preview](https://img.shields.io/badge/Desktop-v1.0.0%20Preview%201-a855f7)](https://github.com/yuwen773/win-dev-ops/releases/tag/desktop-v1.0.0-preview.1)
[![skills.sh](https://skills.sh/b/yuwen773/win-dev-ops)](https://skills.sh/yuwen773/win-dev-ops)
[![Plugin CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml)
[![Desktop CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-ci.yml)
[![Desktop Release](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-release.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-release.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

[**产品首页**](https://yuwen773.github.io/win-dev-ops/) · [**双形态总览**](#双形态桌面工作台--agent-插件) · [**下载 Desktop 预览版**](#win-dev-ops-desktopv100-preview-1) · [**安装 Agent 插件**](#agent-插件一键安装四大-runtime) · [**六大核心能力**](#六大核心能力1-分诊台--5-专科) · [**验收边界与开发**](#开发验证与发布边界)

</div>

---

<img src="assets/demo.gif" alt="win-dev-ops 只读五维体检与 Java 恢复演示" width="100%" />
<sub>
<b>演示动画</b> · 五维分诊台使用合成数据，Java 恢复过程来自工具链实测案例。<br/>
🌐 <a href="https://yuwen773.github.io/win-dev-ops/">打开交互式桌面风格首页</a> · 🎬 <a href="https://github.com/yuwen773/win-dev-ops/releases/download/v1.0.0/win-dev-ops-promo.mp4">完整五幕 MP4（28 秒，720p / 30 fps）</a>
</sub>

---

## 双形态：桌面工作台 + Agent 插件

所有诊断规则、阈值、Dry-Run 预览、分权执行与回滚逻辑都沉淀在同一套 PowerShell 7 引擎中，你可以按习惯二选一或协同使用：

| 形态 | 适合场景 | 核心体验 | 获取方式 |
|---|---|---|---|
| **Win Dev Ops Desktop** | 可视化体检、目录体积下钻、审阅执行差异与一键回滚 | Tauri v2 + React 19 + Glisse 液态玻璃五维驾驶舱、实时遥测胶囊、执行抽屉、时光机与 7 天隔离舱 | [下载 v1.0.0 Preview 1](https://github.com/yuwen773/win-dev-ops/releases/tag/desktop-v1.0.0-preview.1) |
| **Agent Plugin Suite** | 在对话式 Coding Agent 中自然语言触发诊断与修复 | 1 零管理员分诊台 + 5 专科 Skill + 精简 `rules/AGENTS.md`；计划可投递到桌面端 **AI 收件箱** 审阅 | `npx skills add yuwen773/win-dev-ops` |

---

## Win Dev Ops Desktop（v1.0.0 Preview 1）

桌面工作台使用 **Rust 编排原生遥测 + PowerShell 7 执行引擎 + React 只渲染结构化 JSON** 的分层设计：

- **统一五维驾驶舱**：`TriageDeck`、`StorageStudio`、`NetworkMatrix`、`AppBoxer`、`PerfPowerLab`、`EnvDoctor` 共享实时指标胶囊、运行历史、审批收件箱与系统托盘。
- **四阶段安全执行抽屉**：只读审计 → Dry-Run 与计划摘要锁定 → 普通用户态与按需单次 UAC 分权执行 → 时光机 LIFO 一键撤销（缓存优先进入 7 天同卷隔离舱，永久删除必须二次确认）。
- **原生体验**：支持 `zh-CN` / `en-US` 双语、深色极光 / 浅色液态玻璃主题、降低透明度无障碍模式，安装包仅 **2.74 MB**。

### 下载无签名预览版（Windows x64）

| 分发包 | 大小 | 说明 | 下载 |
|---|---:|---|---|
| **NSIS 单用户安装包** | 2.74 MB | 缺 WebView2 时自动在线引导安装 | [`Win.Dev.Ops.Desktop_1.0.0_x64-setup.exe`](https://github.com/yuwen773/win-dev-ops/releases/download/desktop-v1.0.0-preview.1/Win.Dev.Ops.Desktop_1.0.0_x64-setup.exe) |
| **Portable 便携版 ZIP** | 3.86 MB | 解压即用（89 文件），依赖系统已装 WebView2 | [`win-dev-ops-desktop-portable-x64.zip`](https://github.com/yuwen773/win-dev-ops/releases/download/desktop-v1.0.0-preview.1/win-dev-ops-desktop-portable-x64.zip) |
| **SHA-256 校验清单** | 209 B | 发布页实测校验基准 | [`SHA256SUMS.txt`](https://github.com/yuwen773/win-dev-ops/releases/download/desktop-v1.0.0-preview.1/SHA256SUMS.txt) |

> **运行时与预览说明**：当前为**无签名预发布**（`NotSigned`），依赖 PowerShell 7（缺失时应用会展示 `winget install Microsoft.PowerShell` 并在原窗口支持重新探测）。下载后可用 PowerShell 校验：
> ```powershell
> Get-FileHash .\Win.Dev.Ops.Desktop_1.0.0_x64-setup.exe -Algorithm SHA256
> ```

---

## Agent 插件一键安装（四大 Runtime）

零外部 API Key，原生携带 `plugin.json`（Antigravity）、`.codex-plugin/plugin.json`（Codex）、`.claude-plugin/`（Claude Code）与 `skills/`（`skills.sh`）：

### 1. 通用 CLI（`skills.sh` — Codex / Claude Code / Antigravity / Cursor / OpenCode）

```bash
# 一行全装 6 个 Skill
npx skills add yuwen773/win-dev-ops

# 定向装入 OpenAI Codex 或 Claude Code
npx skills add yuwen773/win-dev-ops -g -a codex -y
npx skills add yuwen773/win-dev-ops -g -a claude-code -y
```

### 2. Antigravity 原生 Plugin（单开关启停 6 Skill + 共享 `rules/AGENTS.md`）

```powershell
git clone https://github.com/yuwen773/win-dev-ops "$env:USERPROFILE\.gemini\config\plugins\win-dev-ops"
```

### 3. OpenAI Codex 原生 Plugin

```powershell
codex plugin marketplace add .
codex plugin add win-dev-ops@win-dev-ops
```

### 4. Claude Code Plugin Marketplace

```text
/plugin marketplace add yuwen773/win-dev-ops
/plugin install win-dev-ops@win-dev-ops
```

### 装完后的第一句话

```text
先帮我做一次 Windows 开发机五维只读体检。请保留实测、缺测和跳过的状态，再让我选一个专科。可以生成临时报告，请勿修改系统配置或目标文件。
```

---

## 六大核心能力（1 分诊台 + 5 专科）

| 组件 | 定位 | 独立真源仓库（Tag 锁定） | 核心技术与硬红线 |
|---|---|---|---|
| **`win-dev-triage`** | **全科分诊台（只读）** | 本仓库原生 (`v1.0.1`) | 零管理员五维健康评分卡，显式区分实测/缺测/跳过，绝不改系统 |
| **`windows-storage-ops`** | **磁盘与空间** | [windows-storage-ops](https://github.com/yuwen773/windows-storage-ops) `@v1.1.2` | `rstrtmgr.dll` 文件锁排查、`[IO.Directory]::Move` / `robocopy` 安全迁移、7 天隔离舱 |
| **`windows-network-ops`** | **网络与代理** | [windows-network-ops](https://github.com/yuwen773/windows-network-ops) `@v1.0.0` | TUN/WinINET/WinHTTP/Env 4 平面审计、Wi-Fi BSS IE、`--noproxy "*"` 直连基线与多场景切换 |
| **`windows-app-migrate`** | **散装软件装箱** | [windows-app-migrate](https://github.com/yuwen773/windows-app-migrate) `@v1.0.0` | 4 信号归属分离、禁盲调根目录 `Uninstall.exe`、Win11 Sparse Appx 与指针全量重映射 |
| **`windows-perf-ops`** | **性能与功耗** | [windows-perf-ops](https://github.com/yuwen773/windows-perf-ops) `@v1.0.0` | 零 WDK `NtQuerySystemInformation(22)` 非分页池归因、`powrprof.dll` 电源覆层、拒伪科学调优 |
| **`windows-env-ops`** | **环境与工具链** | [windows-env-ops](https://github.com/yuwen773/windows-env-ops) `@v1.0.0` | `APPEXECLINK (0x8000001B)` 解码商店空壳、保留 `REG_EXPAND_SZ`、禁盲开 Beta UTF-8、脱敏基线 |

---

## 单源零漂移架构

5 个独立专科仓库永远是唯一源码真源；本仓库通过 [sync-manifest.json](sync-manifest.json) 精确锁定每个专科的 Release Tag 与完整 Commit SHA，由 [scripts/sync-skills.ps1](scripts/sync-skills.ps1) 校验 SHA-256 后暂存替换，杜绝双源漂移。

```text
win-dev-ops/
├── desktop/                            # Tauri v2 + React 19 + Glisse 桌面工作台（详见 desktop/README.md）
│   ├── src/                            # 五维驾驶舱、执行抽屉与偏好壳
│   └── src-tauri/                      # Rust 原生遥测与 PowerShell 7 引擎编排
├── site/                               # GitHub Pages 静态首页（自动部署至 yuwen773.github.io/win-dev-ops）
├── skills/                             # 1 个原生分诊台 + 5 个 Tag 锁定同步专科
├── rules/AGENTS.md                     # 精简共享路由表 + 6 条跨领域安全红线（<= 45 行）
├── plugin.json                         # Antigravity / .codex-plugin / .claude-plugin 四端清单
├── scripts/                            # desktop-run.ps1 / sync-skills.ps1 / verify-plugin.ps1
└── sync-manifest.json                  # 5 专科版本与提交锁文件
```

---

## 开发、验证与发布边界

### 本地运行与验证命令

```powershell
# 桌面开发模式（需要 Node 22、PowerShell 7、Rust stable 与 MSVC）
cd desktop; npm ci; npm run tauri dev

# 桌面离线打包（产出 NSIS、Portable ZIP 与 SHA256SUMS.txt）
pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\desktop\scripts\package-release.ps1 -Offline

# 桌面前端全量门禁（typecheck / Glisse 隔离 / 单元测试 / 构建 / 体积门禁）
npm --prefix .\desktop run verify

# 插件全量验证门（四端清单 / 6 Skill Frontmatter / AST / 隐私扫描 / 实机分诊）
pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-plugin.ps1

# 远程校验 5 专科与锁定来源一致性
pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\scripts\sync-skills.ps1 -SourceMode Remote -Check
```

### 当前验收矩阵（v1.0.0 Preview 1 → Signed V1.0）

| 验收范围 | 状态 | 说明 |
|---|---|---|
| Desktop CI / Plugin CI / Tag 打包与 SHA-256 复验 | **已通过** | `main` 与 `desktop-v1.0.0-preview.1` 三条流水线全绿，双包重新下载复验一致 |
| 干净 Windows 普通用户与多机矩阵（[#9](https://github.com/yuwen773/win-dev-ops/issues/9)） | **待实机验收** | 干净机 NSIS 安装/启动/卸载、Portable 启动、真缺 PowerShell 7 引导重探测、Win10 / 英文 Win11 / 低内存 / 真实单次 UAC 与 Undo |
| 正式签名 V1.0（Authenticode + Tauri Updater） | **待接通凭据** | 需配置代码签名证书与时间戳、Tauri updater 密钥/公钥/更新频道并完成升级与篡改拒绝验收 |

---

## License

[MIT](LICENSE)
